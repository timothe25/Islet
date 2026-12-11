#if DEBUG
import AppKit
import SwiftUI

/// Developer check of the Claude tab and the file-drag invitation in the real app (debug
/// builds only), without touching the mouse: `Islet --claude-selftest <dir>`.
/// Asks Claude one short question with the signed-in account.
@MainActor
enum ClaudeSelfTest {
    static func run(vm: NotchViewModel, output: URL) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.5))
            guard let window = NSApp.windows.first(where: { $0 is NotchPanel }) else { return say("no panel") }

            if CommandLine.arguments.contains("--click-only") {
                await clickProbe(vm: vm, window: window, output: output)
                NSApp.terminate(nil)
                return
            }
            say("tab order:", Preferences.tabOrder().map(\.rawValue), "visible:", vm.visibleTabs.map(\.rawValue))

            // File drag invitation on the closed island.
            vm.fileDragChanged(active: true)
            try? await Task.sleep(for: .milliseconds(600))
            say("compact while dragging:", vm.compact)
            await shot(window, output, "00-file-drag")
            vm.fileDragChanged(active: false)

            vm.debugKeepOpen = true
            vm.open(tab: .claude)
            for _ in 0..<40 where vm.claude.account != .ready && vm.claude.account != .notInstalled
                && vm.claude.account != .signedOut {
                try? await Task.sleep(for: .milliseconds(250))
            }
            say("account:", vm.claude.account, "status:", vm.status, "visible:", vm.expandedVisible, "mounted:", vm.expandedMounted, "tab:", vm.tab)
            await shot(window, output, "01-claude-empty")

            vm.claude.ask("Réponds en deux phrases courtes : à quoi sert l'encoche d'un MacBook ?")
            try? await Task.sleep(for: .milliseconds(300))
            await shot(window, output, "02-waiting")
            var streamed = false
            for _ in 0..<120 {
                if let last = vm.claude.exchanges.last {
                    if last.state == .streaming && !streamed {
                        streamed = true
                        await shot(window, output, "03-streaming")
                    }
                    if !last.isRunning { break }
                }
                try? await Task.sleep(for: .milliseconds(100))
            }
            let last = vm.claude.exchanges.last
            say("state:", String(describing: last?.state), "answer:", last?.answer ?? "-")
            await shot(window, output, "04-done")

            vm.claude.ask("Et en une phrase, quel est l'intérêt d'une app comme Islet ?")
            for _ in 0..<120 {
                if let last = vm.claude.exchanges.last, !last.isRunning { break }
                try? await Task.sleep(for: .milliseconds(100))
            }
            say("follow-up:", vm.claude.exchanges.last?.answer ?? "-")
            await shot(window, output, "05-follow-up")

            vm.claude.clear()
            vm.tab = .shelf
            try? await Task.sleep(for: .milliseconds(600))
            await shot(window, output, "06-shelf")
            say("done")
            NSApp.terminate(nil)
        }
    }

    /// Clicks on empty spots of the open island, with a capture before and after each.
    private static func clickProbe(vm: NotchViewModel, window: NSWindow, output: URL) async {
        vm.debugKeepOpen = true
        vm.open(tab: .home)
        try? await Task.sleep(for: .seconds(1.2))
        await shot(window, output, "key-0-not-key")
        vm.beginComposing()
        try? await Task.sleep(for: .milliseconds(500))
        say("key now:", window.isKeyWindow, "app active:", NSApp.isActive)
        await shot(window, output, "key-1-key")
        vm.endComposing()
        try? await Task.sleep(for: .milliseconds(500))
        say("after end key:", window.isKeyWindow, "app active:", NSApp.isActive)
        await shot(window, output, "key-2-after")
        NSApp.activate()
        try? await Task.sleep(for: .milliseconds(500))
        say("app activated, key:", window.isKeyWindow, "active:", NSApp.isActive)
        await shot(window, output, "key-3-app-active")
        for tab in [NotchViewModel.Tab.home, .shelf, .claude] {
            vm.open(tab: tab)
            try? await Task.sleep(for: .seconds(1.2))
            await shot(window, output, "click-\(tab.rawValue)-0")
            let f = window.frame.size
            let island = vm.islandSize
            for (i, p) in [NSPoint(x: f.width / 2, y: f.height - island.height + 8),
                           NSPoint(x: f.width / 2 - island.width / 2 + 10, y: f.height - island.height / 2)].enumerated() {
                for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
                    if let event = NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                      windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1) {
                        window.sendEvent(event)
                    }
                }
                say("clicked", tab.rawValue, p, "hit:", String(describing: window.contentView?.hitTest(p).map { Swift.type(of: $0) }),
                    "key:", window.isKeyWindow, "status:", vm.status)
                await shot(window, output, "click-\(tab.rawValue)-\(i + 1)")
            }
        }
    }

    private static func shot(_ window: NSWindow, _ output: URL, _ name: String) async {
        try? await Task.sleep(for: .milliseconds(350))
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent("\(name).png").path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
        say("shot", name)
    }

    private static func say(_ items: Any...) {
        FileHandle.standardError.write((items.map { "\($0)" }.joined(separator: " ") + "\n").data(using: .utf8)!)
    }
}
#endif
