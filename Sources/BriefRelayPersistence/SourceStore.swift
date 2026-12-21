import BriefRelayCore
import Foundation
import GRDB

/// Configured sources of one profile.
public struct SourceStore: Sendable {
    let writer: any DatabaseWriter

    /// Registers a source. Idempotent for the same ID and connector type.
    public func register(_ source: Source) async throws {
        try source.connectorType.validate()
        try await writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO source (id, connector_type, is_enabled, created_at) VALUES (?, ?, ?, ?)
                ON CONFLICT (id) DO NOTHING
                """,
                arguments: [source.id.canonicalString, source.connectorType.rawValue, source.isEnabled, source.createdAt]
            )
            let stored = try String.fetchOne(
                db,
                sql: "SELECT connector_type FROM source WHERE id = ?",
                arguments: [source.id.canonicalString]
            )
            guard stored == source.connectorType.rawValue else {
                throw PersistenceError.sourceConflict(source.id)
            }
        }
    }

    public func source(id: SourceID) async throws -> Source? {
        try await writer.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM source WHERE id = ?",
                arguments: [id.canonicalString]
            ) else { return nil }
            return Source(
                id: id,
                connectorType: ConnectorType(rawValue: row["connector_type"]),
                isEnabled: row["is_enabled"],
                createdAt: row["created_at"]
            )
        }
    }
}
