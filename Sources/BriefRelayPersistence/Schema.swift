import BriefRelayCore
import GRDB

/// Builds a column CHECK constraint restricting values to a fixed set.
private func oneOf(_ values: [String]) -> @Sendable (Column) -> any SQLExpressible {
    { column in values.contains(column) }
}

/// Migrations for the app-level profile registry (`app.sqlite`).
///
/// Merged migrations must never be edited. Add new ones instead (AGENTS.md §3).
enum RegistrySchema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_profiles") { db in
            try db.create(table: "profile") { t in
                t.column("id", .text).primaryKey()
                t.column("name", .text).notNull()
                    .check { length($0) > 0 && length($0) <= Profile.maxNameLength }
                t.column("kind", .text).notNull()
                    .check(oneOf(ProfileKind.allCases.map(\.rawValue)))
                t.column("is_enabled", .boolean).notNull().defaults(to: true)
                t.column("is_default", .boolean).notNull().defaults(to: false)
                t.column("created_at", .datetime).notNull()
            }
            // At most one default profile.
            try db.create(
                index: "profile_single_default",
                on: "profile",
                columns: ["is_default"],
                options: .unique,
                condition: Column("is_default") == true
            )
        }
        return migrator
    }
}

/// Migrations for a per-profile database (`profile.sqlite`).
///
/// The schema stores references, metadata and checkpoints only. There is no column
/// for message bodies, subjects, previews or snippets (ARCHITECTURE.md §9).
enum ProfileSchema {
    static var migrator: DatabaseMigrator {
        var migrator = DatabaseMigrator()
        migrator.registerMigration("v1_initial") { db in
            // Binds the database file to exactly one profile.
            try db.create(table: "profile_binding") { t in
                t.column("singleton", .integer).primaryKey().check { $0 == 1 }
                t.column("profile_id", .text).notNull()
                t.column("created_at", .datetime).notNull()
            }

            try db.create(table: "source") { t in
                t.column("id", .text).primaryKey()
                t.column("connector_type", .text).notNull()
                t.column("is_enabled", .boolean).notNull().defaults(to: true)
                t.column("created_at", .datetime).notNull()
            }

            try db.create(table: "source_event") { t in
                t.autoIncrementedPrimaryKey("id")
                t.column("source_id", .text).notNull()
                    .references("source", column: "id", onDelete: .cascade)
                t.column("account_id", .text).notNull()
                t.column("stream_id", .text).notNull()
                t.column("external_id", .text).notNull()
                t.column("kind", .text).notNull()
                    .check(oneOf(EventKind.allCases.map(\.rawValue)))
                t.column("direction", .text).notNull()
                    .check(oneOf(EventDirection.allCases.map(\.rawValue)))
                t.column("source_timestamp", .datetime)
                t.column("collected_at", .datetime).notNull()
                t.column("sender_ref", .text)
                t.column("thread_ref", .text)
                t.column("content_locator", .blob).notNull()
                t.column("content_locator_version", .integer).notNull()
                t.column("read_state", .text).notNull()
                    .check(oneOf(ReadState.allCases.map(\.rawValue)))
                t.column("analysis_status", .text).notNull()
                    .check(oneOf(AnalysisStatus.allCases.map(\.rawValue)))
                t.uniqueKey(["source_id", "account_id", "stream_id", "external_id"])
            }
            try db.create(
                index: "source_event_on_stream",
                on: "source_event",
                columns: ["source_id", "account_id", "stream_id", "collected_at"]
            )
            try db.create(
                index: "source_event_on_analysis_status",
                on: "source_event",
                columns: ["analysis_status"]
            )

            // stream_id is '' for account-wide checkpoints (CheckpointScope.account).
            try db.create(table: "checkpoint") { t in
                t.column("source_id", .text).notNull()
                    .references("source", column: "id", onDelete: .cascade)
                t.column("account_id", .text).notNull()
                t.column("stream_id", .text).notNull()
                t.column("cursor", .blob).notNull()
                t.column("cursor_version", .integer).notNull()
                t.column("status", .text).notNull()
                    .check(oneOf(CheckpointStatus.allCases.map(\.rawValue)))
                t.column("updated_at", .datetime).notNull()
                t.primaryKey(["source_id", "account_id", "stream_id"])
            }

            try db.create(table: "analysis_policy") { t in
                t.column("source_id", .text).notNull()
                    .references("source", column: "id", onDelete: .cascade)
                t.column("account_id", .text).notNull()
                t.column("stream_id", .text).notNull()
                t.column("mode", .text).notNull()
                    .check(oneOf(AnalysisMode.allCases.map(\.rawValue)))
                t.column("context_policy", .text).notNull()
                    .check(oneOf(["none", "onDemand", "boundedAutomatic"]))
                t.column("context_max_events", .integer)
                t.column("external_ai_permission", .text).notNull()
                    .check(oneOf(ExternalAIPermission.allCases.map(\.rawValue)))
                t.column("instructions", .text)
                t.column("updated_at", .datetime).notNull()
                t.primaryKey(["source_id", "account_id", "stream_id"])
                t.check(sql: "(context_policy = 'boundedAutomatic') = (context_max_events IS NOT NULL)")
            }
        }
        return migrator
    }
}
