import AppKit
import SwiftUI

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var viewModel: NotchViewModel!
    private var notchController: NotchWindowController!
    private var statusItem: NSStatusItem?
    private var statusMenu: NSMenu?
    private var settingsWindow: NSWindow?
    private let panel = NSPopover()
    private let audioDevices = AudioDeviceStore()
    private let appVolumes = AppVolumeService()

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

    /// Left click: the audio control panel. Right click: a short classic menu.
    private func setupStatusItem() {
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.button?.image = NSImage(systemSymbolName: "rectangle.topthird.inset.filled",
                                     accessibilityDescription: "Islet")
        item.button?.target = self
        item.button?.action = #selector(statusItemClicked)
        item.button?.sendAction(on: [.leftMouseUp, .rightMouseUp])
        statusItem = item

        let menu = NSMenu()
        menu.addItem(makeItem("Ouvrir l'île", #selector(openIsland), key: ""))
        menu.addItem(makeItem("Réglages…", #selector(showSettings), key: ","))
        menu.addItem(.separator())
        menu.addItem(makeItem("Quitter Islet", #selector(quit), key: "q"))
        statusMenu = menu

        let content = MenuBarPanel(
            vm: viewModel, media: viewModel.media, volume: viewModel.volume,
            devices: audioDevices, apps: appVolumes, themeStore: viewModel.themeStore,
            openSettings: { [weak self] in
                self?.panel.performClose(nil)
                self?.showSettings()
            },
            quit: { NSApp.terminate(nil) },
            onHeightChange: { [weak self] height in self?.resizePanel(to: height) }
        )
        let host = NSHostingController(rootView: content)
        // The popover's size is driven by `resizePanel`, in step with the content's animation.
        host.sizingOptions = []
        panel.contentViewController = host
        panel.contentSize = NSSize(width: 330, height: host.view.fittingSize.height)
        panel.behavior = .transient
        panel.animates = true
    }

    /// Follows the content height with the same curve and duration as the content itself.
    private func resizePanel(to height: CGFloat) {
        let size = NSSize(width: 330, height: ceil(height))
        guard panel.contentSize != size else { return }
        guard panel.isShown else {
            panel.contentSize = size
            return
        }
        NSAnimationContext.runAnimationGroup { context in
            context.duration = PanelMotion.duration
            context.timingFunction = CAMediaTimingFunction(controlPoints: 0.42, 0, 0.58, 1)
            context.allowsImplicitAnimation = true
            panel.contentSize = size
        }
    }

    @objc private func statusItemClicked() {
        guard let button = statusItem?.button else { return }
        if NSApp.currentEvent?.type == .rightMouseUp {
            panel.performClose(nil)
            statusItem?.menu = statusMenu
            button.performClick(nil)
            statusItem?.menu = nil
            return
        }
        if panel.isShown {
            panel.performClose(nil)
        } else {
            appVolumes.refresh()
            // Activate so the panel takes focus and closes when clicking elsewhere.
            NSApp.activate()
            panel.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        }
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
