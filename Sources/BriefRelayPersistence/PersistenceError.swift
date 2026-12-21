import BriefRelayCore
import Foundation

/// Persistence-layer failures. Messages contain no source identifiers or content.
public enum PersistenceError: Error, Equatable, Sendable {
    /// The database was written by a newer BriefRelay version.
    case schemaTooNew
    /// The database file belongs to a different profile.
    case profileMismatch(expected: ProfileID)
    /// The checkpoint is paused. Only the user can resume it (ARCHITECTURE.md §6.2).
    case streamPaused
    /// The batch was based on a cursor that is no longer the stored checkpoint.
    case checkpointConflict
    /// A source with this ID exists with a different connector type.
    case sourceConflict(SourceID)
    /// A stored value could not be decoded.
    case corruptValue(table: String, column: String)
}

extension PersistenceError: LocalizedError {
    public var errorDescription: String? {
        switch self {
        case .schemaTooNew:
            "The database was created by a newer version of BriefRelay."
        case .profileMismatch:
            "The database belongs to a different profile."
        case .streamPaused:
            "Collection for this stream is paused."
        case .checkpointConflict:
            "The checkpoint changed while collecting. The batch was not saved."
        case .sourceConflict:
            "A source with the same identifier but a different type already exists."
        case .corruptValue(let table, let column):
            "Stored data is invalid (\(table).\(column))."
        }
    }
}
