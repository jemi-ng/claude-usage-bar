import AppKit
import ServiceManagement
import SwiftUI
import UserNotifications

@main
struct ClaudeUsageBarApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var store: UsageStore

    init() {
        Prefs.registerDefaults()
        _store = StateObject(wrappedValue: UsageStore(live: !PreviewRenderer.isRequested))
    }

    var body: some Scene {
        MenuBarExtra {
            PopoverView().environmentObject(store)
        } label: {
            MenuBarLabel(store: store)
        }
        .menuBarExtraStyle(.window)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        if PreviewRenderer.isRequested {
            PreviewRenderer.render()
            NSApp.terminate(nil)
            return
        }
        UNUserNotificationCenter.current().delegate = self
        Notifier.requestPermission()

        // Turn on "Open at login" the first time the app runs.
        let d = UserDefaults.standard
        if !d.bool(forKey: Prefs.loginSetupDone) {
            try? SMAppService.mainApp.register()
            d.set(true, forKey: Prefs.loginSetupDone)
        }
    }

    // Show banners even though a menu bar app is never "in front".
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        completionHandler([.banner, .sound])
    }
}
