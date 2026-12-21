import BriefRelayCore
import BriefRelayPersistence
import Foundation

/// Synthetic, fictional test data. Never use real identifiers or content (AGENTS.md §6).
public enum SyntheticData {
    /// 2026-01-01T00:00:00Z.
    public static let fixedDate = Date(timeIntervalSince1970: 1_767_225_600)

    public static let sourceID = SourceID(UUID(uuidString: "00000000-0000-4000-8000-000000000001")!)
    public static let otherSourceID = SourceID(UUID(uuidString: "00000000-0000-4000-8000-000000000002")!)
    public static let accountID = "synthetic-account-1"

    public static func source(_ id: SourceID = sourceID) -> Source {
        Source(id: id, connectorType: .synthetic, createdAt: fixedDate)
    }

    public static func stream(_ number: Int = 1, sourceID: SourceID = sourceID) -> StreamKey {
        StreamKey(sourceID: sourceID, accountID: accountID, streamID: "synthetic-stream-\(number)")
    }

    public static func event(_ number: Int, in stream: StreamKey = stream()) -> SourceEvent {
        event(externalID: "synthetic-event-\(number)", in: stream, number: number)
    }

    public static func event(externalID: String, in stream: StreamKey = stream(), number: Int = 0) -> SourceEvent {
        SourceEvent(
            key: SourceEventKey(stream: stream, externalID: externalID),
            kind: .message,
            direction: .incoming,
            sourceTimestamp: fixedDate.addingTimeInterval(TimeInterval(number)),
            collectedAt: fixedDate.addingTimeInterval(TimeInterval(number) + 60),
            senderRef: "synthetic-sender-a",
            contentLocator: ContentLocator(version: 1, opaque: Data("locator-\(externalID)".utf8)),
            readState: .unread
        )
    }

    public static func cursor(_ number: Int) -> Cursor {
        Cursor(version: 1, data: Data("cursor-\(number)".utf8))
    }
}

/// Runs `body` with a storage layout in a fresh temporary directory, then removes it.
/// Runs on the caller's actor, so main-actor tests can use it.
public func withTemporaryStorage<T>(
    isolation: isolated (any Actor)? = #isolation,
    _ body: (StorageLayout) async throws -> T
) async throws -> T {
    let root = FileManager.default.temporaryDirectory
        .appending(path: "BriefRelayTests-\(UUID().uuidString)", directoryHint: .isDirectory)
    defer { try? FileManager.default.removeItem(at: root) }
    return try await body(StorageLayout(rootDirectory: root))
}
