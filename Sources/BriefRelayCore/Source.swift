import Foundation

/// Identifies the connector implementation behind a source, for example `whatsapp`.
public struct ConnectorType: RawRepresentable, Hashable, Sendable, CustomStringConvertible {
    public let rawValue: String

    public init(rawValue: String) {
        self.rawValue = rawValue
    }

    public static let whatsapp = ConnectorType(rawValue: "whatsapp")
    public static let viber = ConnectorType(rawValue: "viber")
    public static let telegram = ConnectorType(rawValue: "telegram")
    public static let email = ConnectorType(rawValue: "email")
    /// Used by tests and fixtures only.
    public static let synthetic = ConnectorType(rawValue: "synthetic")

    public var description: String { rawValue }

    /// Lowercase ASCII letters, digits, `-` and `_`, 1 to 64 characters.
    public func validate() throws {
        let allowed = Set("abcdefghijklmnopqrstuvwxyz0123456789-_")
        guard (1...64).contains(rawValue.count), rawValue.allSatisfy(allowed.contains) else {
            throw DomainValidationError.invalidConnectorType
        }
    }
}

/// A configured source instance within a profile (for example one WhatsApp installation).
///
/// Holds no credentials: secrets live in the Keychain (ARCHITECTURE.md §5).
public struct Source: Identifiable, Hashable, Sendable {
    public let id: SourceID
    public var connectorType: ConnectorType
    public var isEnabled: Bool
    public let createdAt: Date

    public init(id: SourceID = SourceID(), connectorType: ConnectorType, isEnabled: Bool = true, createdAt: Date) {
        self.id = id
        self.connectorType = connectorType
        self.isEnabled = isEnabled
        self.createdAt = createdAt
    }
}
