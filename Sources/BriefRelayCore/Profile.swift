import Foundation

/// The kind of a profile. Only `.personal` is used in the MVP.
public enum ProfileKind: String, Sendable, CaseIterable {
    case personal
    case work
    case custom
}

/// An isolated set of sources, credentials, policies and storage.
///
/// Each profile owns a separate SQLite database and Keychain namespace.
/// See ARCHITECTURE.md §5.
public struct Profile: Identifiable, Hashable, Sendable {
    public static let maxNameLength = 100
    public static let defaultPersonalName = "Personal"

    public let id: ProfileID
    public var name: String
    public var kind: ProfileKind
    public var isEnabled: Bool
    public let createdAt: Date

    public init(
        id: ProfileID = ProfileID(),
        name: String,
        kind: ProfileKind,
        isEnabled: Bool = true,
        createdAt: Date
    ) {
        self.id = id
        self.name = name
        self.kind = kind
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }

    public func validate() throws {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed == name, name.count <= Self.maxNameLength else {
            throw DomainValidationError.invalidProfileName
        }
    }
}
