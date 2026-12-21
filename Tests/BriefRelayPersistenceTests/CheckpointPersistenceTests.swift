import BriefRelayCore
@testable import BriefRelayPersistence
import BriefRelayTestSupport
import Foundation
import GRDB
import Testing

@Suite("Checkpoint persistence")
struct CheckpointPersistenceTests {
    private func makeDatabase(_ layout: StorageLayout, profileID: ProfileID = ProfileID()) async throws -> ProfileDatabase {
        let database = try ProfileDatabase.open(layout: layout, profileID: profileID)
        try await database.sources.register(SyntheticData.source())
        return database
    }

    @Test("Checkpoints persist across reopening the database")
    func persistsAcrossReopen() async throws {
        try await withTemporaryStorage { layout in
            let profileID = ProfileID()
            let scope = CheckpointScope.stream(SyntheticData.stream())
            do {
                let database = try await makeDatabase(layout, profileID: profileID)
                try await database.eventReferences.commit(CollectionBatch(
                    scope: scope, baseCursor: nil, events: [SyntheticData.event(1)], nextCursor: SyntheticData.cursor(1)
                ), now: SyntheticData.fixedDate)
            }
            let reopened = try ProfileDatabase.open(layout: layout, profileID: profileID)
            let checkpoint = try await reopened.eventReferences.checkpoint(for: scope)
            #expect(checkpoint?.cursor == SyntheticData.cursor(1))
            #expect(checkpoint?.status == .active)
            #expect(checkpoint?.updatedAt == SyntheticData.fixedDate)
            #expect(try await reopened.eventReferences.eventCount() == 1)
        }
    }

    @Test("A failed insert rolls back the whole batch and keeps the checkpoint")
    func failedInsertDoesNotAdvanceCheckpoint() async throws {
        try await withTemporaryStorage { layout in
            let database = try await makeDatabase(layout)
            let store = database.eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            try await store.commit(CollectionBatch(scope: scope, baseCursor: nil, events: [SyntheticData.event(1)], nextCursor: SyntheticData.cursor(1)))

            // Fault injection: make the database reject one specific synthetic event.
            try await database.writer.write { db in
                try db.execute(sql: """
                    CREATE TEMP TRIGGER reject_marked_event BEFORE INSERT ON source_event
                    WHEN NEW.external_id = 'synthetic-fail' BEGIN SELECT RAISE(ABORT, 'injected failure'); END
                    """)
            }
            let failing = CollectionBatch(
                scope: scope,
                baseCursor: SyntheticData.cursor(1),
                events: [SyntheticData.event(2), SyntheticData.event(externalID: "synthetic-fail")],
                nextCursor: SyntheticData.cursor(3)
            )
            await #expect(throws: DatabaseError.self) { try await store.commit(failing) }

            #expect(try await store.checkpoint(for: scope)?.cursor == SyntheticData.cursor(1))
            #expect(try await store.events(in: SyntheticData.stream()).map(\.key.externalID) == ["synthetic-event-1"])
        }
    }

    @Test("Events from an unregistered source are rejected without creating a checkpoint")
    func unregisteredSourceIsRejected() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let stream = SyntheticData.stream(1, sourceID: SyntheticData.otherSourceID)
            await #expect(throws: DatabaseError.self) {
                try await store.commit(CollectionBatch(
                    scope: .stream(stream), baseCursor: nil, events: [SyntheticData.event(1, in: stream)], nextCursor: SyntheticData.cursor(1)
                ))
            }
            #expect(try await store.checkpoint(for: .stream(stream)) == nil)
            #expect(try await store.eventCount() == 0)
        }
    }

    @Test("A batch based on a stale cursor is rejected")
    func staleBaseCursorIsRejected() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            try await store.commit(CollectionBatch(scope: scope, baseCursor: nil, events: [SyntheticData.event(1)], nextCursor: SyntheticData.cursor(1)))
            try await store.commit(CollectionBatch(scope: scope, baseCursor: SyntheticData.cursor(1), events: [SyntheticData.event(2)], nextCursor: SyntheticData.cursor(2)))

            let stale = CollectionBatch(scope: scope, baseCursor: SyntheticData.cursor(1), events: [SyntheticData.event(3)], nextCursor: SyntheticData.cursor(3))
            await #expect(throws: PersistenceError.checkpointConflict) { try await store.commit(stale) }
            #expect(try await store.checkpoint(for: scope)?.cursor == SyntheticData.cursor(2))
            #expect(try await store.eventCount() == 2)
        }
    }

    @Test("A paused stream rejects commits until the user resumes it")
    func pausedStreamRejectsCommits() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            try await store.establishInitialCheckpoint(for: scope, at: SyntheticData.cursor(0))
            try await store.updateCheckpointStatus(for: scope, to: .paused)

            let batch = CollectionBatch(scope: scope, baseCursor: SyntheticData.cursor(0), events: [SyntheticData.event(1)], nextCursor: SyntheticData.cursor(1))
            await #expect(throws: PersistenceError.streamPaused) { try await store.commit(batch) }
            #expect(try await store.checkpoint(for: scope)?.cursor == SyntheticData.cursor(0))

            try await store.updateCheckpointStatus(for: scope, to: .active)
            #expect(try await store.commit(batch).insertedCount == 1)
        }
    }

    @Test("A successful commit during recovery returns the checkpoint to active")
    func recoveryCommitReactivates() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            try await store.establishInitialCheckpoint(for: scope, at: SyntheticData.cursor(0))
            try await store.updateCheckpointStatus(for: scope, to: .recovering)

            let result = try await store.commit(CollectionBatch(
                scope: scope, baseCursor: SyntheticData.cursor(0), events: [SyntheticData.event(1)], nextCursor: SyntheticData.cursor(1)
            ))
            #expect(result.checkpoint.status == .active)
            #expect(try await store.checkpoint(for: scope)?.status == .active)
        }
    }

    @Test("The initial checkpoint is never moved by setting it again")
    func initialCheckpointIsStable() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let scope = CheckpointScope.stream(SyntheticData.stream())
            let first = try await store.establishInitialCheckpoint(for: scope, at: SyntheticData.cursor(10))
            let second = try await store.establishInitialCheckpoint(for: scope, at: SyntheticData.cursor(99))
            #expect(first.cursor == SyntheticData.cursor(10))
            #expect(second.cursor == SyntheticData.cursor(10))
        }
    }

    @Test("Account-wide and per-stream checkpoints are independent")
    func accountAndStreamCheckpointsAreIndependent() async throws {
        try await withTemporaryStorage { layout in
            let store = try await makeDatabase(layout).eventReferences
            let account = CheckpointScope.account(sourceID: SyntheticData.sourceID, accountID: SyntheticData.accountID)
            let stream = CheckpointScope.stream(SyntheticData.stream(1))

            try await store.commit(CollectionBatch(
                scope: account,
                baseCursor: nil,
                events: [SyntheticData.event(1, in: SyntheticData.stream(1)), SyntheticData.event(2, in: SyntheticData.stream(2))],
                nextCursor: SyntheticData.cursor(100)
            ))
            try await store.establishInitialCheckpoint(for: stream, at: SyntheticData.cursor(5))

            #expect(try await store.checkpoint(for: account)?.cursor == SyntheticData.cursor(100))
            #expect(try await store.checkpoint(for: stream)?.cursor == SyntheticData.cursor(5))
            #expect(try await store.eventCount() == 2)
        }
    }

    @Test("Analysis policies default to restrictive and round-trip")
    func analysisPolicyRoundTrip() async throws {
        try await withTemporaryStorage { layout in
            let policies = try await makeDatabase(layout).analysisPolicies
            let stream = SyntheticData.stream()
            #expect(try await policies.policy(for: stream) == .default)

            let custom = AnalysisPolicy(
                mode: .contextual,
                contextPolicy: .boundedAutomatic(maxEvents: 25),
                externalAIPermission: .allowed,
                instructions: "Synthetic instruction: highlight deadlines."
            )
            try await policies.setPolicy(custom, for: stream)
            #expect(try await policies.policy(for: stream) == custom)
            #expect(try await policies.policy(for: SyntheticData.stream(2)) == .default)
        }
    }
}
