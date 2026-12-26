import Foundation
import ServiceManagement

/// Wraps `SMAppService.mainApp` so the tray app can register itself as a login item.
enum LaunchAtLogin {
    static var isEnabled: Bool {
        let status = SMAppService.mainApp.status
        return status == .enabled || status == .requiresApproval
    }

    static var needsApproval: Bool {
        SMAppService.mainApp.status == .requiresApproval
    }

    static func setEnabled(_ enabled: Bool) throws {
        if enabled {
            guard SMAppService.mainApp.status != .enabled else { return }
            try SMAppService.mainApp.register()
        } else {
            guard SMAppService.mainApp.status != .notRegistered else { return }
            try SMAppService.mainApp.unregister()
        }
    }

    static func describe(_ error: Error) -> String {
        let nsError = error as NSError
        if nsError.domain == NSPOSIXErrorDomain && nsError.code == Int(EPERM) {
            return L10n.t("Not permitted. Move TouchBar Control to /Applications and try again.")
        }
        if nsError.domain == NSCocoaErrorDomain && nsError.code == 4 {
            return L10n.t("Could not register. Move TouchBar Control to /Applications and try again.")
        }
        return nsError.localizedDescription
    }
}
