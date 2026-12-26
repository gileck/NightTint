import AppKit
import SwiftUI

@main
struct NightTintApp: App {
    @NSApplicationDelegateAdaptor private var delegate: AppDelegate

    var body: some Scene {
        MenuBarExtra {
            MenuView(store: delegate.store, openWindow: { delegate.openWindow() })
        } label: {
            Image(systemName: delegate.store.isOn ? "moon.fill" : "moon")
                .accessibilityLabel(delegate.store.isOn ? "NightTint, on" : "NightTint, off")
        }
        .menuBarExtraStyle(.window)
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    let store: NightStore
    private var timer: Timer?
    private var window: NSWindow?

    override init() {
        // NIGHTTINT_SUITE keeps test runs away from the real settings.
        let suite = ProcessInfo.processInfo.environment["NIGHTTINT_SUITE"]
        store = NightStore(driver: GammaDisplayDriver(),
                           defaults: suite.flatMap { UserDefaults(suiteName: $0) } ?? .standard)
        super.init()
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        store.start()

        let timer = Timer(timeInterval: 5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.store.tick() }
        }
        timer.tolerance = 1
        RunLoop.main.add(timer, forMode: .common)
        self.timer = timer

        // macOS can reset display colors at these moments.
        let workspace = NSWorkspace.shared.notificationCenter
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.didWakeNotification, object: nil)
        workspace.addObserver(self, selector: #selector(refresh), name: NSWorkspace.screensDidWakeNotification, object: nil)
        let center = NotificationCenter.default
        center.addObserver(self, selector: #selector(refresh),
                           name: NSApplication.didChangeScreenParametersNotification, object: nil)
        center.addObserver(self, selector: #selector(refresh), name: .NSSystemClockDidChange, object: nil)

        if store.isFirstLaunch { openWindow() }
    }

    func applicationWillTerminate(_ notification: Notification) {
        store.shutDown()
    }

    /// Opening the app again from Finder or Spotlight shows the window.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        openWindow()
        return false
    }

    func openWindow() {
        if window == nil {
            let new = NSWindow(contentViewController: NSHostingController(rootView: MainView(store: store)))
            new.title = "NightTint"
            new.styleMask = [.titled, .closable, .miniaturizable]
            new.isReleasedWhenClosed = false
            new.center()
            window = new
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    /// The clock notification can arrive on another thread, so hop to the main one.
    @objc nonisolated private func refresh() {
        Task { @MainActor in self.store.tick() }
    }
}
