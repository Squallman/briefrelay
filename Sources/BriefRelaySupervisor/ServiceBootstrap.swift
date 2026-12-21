import BriefRelayCore
import BriefRelayPersistence
import Foundation

/// Result of the startup sequence.
struct BootstrapResult: Sendable {
    let runtimes: [ProfileRuntime]
    let statuses: [ProfileStatus]
}

/// Startup sequence (ARCHITECTURE.md §12.1).
///
/// Implemented in this milestone:
///   1. Load profiles and configuration (creating the default Personal profile).
///   2. Validate database availability and schema for each enabled profile.
/// Not yet implemented, because connectors, AI providers and workers do not exist yet:
///   3–6. Source authentication, desktop app checks, app launch, AI provider checks.
///   7–8. Resuming collection and starting background workers.
enum ServiceBootstrap {
    private static let logger = BriefRelayLog.logger(category: "bootstrap")

    /// Runs off the main actor: opening databases does blocking I/O.
    @concurrent
    static func run(layout: StorageLayout) async throws -> BootstrapResult {
        // Step 1. A registry failure is fatal for the service.
        let registry = try ProfileRegistry.open(layout: layout)
        _ = try await registry.ensureDefaultPersonalProfile()
        let profiles = try await registry.profiles().filter(\.isEnabled)

        // Step 2. A failing profile database does not stop the other profiles.
        var runtimes: [ProfileRuntime] = []
        var statuses: [ProfileStatus] = []
        for profile in profiles {
            do {
                let database = try ProfileDatabase.open(layout: layout, profileID: profile.id)
                let schema = try await database.schemaStatus()
                runtimes.append(ProfileRuntime(profile: profile, database: database))
                statuses.append(ProfileStatus(profile: profile, database: .ready(schemaVersion: schema.version ?? "none")))
                logger.info("Profile database ready (schema \(schema.version ?? "none", privacy: .public))")
            } catch {
                statuses.append(ProfileStatus(profile: profile, database: .failed(message: UserFacingError.message(for: error))))
                logger.error("Profile database failed to open: \(String(describing: error), privacy: .private)")
            }
        }
        return BootstrapResult(runtimes: runtimes, statuses: statuses)
    }
}
