import Foundation
import TouchBarKit

/// Headless commands handled by the same executable as the tray app.
enum CLI {
    static let version = "1.0.0"

    static func run(_ arguments: [String]) -> Int32 {
        AppSettings.registerDefaults()
        let command = arguments[1]
        let rest = Array(arguments.dropFirst(2))

        switch command {
        case "--help", "-h", "help":
            printUsage()
            return 0
        case "--version", "-V", "version":
            print("TouchBarControl \(version)")
            return 0
        case "--status", "status":
            return printStatus()
        case "--set", "set":
            return setCommand(rest)
        case "--restore", "restore", "--auto", "auto":
            return restoreCommand()
        case "--prevent-idle-flicker", "prevent-idle-flicker":
            return preventIdleFlickerCommand(rest)
        case "--login", "login":
            return loginCommand(rest)
        case "--show", "show":
            post(AppSettings.showPopoverNotification)
            return 0
        case "--quit", "quit":
            post(AppSettings.quitNotification)
            return 0
        default:
            fputs("Unknown option: \(command)\n\n", stderr)
            printUsage()
            return 2
        }
    }

    // MARK: - Commands

    private static func printStatus() -> Int32 {
        let controller = TBTouchBarController.shared
        let saved = "\(AppSettings.holdEnabled ? "fixed" : "automatic"), target \(Int(AppSettings.targetPercent.rounded()))%, idle flicker guard \(AppSettings.preventIdleFlicker ? "on" : "off")"

        guard let status = controller.status() else {
            print("Touch Bar:       not detected")
            print("Saved setting:   \(saved)")
            return 1
        }

        let step = status.dimmingStep
        let panel: String
        if !status.active {
            panel = "panel off"
        } else if step >= 4 {
            panel = "idle low-power"
        } else if step == 2 || step == 3 {
            panel = "idle/dimmed"
        } else {
            panel = "active"
        }

        print("Touch Bar:       detected (display \(status.displayID), CBDisplayType 3)")
        print(String(format: "Brightness:      %.0f%% (%.1f nits, %.1f physical nits)",
                     status.brightness * 100, status.nits, status.physicalNits))
        print("Auto-brightness: \(status.autoBrightness ? "on" : "off")")
        print("Panel:           \(panel) (DFRDisplayState \(status.displayState), dimming step \(step))")
        print("Saved setting:   \(saved)")
        return 0
    }

    private static func setCommand(_ rest: [String]) -> Int32 {
        guard let raw = rest.first, let value = Double(raw) else {
            fputs("Usage: TouchBarControl --set <5-100>\n", stderr)
            return 2
        }
        let percent = AppSettings.clampPercent(value.rounded())
        AppSettings.targetPercent = percent
        AppSettings.holdEnabled = true
        let guardOn = AppSettings.preventIdleFlicker

        postSettings(targetPercent: percent, holdEnabled: true, preventIdleFlicker: guardOn)

        let controller = TBTouchBarController.shared
        guard controller.setBrightness(percent / 100.0, lockAutoBrightness: true) else {
            fputs("Error: Touch Bar not detected, or the brightness API is unavailable.\n", stderr)
            return 1
        }
        usleep(150_000)
        if let status = controller.status() {
            print(String(format: "Touch Bar fixed at %.0f%% (%.0f nits); auto-brightness: %@",
                         percent, status.nits, status.autoBrightness ? "on" : "off"))
        } else {
            print(String(format: "Touch Bar fixed at %.0f%%.", percent))
        }
        return 0
    }

    private static func restoreCommand() -> Int32 {
        AppSettings.holdEnabled = false
        postSettings(targetPercent: AppSettings.targetPercent,
                     holdEnabled: false,
                     preventIdleFlicker: AppSettings.preventIdleFlicker)

        guard TBTouchBarController.shared.restoreAutoBrightness() else {
            fputs("Error: could not restore Touch Bar auto-brightness (Touch Bar not detected).\n", stderr)
            return 1
        }
        print("Restored automatic Touch Bar brightness.")
        return 0
    }

    private static func preventIdleFlickerCommand(_ rest: [String]) -> Int32 {
        guard let raw = rest.first, let enabled = parseBool(raw) else {
            fputs("Usage: TouchBarControl --prevent-idle-flicker <on|off>\n", stderr)
            return 2
        }
        AppSettings.preventIdleFlicker = enabled
        postSettings(targetPercent: AppSettings.targetPercent,
                     holdEnabled: AppSettings.holdEnabled,
                     preventIdleFlicker: enabled)

        // The running tray app owns the lifted-step state, so it applies this
        // change (and never the short-lived CLI process).
        print("Prevent idle flicker: \(enabled ? "on" : "off").")
        return 0
    }

    private static func loginCommand(_ rest: [String]) -> Int32 {
        guard let raw = rest.first, let enabled = parseBool(raw) else {
            fputs("Usage: TouchBarControl --login <on|off>\n", stderr)
            return 2
        }
        do {
            try LaunchAtLogin.setEnabled(enabled)
            if LaunchAtLogin.needsApproval {
                print("Launch at Login registered; approve TouchBar Control in System Settings → General → Login Items.")
            } else {
                print("Launch at Login: \(LaunchAtLogin.isEnabled ? "on" : "off").")
            }
            return 0
        } catch {
            fputs("Error: \(LaunchAtLogin.describe(error))\n", stderr)
            return 1
        }
    }

    // MARK: - Helpers

    private static func parseBool(_ raw: String) -> Bool? {
        switch raw.lowercased() {
        case "on", "true", "1", "yes", "enable", "enabled": return true
        case "off", "false", "0", "no", "disable", "disabled": return false
        default: return nil
        }
    }

    private static func post(_ name: Notification.Name) {
        DistributedNotificationCenter.default().postNotificationName(name,
                                                                     object: nil,
                                                                     userInfo: nil,
                                                                     deliverImmediately: true)
    }

    private static func postSettings(targetPercent: Double, holdEnabled: Bool, preventIdleFlicker: Bool) {
        DistributedNotificationCenter.default().postNotificationName(
            AppSettings.settingsDidChangeNotification,
            object: nil,
            userInfo: [
                AppSettings.userInfoTargetKey: targetPercent,
                AppSettings.userInfoHoldKey: holdEnabled,
                AppSettings.userInfoPreventIdleFlickerKey: preventIdleFlicker,
            ],
            deliverImmediately: true
        )
    }

    private static func printUsage() {
        print("""
        TouchBarControl \(version) — Touch Bar brightness tray app for MacBook Pro

        Usage:
          TouchBarControl                      Run the menu-bar app (no Dock icon)
          TouchBarControl --status             Show live Touch Bar brightness and state
          TouchBarControl --set <5-100>        Fix Touch Bar brightness at a percentage
          TouchBarControl --restore            Give control back to macOS auto-brightness
          TouchBarControl --prevent-idle-flicker <on|off>
                                               Guard the low-power idle step that flickers
          TouchBarControl --login <on|off>     Enable / disable Launch at Login
          TouchBarControl --show               Open the tray popover
          TouchBarControl --quit               Quit the running tray app (restores auto)
          TouchBarControl --help               Show this help
        """)
    }
}
