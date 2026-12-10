import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: NotchViewModel!
    private var notchController: NotchWindowController!
    private var statusItem: NSStatusItem?
    private var settingsWindow: NSWindow?

    func applicationDidFinishLaunching(_ notification: Notification) {
        Preferences.registerDefaults()

        viewModel = NotchViewModel()
        viewModel.openSettings = { [weak self] in self?.showSettings() }
        notchController = NotchWindowController(viewModel: viewModel)

        setupStatusItem()

        #if DEBUG
        // Developer check of the whole update path (download, checksum, signature, replace,
        // relaunch) without clicking: `Islet --update-test`.
        if CommandLine.arguments.contains("--update-test") {
            Task {
                await viewModel.updater.check(userInitiated: true)
                await viewModel.updater.install()
            }
        }
        #endif
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { false }

    // MARK: - Menu bar item

    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                     accessibilityDescription: "Islet")

        let menu = NSMenu()
        menu.addItem(makeItem("Ouvrir l'île", #selector(openIsland), key: ""))
        menu.addItem(makeItem("Réglages…", #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quitter Islet", #selector(quit), key: "q"))
        item.menu = menu
        statusItem = item
    }

    private func makeItem(_ title: String, _ action: Selector, key: String) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: action, keyEquivalent: key)
        item.target = self
        return item
    }

    @objc private func openIsland() {
        viewModel.open()
    }

    @objc func showSettings() {
        if settingsWindow == nil {
            let host = NSHostingController(rootView: SettingsView().environmentObject(viewModel.updater))
            let window = NSWindow(contentViewController: host)
            window.title = "Réglages d'Islet"
            window.styleMask = [.titled, .closable, .fullSizeContentView]
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.setContentSize(NSSize(width: 540, height: 640))
            window.center()
            settingsWindow = window
        }
        NSApp.activate()
        settingsWindow?.makeKeyAndOrderFront(nil)
    }

    @objc private func quit() {
        NSApp.terminate(nil)
    }
}
