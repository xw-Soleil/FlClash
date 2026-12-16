import Cocoa
import FlutterMacOS
import UserNotifications

class MainFlutterWindow: FlutterAccessibilityWindow {
    private var hiddenAtLaunch = false

    override func awakeFromNib() {
        let flutterViewController = FlutterViewController()
        let windowFrame = self.frame
        self.contentViewController = flutterViewController
        self.setFrame(windowFrame, display: true)
        
        RegisterGeneratedPlugins(registry: flutterViewController)
        EnvironmentServiceChannel.register(on: flutterViewController.engine.binaryMessenger)
        registerGuardAlerts(on: flutterViewController.engine.binaryMessenger)
        FlutterMethodChannel(
            name: "com.follow.clash/menuBar",
            binaryMessenger: flutterViewController.engine.binaryMessenger
        ).setMethodCallHandler { call, result in
            guard call.method == "iconOnScreen" else {
                result(FlutterMethodNotImplemented)
                return
            }
            let screens = NSScreen.screens.map(\.frame)
            DispatchQueue.global(qos: .utility).async {
                let position = Self.menuBarIconOnScreen(screens: screens)
                DispatchQueue.main.async { result(position) }
            }
        }
        FlutterMethodChannel(
            name: "com.follow.clash/managedPreferences",
            binaryMessenger: flutterViewController.engine.binaryMessenger
        ).setMethodCallHandler { call, result in
            guard call.method == "chromeLanguages" else {
                result(FlutterMethodNotImplemented)
                return
            }
            let app = "com.google.Chrome" as CFString
            let key = "ForcedLanguages" as CFString
            CFPreferencesAppSynchronize(app)
            guard CFPreferencesAppValueIsForced(key, app) else {
                result(nil)
                return
            }
            result(CFPreferencesCopyAppValue(key, app) as? [String] ?? [])
        }
        super.awakeFromNib()
    }

    private var shouldPostGuardAlert: Bool {
        NSApp.isHidden || !NSApp.isActive || isMiniaturized || !isVisible
    }

    private func registerGuardAlerts(on messenger: FlutterBinaryMessenger) {
        let channel = FlutterMethodChannel(name: "com.follow.clash/guardAlerts", binaryMessenger: messenger)
        channel.setMethodCallHandler { [weak self] call, result in
            switch call.method {
            case "requestPermission":
                UNUserNotificationCenter.current().requestAuthorization(options: [.alert]) { allowed, error in
                    DispatchQueue.main.async { result(allowed && error == nil) }
                }
            case "post":
                guard self?.shouldPostGuardAlert == true,
                      let values = call.arguments as? [String: String],
                      let title = values["title"], !title.isEmpty,
                      let body = values["body"], !body.isEmpty else { return result(false) }
                let center = UNUserNotificationCenter.current()
                center.getNotificationSettings { [weak self] settings in
                    DispatchQueue.main.async {
                        guard settings.authorizationStatus == .authorized,
                              self?.shouldPostGuardAlert == true else { return result(false) }
                        let content = UNMutableNotificationContent()
                        content.title = title
                        content.body = body
                        let request = UNNotificationRequest(
                            identifier: "com.follow.clash.guardAlert", content: content, trigger: nil
                        )
                        center.add(request) { error in
                            DispatchQueue.main.async { result(error == nil) }
                        }
                    }
                }
            default:
                result(FlutterMethodNotImplemented)
            }
        }
    }

    nonisolated private static func menuBarIconOnScreen(screens: [CGRect]) -> Bool? {
        guard let windows = CGWindowListCopyWindowInfo(.optionAll, kCGNullWindowID) as? [[String: Any]] else {
            return nil
        }
        guard !screens.isEmpty else { return nil }
        var found = false
        for window in windows {
            guard window[kCGWindowOwnerPID as String] as? Int32 == getpid(),
                  window[kCGWindowLayer as String] as? Int == NSWindow.Level.statusBar.rawValue,
                  let bounds = window[kCGWindowBounds as String] as? [String: Any],
                  let frame = CGRect(dictionaryRepresentation: bounds as CFDictionary),
                  frame.width > 0 else { continue }
            found = true
            // Auto-hiding the menu bar also moves its items vertically.
            if screens.contains(where: { frame.midX >= $0.minX && frame.midX < $0.maxX }) {
                return true
            }
        }
        return found ? false : nil
    }

    override public func order(_ place: NSWindow.OrderingMode, relativeTo otherWin: Int) {
        super.order(place, relativeTo: otherWin)
        // Only the first order hides the window, which Dart shows once it is configured.
        if !hiddenAtLaunch {
            hiddenAtLaunch = true
            setIsVisible(false)
        }
    }
}
