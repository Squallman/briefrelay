import Foundation

/// Errors raised when domain values violate their invariants.
///
/// Cases deliberately carry field names and indexes only, never identifier values,
/// so that errors can be logged without exposing source-specific identifiers.
public enum DomainValidationError: Error, Equatable, Sendable {
    case emptyIdentifier(field: String)
    case identifierTooLong(field: String, maxBytes: Int)
    case eventOutsideScope(index: Int)
    case invalidProfileName
    case invalidConnectorType
    case invalidContextWindow
}

enum Validation {
    /// Upper bound for source-specific identifiers, in UTF-8 bytes.
    static let maxIdentifierBytes = 1024

    static func identifier(_ value: String, field: String) throws {
        guard !value.isEmpty else {
            throw DomainValidationError.emptyIdentifier(field: field)
        }
        guard value.utf8.count <= maxIdentifierBytes else {
            throw DomainValidationError.identifierTooLong(field: field, maxBytes: maxIdentifierBytes)
        }
    }
}
