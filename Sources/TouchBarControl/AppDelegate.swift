import AppKit

final class AppDelegate: NSObject, NSApplicationDelegate {
    private let model = TouchBarModel()
    private var statusBar: StatusBarController!
    private var distributedObservers: [NSObjectProtocol] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        statusBar = StatusBarController(model: model)
        model.start()

        let center = DistributedNotificationCenter.default()
        distributedObservers.append(
            center.addObserver(forName: AppSettings.showPopoverNotification,
                               object: nil,
                               queue: .main) { [weak self] _ in
                self?.statusBar.showPopover()
            }
        )
        distributedObservers.append(
            center.addObserver(forName: AppSettings.quitNotification,
                               object: nil,
                               queue: .main) { _ in
                NSApp.terminate(nil)
            }
        )
    }

    func applicationWillTerminate(_ notification: Notification) {
        let center = DistributedNotificationCenter.default()
        distributedObservers.forEach { center.removeObserver($0) }
        distributedObservers.removeAll()
        statusBar?.closePopover()
        model.shutdown()
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        statusBar?.showPopover()
        return true
    }
}
