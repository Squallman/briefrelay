import Foundation

/// How events in a stream are analyzed (ARCHITECTURE.md §9).
public enum AnalysisMode: String, Sendable, CaseIterable {
    case disabled
    case classificationOnly
    case contextual
    case periodicDigest
}

/// How much earlier source history the analyzer may retrieve.
public enum ContextPolicy: Hashable, Sendable {
    case none
    case onDemand
    /// Automatically retrieve at most `maxEvents` earlier events.
    case boundedAutomatic(maxEvents: Int)

    public static let maxContextEvents = 500

    public func validate() throws {
        if case .boundedAutomatic(let maxEvents) = self,
           !(1...Self.maxContextEvents).contains(maxEvents) {
            throw DomainValidationError.invalidContextWindow
        }
    }
}

/// Whether stream content may be sent to an external AI provider.
public enum ExternalAIPermission: String, Sendable, CaseIterable {
    /// Default for new or unknown streams: content must not leave the device.
    case notDecided
    case allowed
    case denied
}

/// Per-stream analysis configuration.
///
/// The default is the most restrictive policy: no analysis and no external processing
/// until the user decides (ARCHITECTURE.md §9).
public struct AnalysisPolicy: Hashable, Sendable {
    public var mode: AnalysisMode
    public var contextPolicy: ContextPolicy
    public var externalAIPermission: ExternalAIPermission
    /// Additional user instructions passed to the analyzer as configuration.
    public var instructions: String?

    public init(
        mode: AnalysisMode,
        contextPolicy: ContextPolicy,
        externalAIPermission: ExternalAIPermission,
        instructions: String? = nil
    ) {
        self.mode = mode
        self.contextPolicy = contextPolicy
        self.externalAIPermission = externalAIPermission
        self.instructions = instructions
    }

    public static let `default` = AnalysisPolicy(
        mode: .disabled,
        contextPolicy: .none,
        externalAIPermission: .notDecided
    )

    /// Whether this policy alone permits sending content to an external AI provider.
    /// The Policy Engine will add profile and organization rules on top of this.
    public var permitsExternalProcessing: Bool {
        mode != .disabled && externalAIPermission == .allowed
    }

    public func validate() throws {
        try contextPolicy.validate()
    }
}
