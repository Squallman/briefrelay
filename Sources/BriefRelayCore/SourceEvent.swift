import Foundation

/// Identifies an event stream: a chat, channel, mailbox, repository, and so on.
public struct StreamKey: Hashable, Sendable {
    public let sourceID: SourceID
    /// Account within the source. Source-specific, opaque.
    public let accountID: String
    /// Stream within the account. Source-specific, opaque.
    public let streamID: String

    public init(sourceID: SourceID, accountID: String, streamID: String) {
        self.sourceID = sourceID
        self.accountID = accountID
        self.streamID = streamID
    }

    public func validate() throws {
        try Validation.identifier(accountID, field: "accountID")
        try Validation.identifier(streamID, field: "streamID")
    }
}

/// Stable, profile-scoped identity of a source event (ARCHITECTURE.md §6.1).
///
/// The profile is implied by the database the event is stored in.
public struct SourceEventKey: Hashable, Sendable {
    public let stream: StreamKey
    /// Stable source-specific event identifier, such as a message GUID.
    public let externalID: String

    public init(stream: StreamKey, externalID: String) {
        self.stream = stream
        self.externalID = externalID
    }

    public func validate() throws {
        try stream.validate()
        try Validation.identifier(externalID, field: "externalID")
    }
}

public enum EventKind: String, Sendable, CaseIterable {
    case message
    case email
    case issueUpdate
    case documentChange
    case reviewUpdate
    case other
}

public enum EventDirection: String, Sendable, CaseIterable {
    case incoming
    case outgoing
    case unknown
}

public enum ReadState: String, Sendable, CaseIterable {
    case read
    case unread
    case unknown
}

public enum AnalysisStatus: String, Sendable, CaseIterable {
    case pending
    case done
    case skipped
    case failed
}

/// Opaque, connector-defined data needed to re-fetch an event's content on demand.
///
/// It must never contain the content itself, previews or snippets (ARCHITECTURE.md §6.1).
/// Its descriptions are redacted so it cannot leak identifiers into logs by accident.
public struct ContentLocator: Hashable, Sendable, CustomStringConvertible, CustomDebugStringConvertible {
    public let version: Int
    public let opaque: Data

    public init(version: Int, opaque: Data) {
        self.version = version
        self.opaque = opaque
    }

    public var description: String { "ContentLocator(version: \(version), bytes: \(opaque.count))" }
    public var debugDescription: String { description }
}

/// A normalized reference to a communication or activity event.
///
/// This is a reference, not the event content: bodies are fetched transiently
/// when needed and never persisted (ARCHITECTURE.md §9, §16).
public struct SourceEvent: Hashable, Sendable {
    public let key: SourceEventKey
    public var kind: EventKind
    public var direction: EventDirection
    /// When the event happened at the source, if known.
    public var sourceTimestamp: Date?
    /// When BriefRelay recorded the reference.
    public var collectedAt: Date
    /// Opaque source-specific sender reference.
    public var senderRef: String?
    /// Opaque reply or thread reference.
    public var threadRef: String?
    public var contentLocator: ContentLocator
    public var readState: ReadState
    public var analysisStatus: AnalysisStatus

    public init(
        key: SourceEventKey,
        kind: EventKind,
        direction: EventDirection,
        sourceTimestamp: Date?,
        collectedAt: Date,
        senderRef: String? = nil,
        threadRef: String? = nil,
        contentLocator: ContentLocator,
        readState: ReadState = .unknown,
        analysisStatus: AnalysisStatus = .pending
    ) {
        self.key = key
        self.kind = kind
        self.direction = direction
        self.sourceTimestamp = sourceTimestamp
        self.collectedAt = collectedAt
        self.senderRef = senderRef
        self.threadRef = threadRef
        self.contentLocator = contentLocator
        self.readState = readState
        self.analysisStatus = analysisStatus
    }

    public func validate() throws {
        try key.validate()
    }
}
