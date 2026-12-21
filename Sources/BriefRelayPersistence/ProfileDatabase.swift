import BriefRelayCore
import Foundation
import GRDB

/// A single profile's SQLite database (`Profiles/<uuid>/profile.sqlite`).
///
/// Each database is bound to one profile ID on creation. Opening it for a different
/// profile fails, which guards against mixing profile data (ARCHITECTURE.md §5).
public final class ProfileDatabase: Sendable {
    public let profileID: ProfileID
    let writer: any DatabaseWriter

    /// Opens or creates the database for `profileID` in `layout`, then migrates and
    /// validates it.
    public static func open(layout: StorageLayout, profileID: ProfileID) throws -> ProfileDatabase {
        try layout.prepareProfileDirectory(for: profileID)
        let pool = try DatabasePool(
            path: layout.profileDatabaseURL(for: profileID).path,
            configuration: DatabaseConfiguration.make(label: "BriefRelay.profile")
        )
        return try ProfileDatabase(writer: pool, profileID: profileID)
    }

    init(writer: any DatabaseWriter, profileID: ProfileID, now: Date = Date()) throws {
        let migrator = ProfileSchema.migrator
        if try writer.read({ try migrator.hasBeenSuperseded($0) }) {
            throw PersistenceError.schemaTooNew
        }
        try migrator.migrate(writer)
        try writer.write { db in
            let bound = try String.fetchOne(db, sql: "SELECT profile_id FROM profile_binding WHERE singleton = 1")
            if let bound {
                guard bound == profileID.canonicalString else {
                    throw PersistenceError.profileMismatch(expected: profileID)
                }
            } else {
                try db.execute(
                    sql: "INSERT INTO profile_binding (singleton, profile_id, created_at) VALUES (1, ?, ?)",
                    arguments: [profileID.canonicalString, now]
                )
            }
        }
        self.profileID = profileID
        self.writer = writer
    }

    public func schemaStatus() async throws -> SchemaStatus {
        try await writer.read { db in try ProfileSchema.migrator.status(db) }
    }

    public var sources: SourceStore { SourceStore(writer: writer) }
    public var eventReferences: EventReferenceStore { EventReferenceStore(writer: writer) }
    public var analysisPolicies: AnalysisPolicyStore { AnalysisPolicyStore(writer: writer) }
}

/// Column values identifying a checkpoint or policy scope.
struct ScopeColumns {
    /// Stored `stream_id` for account-wide scopes. Stream IDs are validated as non-empty,
    /// so this cannot collide with a real stream.
    static let accountWideStreamID = ""

    let sourceID: String
    let accountID: String
    let streamID: String

    init(_ scope: CheckpointScope) {
        sourceID = scope.sourceID.canonicalString
        accountID = scope.accountID
        switch scope {
        case .stream(let stream): streamID = stream.streamID
        case .account: streamID = Self.accountWideStreamID
        }
    }

    init(_ stream: StreamKey) {
        self.init(.stream(stream))
    }

    var arguments: StatementArguments { [sourceID, accountID, streamID] }
}
