#if DEBUG
import AppKit
import SwiftUI

/// Developer check of Claude in the real app (debug builds only), without touching the
/// mouse: `Islet --claude-selftest <dir> [--cards-only]`. Shows Claude cards on the closed
/// island, then asks Claude (Haiku, signed-in account) to read a file, create one (the
/// permission is granted by the test) and search the web, in a throwaway folder.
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
            if CommandLine.arguments.contains("--desktop-only") {
                await desktop(vm: vm, window: window, output: output)
                NSApp.terminate(nil)
                return
            }
            if CommandLine.arguments.contains("--cards-only") {
                await cards(vm: vm, window: window, output: output)
                NSApp.terminate(nil)
                return
            }
            await cards(vm: vm, window: window, output: output)
            await agent(vm: vm, window: window, output: output)
            say("done")
            NSApp.terminate(nil)
        }
    }

    /// Claude cards on the closed island (Claude Desktop style), queued one after another.
    /// Longest stalls of the main thread (what drops animation frames) over a period.
    private static func measureStalls(_ seconds: Double) async -> String {
        let start = CACurrentMediaTime()
        var last = start
        var gaps: [Double] = []
        var marks: [String] = []
        let timer = Timer(timeInterval: 1.0 / 240, repeats: true) { _ in
            let now = CACurrentMediaTime()
            gaps.append((now - last) * 1000)
            if now - last > 0.017 { marks.append(String(format: "%.0f ms long at t=%.0f", (now - last) * 1000, (last - start) * 1000)) }
            last = now
        }
        RunLoop.main.add(timer, forMode: .common)
        try? await Task.sleep(for: .seconds(seconds))
        timer.invalidate()
        let worst = gaps.sorted(by: >).prefix(3).map { String(format: "%.1f", $0) }
        return "worst gaps ms: \(worst), over 17 ms: \(gaps.filter { $0 > 17 }.count) \(marks)"
    }

    private static func cards(vm: NotchViewModel, window: NSWindow, output: URL) async {
        try? await Task.sleep(for: .seconds(3.5))
        async let stalls = measureStalls(0.8)
        vm.debugShowClaudeCard(ClaudeCard(id: "m", source: .desktop(nil), kind: .finished, title: "Mesure",
                                          detail: "Arrivée de la carte", project: "test"))
        say("arrival:", await stalls)
        try? await Task.sleep(for: .seconds(6.5))
        vm.debugShowClaudeCard(ClaudeCard(id: "a", source: .desktop(nil), kind: .finished, title: "Refonte de la page d'accueil",
                                          detail: "J'ai remplacé le carrousel par une grille et ajouté les tests.", project: "site-vitrine"))
        for (index, delay) in [80, 220, 450, 900].enumerated() {
            try? await Task.sleep(for: .milliseconds(delay - (index > 0 ? [80, 220, 450, 900][index - 1] : 0)))
            await shot(window, output, "card-a-\(index)", settle: false)
        }
        vm.debugShowClaudeCard(ClaudeCard(id: "b", source: .desktop(nil), kind: .needsInput, title: "Migration de la base",
                                          detail: "Claude attend votre réponse.", project: "api"))
        try? await Task.sleep(for: .milliseconds(300))
        await shot(window, output, "card-a-queued")
        say("compact:", vm.compact)
        try? await Task.sleep(for: .seconds(5.6))
        await shot(window, output, "card-b")
        say("compact after swap:", vm.compact)
        try? await Task.sleep(for: .seconds(5))
        say("compact at rest:", vm.compact)
    }

    /// Claude Desktop's session records, in a throwaway folder (`ISLET_CLAUDE_SUPPORT` and
    /// `ISLET_CLAUDE_PROJECTS` must point to it): a turn ends, the island announces it, and
    /// a banner with the same title is recognised as the same task.
    private static func desktop(vm: NotchViewModel, window: NSWindow, output: URL) async {
        let env = ProcessInfo.processInfo.environment
        guard let support = env["ISLET_CLAUDE_SUPPORT"], let projects = env["ISLET_CLAUDE_PROJECTS"] else {
            return say("set ISLET_CLAUDE_SUPPORT and ISLET_CLAUDE_PROJECTS")
        }
        let sessionFile = URL(fileURLWithPath: support).appendingPathComponent("claude-code-sessions/acct/org/local_test-1234.json")
        func write(turns: Int) {
            let json: [String: Any] = ["sessionId": "local_test-1234", "cliSessionId": "cli-5678", "cwd": "/Users/me/Projets/site-vitrine",
                                       "title": "Refonte de la page d'accueil", "completedTurns": turns, "isArchived": false,
                                       "lastActivityAt": Date().timeIntervalSince1970 * 1000]
            try? JSONSerialization.data(withJSONObject: json).write(to: sessionFile)
        }
        let transcript = URL(fileURLWithPath: projects).appendingPathComponent("-Users-me-Projets-site-vitrine/cli-5678.jsonl")
        try? FileManager.default.createDirectory(at: transcript.deletingLastPathComponent(), withIntermediateDirectories: true)
        let line = #"{"type":"assistant","message":{"content":[{"type":"text","text":"C'est fait : la **grille** remplace le carrousel, et les [tests](https://example.com) passent."}]}}"#
        try? (line + "\n").write(to: transcript, atomically: true, encoding: .utf8)

        // Notification Center isn't involved: only the records watcher runs.
        UserDefaults.standard.set(true, forKey: Preferences.Key.claudeDesktopAlerts)
        try? await Task.sleep(for: .seconds(1))
        write(turns: 4)
        try? await Task.sleep(for: .seconds(1.5))
        say("before turn:", vm.compact)
        write(turns: 5)
        try? await Task.sleep(for: .milliseconds(1400))
        say("after turn:", vm.compact)
        await shot(window, output, "desktop-record", settle: false)
        let banner = await vm.claudeDesktop.handleBanner(title: "Refonte de la page d'accueil · Perso", subtitle: "", body: "Claude finished a task")
        say("same task as banner:", banner.event == nil ? "deduplicated" : "shown again", "route:", banner.route?.absoluteString ?? "-")
        let other = await vm.claudeDesktop.handleBanner(title: "Autre session", subtitle: "", body: "Claude is waiting for your input")
        say("unknown banner:", String(describing: other.event?.kind), other.route?.absoluteString ?? "no route")
        // Not clicked: that would open the (made-up) conversation in Claude Desktop.
    }

    /// Real questions with tools: reading a file, creating one (after a permission), the web.
    private static func agent(vm: NotchViewModel, window: NSWindow, output: URL) async {
        let defaults = UserDefaults.standard
        let savedModel = defaults.string(forKey: Preferences.Key.claudeModel)
        let savedFolder = defaults.string(forKey: Preferences.Key.claudeFolder)
        defer {
            defaults.set(savedModel, forKey: Preferences.Key.claudeModel)
            defaults.set(savedFolder, forKey: Preferences.Key.claudeFolder)
        }
        defaults.set(ClaudeService.Model.haiku.rawValue, forKey: Preferences.Key.claudeModel)
        let folder = output.appendingPathComponent("workdir", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? "Islet est une app gratuite qui transforme l'encoche du Mac en île dynamique : musique, minuteur, notes, notifications.\n"
            .write(to: folder.appendingPathComponent("notes.txt"), atomically: true, encoding: .utf8)

        vm.debugKeepOpen = true
        vm.open(tab: .claude)
        for _ in 0..<40 where vm.claude.account != .ready && vm.claude.account != .notInstalled
            && vm.claude.account != .signedOut {
            try? await Task.sleep(for: .milliseconds(250))
        }
        say("account:", vm.claude.account)
        vm.claude.setFolder(folder)
        await shot(window, output, "agent-0-empty")

        // 1. Read a file.
        vm.claude.ask("Lis notes.txt et résume-le en une phrase.")
        await follow(vm, window, output, "agent-1")

        // 1b. A follow-up with a conversation already there: a burst of frames right after
        // sending and around the end, to see the scroll stay put.
        if CommandLine.arguments.contains("--burst") {
            vm.claude.ask("Et en trois points courts, qu'est-ce qu'elle propose ?")
            for frame in 0..<10 {
                await shot(window, output, "burst-send-\(frame)", settle: false)
                try? await Task.sleep(for: .milliseconds(70))
            }
            var wasRunning = true
            var frame = 0
            for _ in 0..<600 {
                let running = vm.claude.exchanges.last?.isRunning ?? false
                if wasRunning && !running || frame > 0 {
                    await shot(window, output, "burst-end-\(frame)", settle: false)
                    frame += 1
                    if frame >= 10 { break }
                }
                wasRunning = running
                try? await Task.sleep(for: .milliseconds(70))
            }
            if CommandLine.arguments.contains("--burst-only") { return }
        }

        // 2. Create a file: permission card, then allowed.
        vm.claude.ask("Crée un fichier bonjour.txt contenant exactement le mot Bonjour.")
        var asked = false
        for _ in 0..<300 {
            if vm.claude.permission != nil { asked = true; break }
            if let last = vm.claude.exchanges.last, !last.isRunning { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        say("permission asked:", asked, vm.claude.permission.map { "\($0.title) — \($0.detail)" } ?? "-")
        await shot(window, output, "agent-2-permission")
        // The closed island shows it too.
        vm.debugKeepOpen = false
        vm.close()
        try? await Task.sleep(for: .milliseconds(700))
        say("closed compact:", vm.compact)
        await shot(window, output, "agent-2-permission-closed")
        vm.debugKeepOpen = true
        vm.open(tab: .claude)
        try? await Task.sleep(for: .milliseconds(600))
        vm.claude.allow()
        await follow(vm, window, output, "agent-3")
        let created = (try? String(contentsOf: folder.appendingPathComponent("bonjour.txt"), encoding: .utf8)) ?? "(absent)"
        say("bonjour.txt:", created.trimmingCharacters(in: .whitespacesAndNewlines))

        // 3. The web, then close the island while it works.
        vm.claude.ask("Cherche sur le web la dernière version stable de Swift. Une phrase, avec la source.")
        try? await Task.sleep(for: .seconds(2))
        vm.debugKeepOpen = false
        vm.close()
        try? await Task.sleep(for: .milliseconds(700))
        say("closed while working:", vm.compact)
        await shot(window, output, "agent-4-working-closed")
        for _ in 0..<600 {
            if let last = vm.claude.exchanges.last, !last.isRunning { break }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(600))
        say("after web, closed:", vm.compact)
        await shot(window, output, "agent-5-finished-closed")
        vm.debugKeepOpen = true
        vm.open(tab: .claude)
        try? await Task.sleep(for: .seconds(1.2))
        let last = vm.claude.exchanges.last
        say("web answer:", last?.answer ?? "-", "sources:", last?.sources.map(\.absoluteString) ?? [])
        say("steps:", last?.steps.map { "\($0.title):\($0.state)" } ?? [])
        await shot(window, output, "agent-6-web")
        vm.claude.clear()
        try? await Task.sleep(for: .milliseconds(500))
    }

    /// Screenshots while an answer streams, and once it's done.
    private static func follow(_ vm: NotchViewModel, _ window: NSWindow, _ output: URL, _ name: String) async {
        var frames = 0
        for tick in 0..<600 {
            guard let last = vm.claude.exchanges.last else { break }
            if !last.isRunning || vm.claude.permission != nil { break }
            if tick % 12 == 4 && frames < 3 {
                frames += 1
                await shot(window, output, "\(name)-live-\(frames)", settle: false)
            }
            try? await Task.sleep(for: .milliseconds(100))
        }
        try? await Task.sleep(for: .milliseconds(700))
        let last = vm.claude.exchanges.last
        say(name, "state:", String(describing: last?.state), "steps:", last?.steps.map { "\($0.title) \($0.detail) \($0.state)" } ?? [],
            "answer:", last?.answer ?? "-")
        await shot(window, output, "\(name)-done")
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

    private static func shot(_ window: NSWindow, _ output: URL, _ name: String, settle: Bool = true) async {
        if settle { try? await Task.sleep(for: .milliseconds(350)) }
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
