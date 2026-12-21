import Foundation

/// Opaque, versioned, connector-owned collection cursor (ARCHITECTURE.md §6.2).
///
/// Its meaning differs per source (row ID, history ID, server token, ...).
/// Descriptions are redacted.
public struct Cursor: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let version: Int
    public let data: Data

    public init(version: Int, data: Data) {
        self.version = version
        self.data = data
    }

    public var description: String { "Cursor(version: \(version), bytes: \(data.count))" }
    public var debugDescription: String { description }
}

/// What a checkpoint tracks: a single stream, or an account-wide change feed.
public enum CheckpointScope: Hashable, Sendable {
    case stream(StreamKey)
    case account(sourceID: SourceID, accountID: String)

    public var sourceID: SourceID {
        switch self {
        case .stream(let stream): stream.sourceID
        case .account(let sourceID, _): sourceID
        }
    }

    public var accountID: String {
        switch self {
        case .stream(let stream): stream.accountID
        case .account(_, let accountID): accountID
        }
    }

    /// Whether an event belongs to this scope.
    public func contains(_ key: SourceEventKey) -> Bool {
        switch self {
        case .stream(let stream):
            key.stream == stream
        case .account(let sourceID, let accountID):
            key.stream.sourceID == sourceID && key.stream.accountID == accountID
        }
    }

    public func validate() throws {
        switch self {
        case .stream(let stream):
            try stream.validate()
        case .account(_, let accountID):
            try Validation.identifier(accountID, field: "accountID")
        }
    }
}

/// Collection state of a checkpoint (ARCHITECTURE.md §6.2).
public enum CheckpointStatus: String, Sendable, CaseIterable {
    /// Normal incremental collection.
    case active
    /// The cursor became invalid and bounded recovery is in progress.
    case recovering
    /// Recovery was not possible. Only the user can resume the stream.
    case paused
}

public struct Checkpoint: Hashable, Sendable {
    public let scope: CheckpointScope
    public var cursor: Cursor
    public var status: CheckpointStatus
    public var updatedAt: Date

    public init(scope: CheckpointScope, cursor: Cursor, status: CheckpointStatus, updatedAt: Date) {
        self.scope = scope
        self.cursor = cursor
        self.status = status
        self.updatedAt = updatedAt
    }
}

/// The result of one collection pass over a scope: event references plus the next cursor.
///
/// References and the next cursor are persisted atomically, or not at all.
public struct CollectionBatch: Sendable {
    public let scope: CheckpointScope
    /// The cursor the connector started from. `nil` if no checkpoint existed.
    /// Used to reject commits based on a stale checkpoint.
    public let baseCursor: Cursor?
    public let events: [SourceEvent]
    public let nextCursor: Cursor

    public init(scope: CheckpointScope, baseCursor: Cursor?, events: [SourceEvent], nextCursor: Cursor) {
        self.scope = scope
        self.baseCursor = baseCursor
        self.events = events
        self.nextCursor = nextCursor
    }

    public func validate() throws {
        try scope.validate()
        for (index, event) in events.enumerated() {
            try event.validate()
            guard scope.contains(event.key) else {
                throw DomainValidationError.eventOutsideScope(index: index)
            }
        }
    }
}

/// Outcome of committing a `CollectionBatch`.
public struct CommitResult: Equatable, Sendable {
    public let insertedCount: Int
    public let duplicateCount: Int
    public let checkpoint: Checkpoint

    public init(insertedCount: Int, duplicateCount: Int, checkpoint: Checkpoint) {
        self.insertedCount = insertedCount
        self.duplicateCount = duplicateCount
        self.checkpoint = checkpoint
    }
}
