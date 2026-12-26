import AppKit
import Combine
import CoreGraphics
import Darwin
import Foundation
import TouchBarKit

/// Plain snapshot of the Touch Bar's live state, mirrored for SwiftUI.
struct TouchBarSnapshot: Equatable {
    var available: Bool = false
    var displayID: Int = -1
    var autoBrightness: Bool = true
    var brightness: Double = 0
    var nits: Double = 0
    var physicalNits: Double = 0
    var displayState: Int = 0
    var dimmingStep: Int = 0

    /// DFRDisplayState 2 means the panel is powered on.
    var active: Bool { displayState == 2 }
    var percent: Int { Int((brightness * 100).rounded()) }

    /// Human-readable idle state derived from DFRDimmingStep.
    /// 1 = active, 2–3 = dimmed, 4 = low-power "off" (the flicker step).
    var stateLabel: String {
        guard available else { return L10n.t("Touch Bar not found") }
        if !active { return L10n.t("Panel off") }
        if dimmingStep >= 4 { return L10n.t("Idle · panel off") }
        if dimmingStep == 2 || dimmingStep == 3 { return L10n.t("Idle · dimmed") }
        return L10n.t("Active")
    }
}

/// Owns the Touch Bar controller, persisted settings, background enforcement
/// (sleep/wake, brightness drift, idle-flicker guard) and login-item state.
final class TouchBarModel: ObservableObject {
    @Published private(set) var targetPercent: Double
    @Published private(set) var holdEnabled: Bool
    @Published private(set) var preventIdleFlicker: Bool
    @Published private(set) var snapshot = TouchBarSnapshot()
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNeedsApproval = false
    @Published private(set) var launchAtLoginError: String?

    private let controller = TBTouchBarController.shared

    private var pollTimer: Timer?
    private var wakeTimer: Timer?
    private var wakeBurstRemaining = 0
    private var pollCount = 0
    private var screenAsleep = false
    private var uiVisible = false
    private var dfrNotifyToken: Int32 = -1
    private var cleanups: [() -> Void] = []
    private var started = false
    private var hasShutDown = false

    /// 4 Hz: fast enough to catch the idle low-power step before it glows.
    private static let pollInterval: TimeInterval = 0.25
    private static let wakeBurstTicks = 25
    private static let wakeBurstInterval: TimeInterval = 0.12

    init() {
        AppSettings.registerDefaults()
        targetPercent = AppSettings.targetPercent
        holdEnabled = AppSettings.holdEnabled
        preventIdleFlicker = AppSettings.preventIdleFlicker
    }

    deinit {
        invalidateTimers()
        if dfrNotifyToken != -1 {
            TBNotifyCancel(dfrNotifyToken)
            dfrNotifyToken = -1
        }
        cleanups.forEach { $0() }
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        hasShutDown = false

        refreshLaunchAtLogin()
        observeWorkspace()
        observeDistributedSettings()
        observeDFRDisplayState()
        triggerWakeBurst()
        startPollTimer()
    }

    /// Cancels background work and hands the Touch Bar back to macOS auto-brightness.
    func shutdown() {
        guard !hasShutDown else { return }
        hasShutDown = true
        invalidateTimers()
        if dfrNotifyToken != -1 {
            TBNotifyCancel(dfrNotifyToken)
            dfrNotifyToken = -1
        }
        cleanups.forEach { $0() }
        cleanups.removeAll()
        if holdEnabled {
            _ = controller.restoreAutoBrightness()
        }
    }

    // MARK: - User actions

    /// Applies a new brightness target immediately. Any manual adjustment turns
    /// on "keep fixed" because holding the value is what stops the flicker.
    func setTargetPercent(_ value: Double) {
        let clamped = AppSettings.clampPercent(value.rounded())
        targetPercent = clamped
        AppSettings.targetPercent = clamped

        if !holdEnabled {
            holdEnabled = true
            AppSettings.holdEnabled = true
        }
        applyNow(force: true)
        refreshStatus()
    }

    func setHold(_ enabled: Bool) {
        guard enabled != holdEnabled else { return }
        holdEnabled = enabled
        AppSettings.holdEnabled = enabled

        if enabled {
            applyNow(force: true)
        } else {
            _ = controller.restoreAutoBrightness()
        }
        refreshStatus()
    }

    func setPreventIdleFlicker(_ enabled: Bool) {
        guard enabled != preventIdleFlicker else { return }
        preventIdleFlicker = enabled
        AppSettings.preventIdleFlicker = enabled
        if enabled {
            controller.guardIdleFlicker()
        }
    }

    func restoreAutomatic() {
        if holdEnabled {
            setHold(false)
        } else {
            _ = controller.restoreAutoBrightness()
            refreshStatus()
        }
    }

    func refreshNow() {
        refreshStatus()
    }

    /// The popover tells the model when it is on screen so the live snapshot is
    /// refreshed at 2 Hz only while someone can actually see it.
    func setUIVisible(_ visible: Bool) {
        guard visible != uiVisible else { return }
        uiVisible = visible
        if visible {
            refreshNow()
        }
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        launchAtLoginError = nil
        do {
            try LaunchAtLogin.setEnabled(enabled)
        } catch {
            launchAtLoginError = LaunchAtLogin.describe(error)
        }
        refreshLaunchAtLogin()
    }

    // MARK: - Background work

    /// One combined pass: keeps the brightness target applied (when fixed) and
    /// keeps the Touch Bar out of its low-power idle flicker step (when enabled).
    private func applyNow(force: Bool) {
        guard !screenAsleep else { return }
        if holdEnabled {
            _ = controller.enforceBrightness(targetPercent / 100.0, force: force)
        }
        if preventIdleFlicker {
            controller.guardIdleFlicker()
        }
    }

    private func refreshStatus() {
        let fresh: TouchBarSnapshot
        if let status = controller.status() {
            fresh = TouchBarSnapshot(
                available: status.available,
                displayID: status.displayID,
                autoBrightness: status.autoBrightness,
                brightness: status.brightness,
                nits: status.nits,
                physicalNits: status.physicalNits,
                displayState: status.displayState,
                dimmingStep: status.dimmingStep
            )
        } else {
            fresh = TouchBarSnapshot()
        }
        // Only publish real changes so hidden/visible views don't re-render needlessly.
        if fresh != snapshot {
            snapshot = fresh
        }
    }

    private func refreshLaunchAtLogin() {
        launchAtLogin = LaunchAtLogin.isEnabled
        launchAtLoginNeedsApproval = LaunchAtLogin.needsApproval
    }

    // MARK: - Timers

    private func startPollTimer() {
        pollTimer?.invalidate()
        let timer = Timer(timeInterval: Self.pollInterval, repeats: true) { [weak self] _ in
            self?.pollTick()
        }
        timer.tolerance = 0.05
        RunLoop.main.add(timer, forMode: .common)
        pollTimer = timer
    }

    private func pollTick() {
        // Pause all work while the display is asleep or the lid is closed.
        if CGDisplayIsAsleep(CGMainDisplayID()) != 0 || TBLidIsClosed() {
            return
        }
        screenAsleep = false
        pollCount &+= 1

        // Brightness lock: 2 Hz is enough (plus immediate passes on wake and
        // Touch Bar state notifications).
        if holdEnabled && pollCount % 2 == 0 {
            _ = controller.enforceBrightness(targetPercent / 100.0, force: false)
        }

        // Idle-flicker guard: 4 Hz to catch the low-power step quickly.
        if preventIdleFlicker {
            controller.guardIdleFlicker()
        }

        // Full snapshot only while the popover is visible (2 Hz), plus a slow
        // refresh for the tray icon/tooltip when a manual change happens outside.
        if (uiVisible && pollCount % 2 == 0) || pollCount % 16 == 0 {
            refreshStatus()
        }
    }

    /// Re-applies the target at high frequency for ~3 s after wake / launch so
    /// macOS cannot ramp through low brightness while the ambient sensor settles.
    private func triggerWakeBurst() {
        screenAsleep = false
        applyNow(force: true)
        refreshStatus()

        wakeTimer?.invalidate()
        wakeBurstRemaining = Self.wakeBurstTicks

        let timer = Timer(timeInterval: Self.wakeBurstInterval, repeats: true) { [weak self] _ in
            self?.wakeBurstTick()
        }
        RunLoop.main.add(timer, forMode: .common)
        wakeTimer = timer
    }

    private func wakeBurstTick() {
        guard !screenAsleep, wakeBurstRemaining > 0 else {
            wakeTimer?.invalidate()
            wakeTimer = nil
            return
        }
        wakeBurstRemaining -= 1
        applyNow(force: true)
        if wakeBurstRemaining == 0 {
            wakeTimer?.invalidate()
            wakeTimer = nil
            refreshStatus()
        }
    }

    private func invalidateTimers() {
        pollTimer?.invalidate()
        pollTimer = nil
        wakeTimer?.invalidate()
        wakeTimer = nil
        wakeBurstRemaining = 0
    }

    // MARK: - System notifications

    private func observeWorkspace() {
        let center = NSWorkspace.shared.notificationCenter

        let sleepEvents: [Notification.Name] = [
            NSWorkspace.willSleepNotification,
            NSWorkspace.screensDidSleepNotification,
        ]
        for name in sleepEvents {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.handleSleep()
            }
            cleanups.append { center.removeObserver(token) }
        }

        let wakeEvents: [Notification.Name] = [
            NSWorkspace.didWakeNotification,
            NSWorkspace.screensDidWakeNotification,
            NSWorkspace.sessionDidBecomeActiveNotification,
        ]
        for name in wakeEvents {
            let token = center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                self?.handleWake()
            }
            cleanups.append { center.removeObserver(token) }
        }
    }

    private func handleSleep() {
        screenAsleep = true
        wakeTimer?.invalidate()
        wakeTimer = nil
        wakeBurstRemaining = 0
    }

    private func handleWake() {
        screenAsleep = false
        controller.resetClients()
        triggerWakeBurst()
        startPollTimer()
    }

    private func observeDFRDisplayState() {
        let token = TBNotifyRegisterDFRDisplayState { [weak self] in
            guard let self, !self.screenAsleep else { return }
            self.applyNow(force: true)
            self.refreshStatus()
        }
        if token != -1 {
            dfrNotifyToken = token
        }
    }

    private func observeDistributedSettings() {
        let center = DistributedNotificationCenter.default()
        let settingsToken = center.addObserver(forName: AppSettings.settingsDidChangeNotification,
                                               object: nil,
                                               queue: .main) { [weak self] note in
            self?.applyExternalSettings(note.userInfo)
        }
        cleanups.append { center.removeObserver(settingsToken) }
    }

    /// Applies a `--set` / `--restore` / `--prevent-idle-flicker` change made from the CLI.
    private func applyExternalSettings(_ userInfo: [AnyHashable: Any]?) {
        let rawTarget = (userInfo?[AppSettings.userInfoTargetKey] as? NSNumber)?.doubleValue
        let rawHold = (userInfo?[AppSettings.userInfoHoldKey] as? NSNumber)?.boolValue
        let rawGuard = (userInfo?[AppSettings.userInfoPreventIdleFlickerKey] as? NSNumber)?.boolValue

        targetPercent = AppSettings.clampPercent((rawTarget ?? AppSettings.targetPercent).rounded())
        holdEnabled = rawHold ?? AppSettings.holdEnabled
        preventIdleFlicker = rawGuard ?? AppSettings.preventIdleFlicker

        AppSettings.targetPercent = targetPercent
        AppSettings.holdEnabled = holdEnabled
        AppSettings.preventIdleFlicker = preventIdleFlicker

        if holdEnabled {
            applyNow(force: true)
        } else {
            _ = controller.restoreAutoBrightness()
            if preventIdleFlicker {
                controller.guardIdleFlicker()
            }
        }
        refreshStatus()
    }
}
