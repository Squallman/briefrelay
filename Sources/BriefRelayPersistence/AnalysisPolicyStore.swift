import BriefRelayCore
import Foundation
import GRDB

/// Per-stream analysis policies of one profile.
public struct AnalysisPolicyStore: Sendable {
    let writer: any DatabaseWriter

    /// The stream's policy, or `AnalysisPolicy.default` (most restrictive) if none is set.
    public func policy(for stream: StreamKey) async throws -> AnalysisPolicy {
        let columns = ScopeColumns(stream)
        return try await writer.read { db in
            guard let row = try Row.fetchOne(
                db,
                sql: "SELECT * FROM analysis_policy WHERE source_id = ? AND account_id = ? AND stream_id = ?",
                arguments: columns.arguments
            ) else { return .default }
            return try Self.policy(from: row)
        }
    }

    public func setPolicy(_ policy: AnalysisPolicy, for stream: StreamKey, now: Date = Date()) async throws {
        try stream.validate()
        try policy.validate()
        let columns = ScopeColumns(stream)
        let (contextName, contextMax): (String, Int?) = switch policy.contextPolicy {
        case .none: ("none", nil)
        case .onDemand: ("onDemand", nil)
        case .boundedAutomatic(let maxEvents): ("boundedAutomatic", maxEvents)
        }
        try await writer.write { db in
            try db.execute(
                sql: """
                INSERT INTO analysis_policy (
                    source_id, account_id, stream_id, mode, context_policy, context_max_events,
                    external_ai_permission, instructions, updated_at
                ) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)
                ON CONFLICT (source_id, account_id, stream_id) DO UPDATE SET
                    mode = excluded.mode,
                    context_policy = excluded.context_policy,
                    context_max_events = excluded.context_max_events,
                    external_ai_permission = excluded.external_ai_permission,
                    instructions = excluded.instructions,
                    updated_at = excluded.updated_at
                """,
                arguments: columns.arguments + [
                    policy.mode.rawValue,
                    contextName,
                    contextMax,
                    policy.externalAIPermission.rawValue,
                    policy.instructions,
                    now,
                ]
            )
        }
    }

    private static func policy(from row: Row) throws -> AnalysisPolicy {
        guard let mode = AnalysisMode(rawValue: row["mode"]) else {
            throw PersistenceError.corruptValue(table: "analysis_policy", column: "mode")
        }
        guard let permission = ExternalAIPermission(rawValue: row["external_ai_permission"]) else {
            throw PersistenceError.corruptValue(table: "analysis_policy", column: "external_ai_permission")
        }
        let contextName: String = row["context_policy"]
        let contextPolicy: ContextPolicy
        switch contextName {
        case "none": contextPolicy = .none
        case "onDemand": contextPolicy = .onDemand
        case "boundedAutomatic":
            guard let maxEvents: Int = row["context_max_events"] else {
                throw PersistenceError.corruptValue(table: "analysis_policy", column: "context_max_events")
            }
            contextPolicy = .boundedAutomatic(maxEvents: maxEvents)
        default:
            throw PersistenceError.corruptValue(table: "analysis_policy", column: "context_policy")
        }
        return AnalysisPolicy(
            mode: mode,
            contextPolicy: contextPolicy,
            externalAIPermission: permission,
            instructions: row["instructions"]
        )
    }
}
