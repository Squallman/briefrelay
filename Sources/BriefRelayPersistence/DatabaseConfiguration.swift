import GRDB

enum DatabaseConfiguration {
    static func make(label: String) -> Configuration {
        var configuration = Configuration()
        configuration.label = label
        configuration.foreignKeysEnabled = true
        return configuration
    }
}

/// Status of a database schema.
public struct SchemaStatus: Equatable, Sendable {
    public let appliedMigrations: [String]
    public let isCurrent: Bool

    /// Identifier of the latest applied migration.
    public var version: String? { appliedMigrations.last }
}

extension DatabaseMigrator {
    func status(_ db: Database) throws -> SchemaStatus {
        let applied = try appliedMigrations(db)
        return SchemaStatus(appliedMigrations: applied, isCurrent: try hasCompletedMigrations(db))
    }
}
