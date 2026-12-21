import AppKit
import BriefRelaySupervisor
import SwiftUI

/// Contents of the menu bar menu.
struct StatusMenu: View {
    let supervisor: ServiceSupervisor

    var body: some View {
        Text("BriefRelay: \(supervisor.state.title)")

        if case .failed(let message) = supervisor.state {
            Text(message)
        }

        if !supervisor.profileStatuses.isEmpty {
            Divider()
            Section("Profiles") {
                ForEach(supervisor.profileStatuses) { status in
                    Text("\(status.profile.name): \(status.database.title)")
                }
            }
        }

        Divider()

        switch supervisor.state {
        case .running:
            Button("Pause") { supervisor.pause() }
            Button("Stop") { supervisor.stop() }
        case .paused:
            Button("Resume") { supervisor.resume() }
            Button("Stop") { supervisor.stop() }
        case .stopped, .failed:
            Button("Start") { Task { await supervisor.start() } }
        case .starting:
            EmptyView()
        }

        Divider()

        Button("Quit BriefRelay") { NSApplication.shared.terminate(nil) }
            .keyboardShortcut("q")
    }
}

extension ServiceState {
    var title: String {
        switch self {
        case .stopped: "Stopped"
        case .starting: "Starting…"
        case .running: "Running"
        case .paused: "Paused"
        case .failed: "Error"
        }
    }

    var symbolName: String {
        switch self {
        case .stopped: "antenna.radiowaves.left.and.right.slash"
        case .starting, .running: "antenna.radiowaves.left.and.right"
        case .paused: "pause.circle"
        case .failed: "exclamationmark.triangle"
        }
    }
}

extension DatabaseHealth {
    var title: String {
        switch self {
        case .ready: "Ready"
        case .failed(let message): message
        }
    }
}
