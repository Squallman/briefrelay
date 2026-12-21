import BriefRelayCore
@testable import BriefRelayPersistence
import BriefRelayTestSupport
import Foundation
import GRDB
import Testing

@Suite("Profile isolation")
struct ProfileIsolationTests {
    @Test("The default Personal profile is created exactly once")
    func defaultProfileIsIdempotent() async throws {
        try await withTemporaryStorage { layout in
            let first = try await ProfileRegistry.open(layout: layout).ensureDefaultPersonalProfile()
            let second = try await ProfileRegistry.open(layout: layout).ensureDefaultPersonalProfile()

            #expect(first.id == second.id)
            #expect(first.kind == .personal)
            #expect(first.name == "Personal")

            let reopened = try ProfileRegistry.open(layout: layout)
            #expect(try await reopened.profiles().count == 1)
            #expect(try await reopened.defaultProfile()?.id == first.id)
        }
    }

    @Test("Each profile has its own database file")
    func separateDatabaseFiles() async throws {
        try await withTemporaryStorage { layout in
            let registry = try ProfileRegistry.open(layout: layout)
            let personal = try await registry.ensureDefaultPersonalProfile()
            let custom = try await registry.createProfile(name: "Sample Custom", kind: .custom)

            _ = try ProfileDatabase.open(layout: layout, profileID: personal.id)
            _ = try ProfileDatabase.open(layout: layout, profileID: custom.id)

            let personalURL = layout.profileDatabaseURL(for: personal.id)
            let customURL = layout.profileDatabaseURL(for: custom.id)
            #expect(personalURL != customURL)
            #expect(FileManager.default.fileExists(atPath: personalURL.path))
            #expect(FileManager.default.fileExists(atPath: customURL.path))
        }
    }

    @Test("Events written to one profile are invisible to another")
    func eventsDoNotCrossProfiles() async throws {
        try await withTemporaryStorage { layout in
            let first = try ProfileDatabase.open(layout: layout, profileID: ProfileID())
            let second = try ProfileDatabase.open(layout: layout, profileID: ProfileID())
            let stream = SyntheticData.stream()

            try await first.sources.register(SyntheticData.source())
            try await first.eventReferences.commit(CollectionBatch(
                scope: .stream(stream),
                baseCursor: nil,
                events: [SyntheticData.event(1), SyntheticData.event(2)],
                nextCursor: SyntheticData.cursor(2)
            ))

            #expect(try await first.eventReferences.eventCount() == 2)
            #expect(try await second.eventReferences.eventCount() == 0)
            #expect(try await second.eventReferences.checkpoint(for: .stream(stream)) == nil)
            #expect(try await second.sources.source(id: SyntheticData.sourceID) == nil)
        }
    }

    @Test("A database cannot be opened for a different profile")
    func databaseIsBoundToProfile() async throws {
        try await withTemporaryStorage { layout in
            let owner = ProfileID()
            let intruder = ProfileID()
            _ = try ProfileDatabase.open(layout: layout, profileID: owner)

            // Simulate a misplaced file: put the owner's database in the intruder's location.
            try FileManager.default.createDirectory(at: layout.profileDirectory(for: intruder), withIntermediateDirectories: true)
            try FileManager.default.copyItem(at: layout.profileDatabaseURL(for: owner), to: layout.profileDatabaseURL(for: intruder))

            #expect(throws: PersistenceError.profileMismatch(expected: intruder)) {
                _ = try ProfileDatabase.open(layout: layout, profileID: intruder)
            }
        }
    }

    @Test("The registry stores no source data")
    func registryHasNoSourceTables() async throws {
        try await withTemporaryStorage { layout in
            let registry = try ProfileRegistry.open(layout: layout)
            let tables = try await registry.writer.read { db in
                try String.fetchAll(db, sql: "SELECT name FROM sqlite_master WHERE type = 'table' AND name NOT LIKE 'sqlite_%'")
            }
            #expect(Set(tables) == ["grdb_migrations", "profile"])
        }
    }

    @Test("Storage directories are accessible to the owner only")
    func directoriesArePrivate() async throws {
        try await withTemporaryStorage { layout in
            let id = ProfileID()
            _ = try ProfileDatabase.open(layout: layout, profileID: id)
            for url in [layout.rootDirectory, layout.profilesDirectory, layout.profileDirectory(for: id)] {
                let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
                let permissions = (attributes[.posixPermissions] as? NSNumber)?.intValue
                #expect(permissions == 0o700)
            }
        }
    }

    @Test("A database written by a newer version is rejected")
    func newerSchemaIsRejected() async throws {
        try await withTemporaryStorage { layout in
            let id = ProfileID()
            let database = try ProfileDatabase.open(layout: layout, profileID: id)
            try await database.writer.write { db in
                try db.execute(sql: "INSERT INTO grdb_migrations (identifier) VALUES ('v999_from_the_future')")
            }
            #expect(throws: PersistenceError.schemaTooNew) {
                _ = try ProfileDatabase.open(layout: layout, profileID: id)
            }
        }
    }
}
