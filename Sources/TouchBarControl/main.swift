import AppKit
import Foundation

let arguments = CommandLine.arguments

// CLI modes never start the GUI.
if arguments.count > 1 {
    exit(CLI.run(arguments))
}

// If another copy is already in the menu bar (e.g. Launch at Login started it),
// just ask that instance to show its popover and exit quietly.
let ownPID = getpid()
let peers = NSRunningApplication
    .runningApplications(withBundleIdentifier: AppSettings.bundleIdentifier)
    .filter { $0.processIdentifier != ownPID }

if !peers.isEmpty {
    DistributedNotificationCenter.default().postNotificationName(
        AppSettings.showPopoverNotification,
        object: nil,
        userInfo: nil,
        deliverImmediately: true
    )
    exit(0)
}

let application = NSApplication.shared
let appDelegate = AppDelegate()
application.delegate = appDelegate
application.setActivationPolicy(.accessory)
application.run()
