import BriefRelayCore
import Foundation
import GRDB

/// Event references and collection checkpoints of one profile.
///
/// Invariant (ARCHITECTURE.md §6.2): event references and the checkpoint that covers
/// them are written in one transaction. The checkpoint never advances unless the
/// references were stored.
public struct EventReferenceStore: Sendable {
    let writer: any DatabaseWriter

    // MARK: Collection

    /// Atomically stores the batch's event references (deduplicated by event key) and
    /// advances the scope's checkpoint to `batch.nextCursor`.
    ///
    /// - Throws: `PersistenceError.streamPaused` if the checkpoint is paused;
    ///   `PersistenceError.checkpointConflict` if `batch.baseCursor` is not the stored
    ///   cursor; validation and database errors. On any error nothing is written.
    @discardableResult
    public func commit(_ batch: CollectionBatch, now: Date = Date()) async throws -> CommitResult {
        try batch.validate()
        return try await writer.write { db in
            let existing = try Self.fetchCheckpoint(db, scope: batch.scope)
            if existing?.status == .paused {
                throw PersistenceError.streamPaused
            }
            guard existing?.cursor == batch.baseCursor else {
                throw PersistenceError.checkpointConflict
            }

            let insert = try db.cachedStatement(sql: """
                INSERT INTO source_event (
                    source_id, account_id, stream_id, external_id, kind, direction,
                    source_timestamp, collected_at, sender_ref, thread_ref,
                    content_locator, content_locator_version, read_state, analysis_status
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (source_id, account_id, stream_id, external_id) DO NOTHING
                """)
            var insertedCount = 0
            for event in batch.events {
                try insert.execute(arguments: Self.arguments(for: event))
                insertedCount += db.changesCount
            }

            // A successful commit during recovery returns the stream to normal collection.
            let checkpoint = Checkpoint(scope: batch.scope, cursor: batch.nextCursor, status: .active, updatedAt: now)
            try Self.upsert(checkpoint, db)
            return CommitResult(
                insertedCount: insertedCount,
                duplicateCount: batch.events.count - insertedCount,
                checkpoint: checkpoint
            )
        }
    }

    /// Sets the initial checkpoint at the source's current position, if none exists.
    /// Never moves an existing checkpoint. Returns the stored checkpoint.
    @discardableResult
    public func establishInitialCheckpoint(
        for scope: CheckpointScope,
        at cursor: BriefRelayCore.Cursor,
        now: Date = Date()
    ) async throws -> Checkpoint {
        try scope.validate()
        return try await writer.write { db in
            if let existing = try Self.fetchCheckpoint(db, scope: scope) {
                return existing
            }
            let checkpoint = Checkpoint(scope: scope, cursor: cursor, status: .active, updatedAt: now)
            try Self.upsert(checkpoint, db)
            return checkpoint
        }
    }

    /// Changes a checkpoint's status without moving its cursor.
    /// Used for `recovering` and `paused`, and when the user resumes a stream.
    public func updateCheckpointStatus(
        for scope: CheckpointScope,
        to status: CheckpointStatus,
        now: Date = Date()
    ) async throws {
        let columns = ScopeColumns(scope)
        try await writer.write { db in
            try db.execute(
                sql: """
                UPDATE checkpoint SET status = ?, updated_at = ?
                WHERE source_id = ? AND account_id = ? AND stream_id = ?
                """,
                arguments: [status.rawValue, now] + columns.arguments
            )
        }
    }

    // MARK: Queries

    public func checkpoint(for scope: CheckpointScope) async throws -> Checkpoint? {
        try await writer.read { db in try Self.fetchCheckpoint(db, scope: scope) }
    }

    /// Event references of a stream, in collection order.
    public func events(in stream: StreamKey) async throws -> [SourceEvent] {
        let columns = ScopeColumns(stream)
        return try await writer.read { db in
            try Row.fetchAll(
                db,
                sql: """
                SELECT * FROM source_event
                WHERE source_id = ? AND account_id = ? AND stream_id = ?
                ORDER BY id
                """,
                arguments: columns.arguments
            ).map { try Self.event(from: $0, stream: stream) }
        }
    }

    public func eventCount() async throws -> Int {
        try await writer.read { db in
            try Int.fetchOne(db, sql: "SELECT COUNT(*) FROM source_event") ?? 0
        }
    }

    // MARK: Row mapping

    private static func arguments(for event: SourceEvent) -> StatementArguments {
        let stream = event.key.stream
        return [
            stream.sourceID.canonicalString,
            stream.accountID,
            stream.streamID,
            event.key.externalID,
            event.kind.rawValue,
            event.direction.rawValue,
            event.sourceTimestamp,
            event.collectedAt,
            event.senderRef,
            event.threadRef,
            event.contentLocator.opaque,
            event.contentLocator.version,
            event.readState.rawValue,
            event.analysisStatus.rawValue,
        ]
    }

    private static func event(from row: Row, stream: StreamKey) throws -> SourceEvent {
        func decode<T: RawRepresentable>(_ type: T.Type, _ column: String) throws -> T where T.RawValue == String {
            guard let value = T(rawValue: row[column]) else {
                throw PersistenceError.corruptValue(table: "source_event", column: column)
            }
            return value
        }
        return SourceEvent(
            key: SourceEventKey(stream: stream, externalID: row["external_id"]),
            kind: try decode(EventKind.self, "kind"),
            direction: try decode(EventDirection.self, "direction"),
            sourceTimestamp: row["source_timestamp"],
            collectedAt: row["collected_at"],
            senderRef: row["sender_ref"],
            threadRef: row["thread_ref"],
            contentLocator: ContentLocator(version: row["content_locator_version"], opaque: row["content_locator"]),
            readState: try decode(ReadState.self, "read_state"),
            analysisStatus: try decode(AnalysisStatus.self, "analysis_status")
        )
    }

    private static func fetchCheckpoint(_ db: Database, scope: CheckpointScope) throws -> Checkpoint? {
        let columns = ScopeColumns(scope)
        guard let row = try Row.fetchOne(
            db,
            sql: """
            SELECT cursor, cursor_version, status, updated_at FROM checkpoint
            WHERE source_id = ? AND account_id = ? AND stream_id = ?
            """,
            arguments: columns.arguments
        ) else { return nil }
        guard let status = CheckpointStatus(rawValue: row["status"]) else {
            throw PersistenceError.corruptValue(table: "checkpoint", column: "status")
        }
        return Checkpoint(
            scope: scope,
            cursor: BriefRelayCore.Cursor(version: row["cursor_version"], data: row["cursor"]),
            status: status,
            updatedAt: row["updated_at"]
        )
    }

    private static func upsert(_ checkpoint: Checkpoint, _ db: Database) throws {
        let columns = ScopeColumns(checkpoint.scope)
        try db.execute(
            sql: """
            INSERT INTO checkpoint (source_id, account_id, stream_id, cursor, cursor_version, status, updated_at)
            VALUES (?, ?, ?, ?, ?, ?, ?)
            ON CONFLICT (source_id, account_id, stream_id) DO UPDATE SET
                cursor = excluded.cursor,
                cursor_version = excluded.cursor_version,
                status = excluded.status,
                updated_at = excluded.updated_at
            """,
            arguments: columns.arguments + [
                checkpoint.cursor.data,
                checkpoint.cursor.version,
                checkpoint.status.rawValue,
                checkpoint.updatedAt,
            ]
        )
    }
}
