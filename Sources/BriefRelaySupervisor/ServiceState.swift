import BriefRelayCore
import BriefRelayPersistence
import Foundation

/// Overall state of the BriefRelay service.
public enum ServiceState: Equatable, Sendable {
    case stopped
    case starting
    case running
    /// Collection and processing are paused by the user. Storage stays open.
    case paused
    /// Startup failed. The message is user-facing and contains no sensitive data.
    case failed(message: String)
}

/// Health of one profile's database.
public enum DatabaseHealth: Equatable, Sendable {
    case ready(schemaVersion: String)
    case failed(message: String)
}

/// Status of one profile, as shown in the UI.
public struct ProfileStatus: Identifiable, Equatable, Sendable {
    public let profile: Profile
    public let database: DatabaseHealth

    public var id: ProfileID { profile.id }

    public init(profile: Profile, database: DatabaseHealth) {
        self.profile = profile
        self.database = database
    }
}

/// Live resources of one running profile.
///
/// Holds only immutable references for now, so it is a `Sendable` struct rather than
/// the actor ARCHITECTURE.md §4 describes. It becomes an actor once it owns workers.
public struct ProfileRuntime: Sendable {
    public let profile: Profile
    public let database: ProfileDatabase

    public init(profile: Profile, database: ProfileDatabase) {
        self.profile = profile
        self.database = database
    }
}

enum UserFacingError {
    /// A short message that is safe to show in the UI. Database paths are not included.
    static func message(for error: any Error) -> String {
        if let error = error as? PersistenceError {
            return error.errorDescription ?? "Storage error."
        }
        if error is DomainValidationError {
            return "Invalid configuration."
        }
        return "Storage is unavailable."
    }
}
