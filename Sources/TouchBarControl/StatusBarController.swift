import AppKit
import Combine
import SwiftUI

/// Owns the menu-bar (system tray) item and its popover.
final class StatusBarController: NSObject, NSPopoverDelegate {
    private let statusItem: NSStatusItem
    private let popover = NSPopover()
    private let model: TouchBarModel
    private var cancellables = Set<AnyCancellable>()

    init(model: TouchBarModel) {
        self.model = model
        statusItem = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        super.init()

        // The SwiftUI content is created lazily in showPopover() so a closed
        // tray app does no SwiftUI work in the background.
        popover.behavior = .transient
        popover.animates = true
        popover.delegate = self

        if let button = statusItem.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.imagePosition = .imageOnly
        }

        updateIcon()

        model.$snapshot
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
        model.$holdEnabled
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
        model.$targetPercent
            .receive(on: RunLoop.main)
            .sink { [weak self] _ in self?.updateIcon() }
            .store(in: &cancellables)
    }

    // MARK: - Popover

    @objc private func togglePopover(_ sender: Any?) {
        if popover.isShown {
            closePopover()
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let button = statusItem.button else { return }
        model.refreshNow()
        if popover.contentViewController == nil {
            let hosting = NSHostingController(rootView: ControlPanelView(model: model))
            hosting.sizingOptions = [.preferredContentSize]
            popover.contentViewController = hosting
        }
        if !popover.isShown {
            popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
        NSApp.activate(ignoringOtherApps: true)
        popover.contentViewController?.view.window?.makeKey()
    }

    func closePopover() {
        if popover.isShown {
            popover.performClose(nil)
        }
    }

    func popoverDidShow(_ notification: Notification) {
        model.setUIVisible(true)
    }

    func popoverDidClose(_ notification: Notification) {
        model.setUIVisible(false)
    }

    // MARK: - Icon

    private func updateIcon() {
        guard let button = statusItem.button else { return }

        let symbolName: String
        if !model.snapshot.available {
            symbolName = "sun.max.trianglebadge.exclamationmark"
        } else if model.holdEnabled {
            symbolName = "sun.max.fill"
        } else {
            symbolName = "sun.max"
        }

        let configuration = NSImage.SymbolConfiguration(pointSize: 15, weight: .medium)
        let accessibilityDescription = L10n.t("Touch Bar Brightness")
        let image = NSImage(systemSymbolName: symbolName, accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(configuration)
            ?? NSImage(systemSymbolName: "sun.max", accessibilityDescription: accessibilityDescription)?
            .withSymbolConfiguration(configuration)
        image?.isTemplate = true
        button.image = image
        button.toolTip = tooltipText()
    }

    private func tooltipText() -> String {
        guard model.snapshot.available else { return L10n.t("Touch Bar not detected") }
        let target = Int(model.targetPercent.rounded())
        if model.holdEnabled {
            return L10n.format("Touch Bar: fixed at %ld%%", target)
        }
        return L10n.format("Touch Bar: automatic (%ld%%)", model.snapshot.percent)
    }
}
