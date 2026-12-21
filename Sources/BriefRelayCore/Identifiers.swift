import Foundation

/// Stable identifier of a profile. Also used as the profile's storage directory name.
public struct ProfileID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public init?(canonicalString: String) {
        guard let uuid = UUID(uuidString: canonicalString) else { return nil }
        self.init(uuid)
    }

    /// Lowercase UUID string used for file names and database columns.
    public var canonicalString: String { rawValue.uuidString.lowercased() }

    public var description: String { canonicalString }
}

/// Stable identifier of a configured source instance within a profile.
public struct SourceID: Hashable, Sendable, CustomStringConvertible {
    public let rawValue: UUID

    public init(_ rawValue: UUID = UUID()) {
        self.rawValue = rawValue
    }

    public init?(canonicalString: String) {
        guard let uuid = UUID(uuidString: canonicalString) else { return nil }
        self.init(uuid)
    }

    /// Lowercase UUID string used for database columns.
    public var canonicalString: String { rawValue.uuidString.lowercased() }

    public var description: String { canonicalString }
}
