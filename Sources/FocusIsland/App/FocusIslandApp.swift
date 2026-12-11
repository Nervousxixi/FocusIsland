import SwiftUI
import AppKit
import TokenisleCore

@main
struct TokenisleApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate

    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Created on first use, after `RenameMigration` has copied any FocusIsland data and settings
    /// (the coordinator loads them when it is created).
    private lazy var coordinator = AppCoordinator()

    func applicationDidFinishLaunching(_ notification: Notification) {
        RenameMigration.runAtLaunch()
        NSApp.setActivationPolicy(.accessory)
        coordinator.start()
    }

    func applicationWillTerminate(_ notification: Notification) {
        coordinator.shutdown()
    }
}
