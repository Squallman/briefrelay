import BriefRelayCore
import BriefRelayPersistence
@testable import BriefRelaySupervisor
import BriefRelayTestSupport
import Foundation
import Testing

@MainActor
@Suite("Service supervisor")
struct ServiceSupervisorTests {
    @Test("Starting creates the Personal profile and its database")
    func startInitializesStorage() async throws {
        try await withTemporaryStorage { layout in
            let supervisor = ServiceSupervisor(layoutProvider: { layout })
            await supervisor.start()

            #expect(supervisor.state == .running)
            #expect(supervisor.profileStatuses.count == 1)
            let status = try #require(supervisor.profileStatuses.first)
            #expect(status.profile.kind == .personal)
            #expect(status.database == .ready(schemaVersion: "v1_initial"))
            #expect(supervisor.runtime(for: status.profile.id) != nil)
            #expect(FileManager.default.fileExists(atPath: layout.profileDatabaseURL(for: status.profile.id).path))
        }
    }

    @Test("Restarting reuses the existing Personal profile")
    func restartReusesProfile() async throws {
        try await withTemporaryStorage { layout in
            let supervisor = ServiceSupervisor(layoutProvider: { layout })
            await supervisor.start()
            let firstID = supervisor.profileStatuses.first?.profile.id
            supervisor.stop()
            await supervisor.start()
            #expect(supervisor.profileStatuses.map(\.profile.id) == [firstID].compactMap { $0 })
        }
    }

    @Test("Pause, resume and stop follow the allowed transitions")
    func lifecycleTransitions() async throws {
        try await withTemporaryStorage { layout in
            let supervisor = ServiceSupervisor(layoutProvider: { layout })
            supervisor.pause()
            #expect(supervisor.state == .stopped)

            await supervisor.start()
            supervisor.pause()
            #expect(supervisor.state == .paused)
            supervisor.resume()
            #expect(supervisor.state == .running)
            supervisor.stop()
            #expect(supervisor.state == .stopped)
            #expect(supervisor.profileStatuses.isEmpty)
        }
    }

    @Test("Unavailable storage fails the service without crashing")
    func unavailableStorageFails() async throws {
        try await withTemporaryStorage { layout in
            // Occupy the root path with a regular file so directories cannot be created.
            try FileManager.default.createDirectory(at: layout.rootDirectory.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data("synthetic".utf8).write(to: layout.rootDirectory)

            let supervisor = ServiceSupervisor(layoutProvider: { layout })
            await supervisor.start()
            guard case .failed = supervisor.state else {
                Issue.record("Expected failed state, got \(supervisor.state)")
                return
            }
        }
    }

    @Test("One failing profile does not stop the others")
    func profileFailureIsIsolated() async throws {
        try await withTemporaryStorage { layout in
            let registry = try ProfileRegistry.open(layout: layout)
            let personal = try await registry.ensureDefaultPersonalProfile()
            let broken = try await registry.createProfile(name: "Sample Broken", kind: .custom)
            // Occupy the broken profile's directory path with a regular file.
            try FileManager.default.createDirectory(at: layout.profilesDirectory, withIntermediateDirectories: true)
            try Data("synthetic".utf8).write(to: layout.profileDirectory(for: broken.id))

            let supervisor = ServiceSupervisor(layoutProvider: { layout })
            await supervisor.start()

            #expect(supervisor.state == .running)
            #expect(supervisor.hasProfileFailures)
            #expect(supervisor.runtime(for: personal.id) != nil)
            #expect(supervisor.runtime(for: broken.id) == nil)
            let brokenStatus = supervisor.profileStatuses.first { $0.profile.id == broken.id }
            guard case .failed = brokenStatus?.database else {
                Issue.record("Expected the broken profile to fail")
                return
            }
        }
    }
}
