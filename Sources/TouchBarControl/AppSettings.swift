import Foundation

/// Shared, persisted settings. Both the tray app and the CLI read/write the same
/// defaults suite so `TouchBarControl --set 70` updates the running app too.
enum AppSettings {
    static let bundleIdentifier = "com.enix.touchbarcontrol"

    /// Inside the app bundle `.standard` already maps to the bundle ID domain.
    /// Only unbundled dev builds (e.g. `.build/debug/TouchBarControl`) need an
    /// explicit suite so they still share settings with the bundled app.
    static let defaults: UserDefaults = {
        if Bundle.main.bundleIdentifier == bundleIdentifier {
            return .standard
        }
        return UserDefaults(suiteName: bundleIdentifier) ?? .standard
    }()

    static let minPercent = 5.0
    static let maxPercent = 100.0
    static let defaultPercent = 80.0
    static let lowBrightnessWarningPercent = 35.0

    private enum Key {
        static let targetPercent = "targetPercent"
        static let holdEnabled = "holdEnabled"
        static let preventIdleFlicker = "preventIdleFlicker"
    }

    static let settingsDidChangeNotification = Notification.Name("\(bundleIdentifier).settingsDidChange")
    static let showPopoverNotification = Notification.Name("\(bundleIdentifier).showPopover")
    static let quitNotification = Notification.Name("\(bundleIdentifier).quit")

    static let userInfoTargetKey = "targetPercent"
    static let userInfoHoldKey = "holdEnabled"
    static let userInfoPreventIdleFlickerKey = "preventIdleFlicker"

    static func registerDefaults() {
        defaults.register(defaults: [
            Key.targetPercent: defaultPercent,
            Key.holdEnabled: true,
            Key.preventIdleFlicker: true,
        ])
    }

    static func clampPercent(_ value: Double) -> Double {
        guard value.isFinite else { return defaultPercent }
        return min(maxPercent, max(minPercent, value))
    }

    static var targetPercent: Double {
        get {
            registerDefaults()
            return clampPercent(defaults.double(forKey: Key.targetPercent))
        }
        set {
            registerDefaults()
            defaults.set(clampPercent(newValue), forKey: Key.targetPercent)
        }
    }

    static var holdEnabled: Bool {
        get {
            registerDefaults()
            return defaults.bool(forKey: Key.holdEnabled)
        }
        set {
            registerDefaults()
            defaults.set(newValue, forKey: Key.holdEnabled)
        }
    }

    static var preventIdleFlicker: Bool {
        get {
            registerDefaults()
            return defaults.bool(forKey: Key.preventIdleFlicker)
        }
        set {
            registerDefaults()
            defaults.set(newValue, forKey: Key.preventIdleFlicker)
        }
    }
}
