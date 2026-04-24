import AppKit
import UserNotifications

final class AppDelegate: NSObject, NSApplicationDelegate {

    private var menuBarController: MenuBarController?

    func applicationDidFinishLaunching(_ notification: Notification) {
        requestNotificationPermission()
        menuBarController = MenuBarController()
    }

    // Drag a PDF onto the Dock icon (when Dock icon is visible)
    func application(_ application: NSApplication, open urls: [URL]) {
        urls
            .filter { $0.pathExtension.lowercased() == "pdf" }
            .forEach { menuBarController?.process($0) }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows: Bool) -> Bool {
        false
    }

    func applicationSupportsSecureRestorableState(_ app: NSApplication) -> Bool {
        true
    }

    private func requestNotificationPermission() {
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
    }
}
