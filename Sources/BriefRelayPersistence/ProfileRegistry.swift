import BriefRelayCore
import Foundation
import GRDB

/// App-level registry of profiles, stored in `app.sqlite`.
///
/// Holds no source data and no credentials (ARCHITECTURE.md §5).
public final class ProfileRegistry: Sendable {
    let writer: any DatabaseWriter

    /// Opens or creates the registry in `layout`.
    public static func open(layout: StorageLayout) throws -> ProfileRegistry {
        try layout.prepareRoot()
        let queue = try DatabaseQueue(
            path: layout.registryDatabaseURL.path,
            configuration: DatabaseConfiguration.make(label: "BriefRelay.registry")
        )
        return try ProfileRegistry(writer: queue)
    }

    init(writer: any DatabaseWriter) throws {
        let migrator = RegistrySchema.migrator
        if try writer.read({ try migrator.hasBeenSuperseded($0) }) {
            throw PersistenceError.schemaTooNew
        }
        try migrator.migrate(writer)
        self.writer = writer
    }

    public func profiles() async throws -> [Profile] {
        try await writer.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM profile ORDER BY created_at, id")
                .map(Self.profile(from:))
        }
    }

    public func defaultProfile() async throws -> Profile? {
        try await writer.read { db in
            try Row.fetchOne(db, sql: "SELECT * FROM profile WHERE is_default = 1")
                .map(Self.profile(from:))
        }
    }

    /// Returns the default profile, creating the Personal profile if none exists.
    /// Idempotent.
    public func ensureDefaultPersonalProfile(now: Date = Date()) async throws -> Profile {
        try await writer.write { db in
            if let row = try Row.fetchOne(db, sql: "SELECT * FROM profile WHERE is_default = 1") {
                return try Self.profile(from: row)
            }
            let profile = Profile(name: Profile.defaultPersonalName, kind: .personal, createdAt: now)
            try Self.insert(profile, isDefault: true, db)
            return profile
        }
    }

    /// Creates an additional profile. Not exposed in the MVP UI.
    public func createProfile(name: String, kind: ProfileKind, now: Date = Date()) async throws -> Profile {
        let profile = Profile(name: name, kind: kind, createdAt: now)
        try profile.validate()
        try await writer.write { db in
            try Self.insert(profile, isDefault: false, db)
        }
        return profile
    }

    public func schemaStatus() async throws -> SchemaStatus {
        try await writer.read { db in try RegistrySchema.migrator.status(db) }
    }

    private static func insert(_ profile: Profile, isDefault: Bool, _ db: Database) throws {
        try db.execute(
            sql: """
            INSERT INTO profile (id, name, kind, is_enabled, is_default, created_at)
            VALUES (?, ?, ?, ?, ?, ?)
            """,
            arguments: [
                profile.id.canonicalString,
                profile.name,
                profile.kind.rawValue,
                profile.isEnabled,
                isDefault,
                profile.createdAt,
            ]
        )
    }

    private static func profile(from row: Row) throws -> Profile {
        guard let id = ProfileID(canonicalString: row["id"]) else {
            throw PersistenceError.corruptValue(table: "profile", column: "id")
        }
        guard let kind = ProfileKind(rawValue: row["kind"]) else {
            throw PersistenceError.corruptValue(table: "profile", column: "kind")
        }
        return Profile(
            id: id,
            name: row["name"],
            kind: kind,
            isEnabled: row["is_enabled"],
            createdAt: row["created_at"]
        )
    }
}
