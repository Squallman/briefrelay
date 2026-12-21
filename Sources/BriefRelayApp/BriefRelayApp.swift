import AppKit
import BriefRelaySupervisor
import SwiftUI

@main
struct BriefRelayApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        MenuBarExtra {
            StatusMenu(supervisor: appDelegate.supervisor)
        } label: {
            Image(systemName: appDelegate.supervisor.state.symbolName)
                .accessibilityLabel("BriefRelay")
        }
        .menuBarExtraStyle(.menu)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let supervisor = ServiceSupervisor(layoutProvider: { try AppEnvironment.storageLayout() })

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Menu bar only: no Dock icon and no main window (also set by LSUIElement in Info.plist).
        NSApp.setActivationPolicy(.accessory)
        Task { await supervisor.start() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        supervisor.stop()
    }
}
