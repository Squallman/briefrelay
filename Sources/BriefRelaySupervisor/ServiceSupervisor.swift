import BriefRelayCore
import BriefRelayPersistence
import Foundation
import Observation

/// Owns the service lifecycle: startup, pause, resume and stop (ARCHITECTURE.md §4, §12.1).
///
/// Main-actor isolated because the UI observes it. Blocking work runs in
/// `ServiceBootstrap` off the main actor.
@MainActor
@Observable
public final class ServiceSupervisor {
    public private(set) var state: ServiceState = .stopped
    public private(set) var profileStatuses: [ProfileStatus] = []
    public private(set) var startedAt: Date?

    @ObservationIgnored private var runtimes: [ProfileRuntime] = []
    @ObservationIgnored private let layoutProvider: @Sendable () throws -> StorageLayout
    @ObservationIgnored private let logger = BriefRelayLog.logger(category: "supervisor")

    /// - Parameter layoutProvider: Resolves where data is stored. Called on each start.
    public init(layoutProvider: @escaping @Sendable () throws -> StorageLayout) {
        self.layoutProvider = layoutProvider
    }

    /// Whether any profile failed to initialize.
    public var hasProfileFailures: Bool {
        profileStatuses.contains { if case .failed = $0.database { true } else { false } }
    }

    /// The runtime of a profile that started successfully.
    public func runtime(for id: ProfileID) -> ProfileRuntime? {
        runtimes.first { $0.profile.id == id }
    }

    public func start() async {
        switch state {
        case .stopped, .failed: break
        case .starting, .running, .paused: return
        }
        state = .starting
        logger.info("Starting service")
        do {
            let layout = try layoutProvider()
            let result = try await ServiceBootstrap.run(layout: layout)
            // stop() may have been called while starting.
            guard state == .starting else { return }
            runtimes = result.runtimes
            profileStatuses = result.statuses
            startedAt = Date()
            state = .running
            logger.info("Service running with \(result.runtimes.count, privacy: .public) profile(s)")
        } catch {
            guard state == .starting else { return }
            state = .failed(message: UserFacingError.message(for: error))
            logger.error("Service failed to start: \(String(describing: error), privacy: .private)")
        }
    }

    /// Pauses collection and processing. No workers exist yet, so this only changes state.
    public func pause() {
        guard state == .running else { return }
        state = .paused
        logger.info("Service paused")
    }

    public func resume() {
        guard state == .paused else { return }
        state = .running
        logger.info("Service resumed")
    }

    /// Releases all profile runtimes and their databases.
    public func stop() {
        runtimes = []
        profileStatuses = []
        startedAt = nil
        state = .stopped
        logger.info("Service stopped")
    }
}
