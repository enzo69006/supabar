import AppKit
import SupaBarCore
import SwiftUI

@main
struct SupaBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate

    var body: some Scene {
        MenuBarExtra {
            RootView()
                .environment(delegate.model)
                .frame(width: 460)
        } label: {
            Image(systemName: "server.rack")
                .accessibilityLabel("SupaBar")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let model = AppModel()

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.accessory)
        model.startUpdates()
        NSWorkspace.shared.notificationCenter.addObserver(
            self,
            selector: #selector(didWake),
            name: NSWorkspace.didWakeNotification,
            object: nil
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        ProcessTracker.shared.killAll()
    }

    @objc func didWake() {
        Task { await model.recoverTunnelsAfterWake() }
    }
}

@MainActor
enum AuxiliaryWindows {
    private static var logs: [String: NSWindow] = [:]
    private static var deletions: [String: NSWindow] = [:]

    static func showLogs(model: AppModel, name: String) {
        present(
            cache: &logs,
            name: name,
            title: "Logs — \(name)",
            size: NSSize(width: 720, height: 480)
        ) {
            LogsWindow(instanceName: name).environment(model)
        }
    }

    static func showDelete(model: AppModel, name: String) {
        present(
            cache: &deletions,
            name: name,
            title: "Delete \(name)",
            size: NSSize(width: 440, height: 230)
        ) {
            DeleteWindow(instanceName: name).environment(model)
        }
    }

    static func closeDelete(name: String) {
        deletions[name]?.close()
        deletions[name] = nil
    }

    private static func present<V: View>(
        cache: inout [String: NSWindow],
        name: String,
        title: String,
        size: NSSize,
        content: () -> V
    ) {
        if let existing = cache[name] {
            existing.makeKeyAndOrderFront(nil)
            NSApp.activate()
            return
        }
        let controller = NSHostingController(rootView: content())
        let window = NSWindow(contentViewController: controller)
        window.title = title
        window.setContentSize(size)
        window.styleMask = [.titled, .closable, .miniaturizable, .resizable]
        window.isReleasedWhenClosed = false
        window.center()
        cache[name] = window
        window.makeKeyAndOrderFront(nil)
        NSApp.activate()
    }
}

private struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            if model.presentsSetup {
                SetupView()
            } else {
                MenuView()
            }
        }
        .onAppear { model.startUpdates() }
    }
}
