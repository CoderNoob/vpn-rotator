import SwiftUI
import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        // Never leave a tunnel, kill switch or DNS override behind on quit.
        HelperBridge.disconnectOnTerminationIfNeeded()
        return .terminateNow
    }
}

@main
struct VPNRotatorApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var manager = VPNManager.shared
    @StateObject private var updates = UpdateManager.shared

    var body: some Scene {
        WindowGroup("VPN Rotator") {
            ContentView()
                .environmentObject(manager)
                .environmentObject(updates)
        }
        .windowStyle(.hiddenTitleBar)
        .commands {
            CommandGroup(replacing: .newItem) {}
            CommandGroup(after: .appInfo) {
                Button("Check for Updates…") {
                    Task { await updates.checkForUpdates(userInitiated: true) }
                }
            }
        }
    }
}
