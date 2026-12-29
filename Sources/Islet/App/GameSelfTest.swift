#if DEBUG
import AppKit
import SwiftUI

/// Developer check of the 1.7 features (debug builds only), without touching the mouse,
/// the user's best score or their preferences: events go straight to the island's window.
///   Islet.app/Contents/MacOS/Islet --game-selftest /tmp/game-test
@MainActor
enum GameSelfTest {
    private static var failures = 0

    /// Rules only: a simple player must be able to go far on any forest.
    static func simulate() {
        var scores: [Int] = [], stuck = 0
        for seed in 1...400 {
            var engine = GameEngine(seed: UInt64(seed) &* 0x9E37_79B9)
            var time: CGFloat = 0
            while !engine.crashed, time < 180 {
                bot(&engine)
                _ = engine.advance(by: 1 / 60)
                time += 1 / 60
            }
            if engine.crashed { stuck += 1 }
            scores.append(engine.score)
        }
        scores.sort()
        say("bot: median", scores[200], "min", scores[0], "max", scores[399], "crashed within 3 min:", stuck, "/ 400")
        check("forests are playable", stuck < 20)

        var idle = GameEngine(seed: 5)
        var frames = 0
        while !idle.crashed, frames < 6000 { _ = idle.advance(by: 1 / 60); frames += 1 }
        check("doing nothing loses", idle.crashed)
    }

    private static func bot(_ engine: inout GameEngine) {
        engine.input.duck = false
        guard let next = engine.obstacles.filter({ $0.x + $0.kind.size.width > engine.x + 4 }).min(by: { $0.x < $1.x }) else { return }
        let gap = next.x - (engine.x + 36), speed = engine.speed + next.ownSpeed
        if next.kind == .macaw, next.y > 40 { return }
        if next.kind == .macaw, next.y > 12 {
            if gap < speed * 0.2 { engine.input.duck = true }
            return
        }
        if !engine.isAirborne, gap < speed * 0.14 { engine.pressJump() }
    }

    /// A forest played by the bot up to this score (for pictures).
    static func played(to score: Int, thenCrash: Bool = false) -> GameEngine {
        for seed in 11...60 {
            var engine = GameEngine(seed: UInt64(seed) &* 0x9E37_79B9)
            while !engine.crashed, engine.score < score || engine.obstacles.count < 2 {
                bot(&engine)
                _ = engine.advance(by: 1 / 60)
            }
            if engine.crashed { continue }
            engine.input = .init()
            while thenCrash, !engine.crashed { _ = engine.advance(by: 1 / 60) }
            return engine
        }
        return GameEngine()
    }

    static func run(vm: NotchViewModel, output: URL) {
        try? FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)
        vm.game.isSelfTest = true
        Task { @MainActor in
            simulate()
            try? await Task.sleep(for: .seconds(5))
            guard let window = NSApp.windows.first(where: { $0 is NotchPanel }) else { return say("no panel") }
            await youTube(vm)
            await cards(vm, window, output)
            await game(vm, window, output)
            say(failures == 0 ? "ALL OK" : "\(failures) FAILED")
            NSApp.terminate(nil)
        }
    }

    // MARK: - YouTube

    private static func youTube(_ vm: NotchViewModel) async {
        func state(_ title: String, _ size: CGSize?, id: String, bundle: String = "com.google.Chrome") -> NowPlayingBridge.State {
            var data: Data?
            if let size {
                let image = NSImage(size: size, flipped: false) { rect in
                    NSGradient(colors: [.systemTeal, .systemPink])?.draw(in: rect, angle: 30)
                    return true
                }
                data = image.tiffRepresentation
            }
            return .init(bundleID: bundle, title: title, artist: "Test", album: "", duration: 200, position: 1, positionDate: Date(),
                         isPlaying: true, artworkID: id, artwork: data)
        }
        let media = vm.media
        func shown() -> String? { media.track?.title }
        let video = CGSize(width: 320, height: 180), square = CGSize(width: 300, height: 300)

        media.debugSystem(state("Video A", video, id: "a"), hidesYouTube: false)
        check("YouTube shows by default", shown() == "Video A")
        media.debugSystem(state("Video A", video, id: "a"), hidesYouTube: true)
        try? await Task.sleep(for: .milliseconds(400))
        check("YouTube hidden", shown() == nil && !media.isPlaying)
        media.debugSystem(state("Video B", nil, id: ""), hidesYouTube: true)
        check("next video held back", shown() == nil)
        media.debugSystem(state("Video B", video, id: "b"), hidesYouTube: true)
        try? await Task.sleep(for: .milliseconds(1900))
        check("next video hidden, no flash", shown() == nil)
        media.debugSystem(state("Song", square, id: "c"), hidesYouTube: true)
        try? await Task.sleep(for: .milliseconds(400))
        check("music in the browser stays", shown() == "Song" && media.isPlaying)
        media.debugSystem(state("Episode", video, id: "d", bundle: "org.videolan.vlc"), hidesYouTube: true)
        check("other apps untouched", shown() == "Episode")
        media.debugSystem(state("No cover", nil, id: ""), hidesYouTube: true)
        try? await Task.sleep(for: .milliseconds(1800))
        check("page without cover shows after a moment", shown() == "No cover")
        media.debugSystem(nil, hidesYouTube: false)
        check("nothing left", shown() == nil)
    }

    // MARK: - Cards

    private static func cards(_ vm: NotchViewModel, _ window: NSWindow, _ output: URL) async {
        func card(_ title: String) -> ClaudeCard {
            ClaudeCard(id: UUID().uuidString, source: .islet, kind: .finished, title: title,
                       detail: "Les trois fichiers sont corrigés et les tests passent.", project: "Islet")
        }
        vm.debugShowClaudeCard(card("Première annonce"))
        vm.debugShowClaudeCard(card("Deuxième annonce"))
        try? await Task.sleep(for: .seconds(1.6))
        await shot(window, output, "01-card")
        guard case .claudeCard(let first) = vm.compact else { return check("card shown", false) }
        // The cross sits at the end of the card, under the camera.
        let island = vm.islandFrameSize
        let point = NSPoint(x: window.frame.width / 2 + island.width / 2 - vm.radii.top - 8 - 12,
                            y: window.frame.height - vm.notch.size.height - 5 - 21)
        click(point, in: window)
        try? await Task.sleep(for: .seconds(1))
        if case .claudeCard(let second) = vm.compact {
            check("cross: next card, island stays closed", second.id != first.id && vm.status != .open)
        } else { check("cross: next card, island stays closed (status \(vm.status), \(vm.compact.kind))", false) }
        await shot(window, output, "02-next-card")
        click(point, in: window)
        try? await Task.sleep(for: .seconds(1))
        check("cross: put away", vm.compact.kind != "claudeCard" && vm.status != .open)
        await shot(window, output, "03-dismissed")
    }

    // MARK: - Game

    private static func game(_ vm: NotchViewModel, _ window: NSWindow, _ output: URL) async {
        let game = vm.game
        vm.debugKeepOpen = true
        vm.open(tab: .home)
        try? await Task.sleep(for: .milliseconds(700))
        game.wantsKeyboard = true
        withAnimation(.spring(response: 0.36, dampingFraction: 0.84)) { vm.tab = .game }
        try? await Task.sleep(for: .milliseconds(420))
        await shot(window, output, "04-enter", wait: 0)
        try? await Task.sleep(for: .seconds(1))
        await shot(window, output, "05-ready")
        guard let scene = find(GameSceneView.self, in: window.contentView) else { return check("scene", false) }
        check("keyboard on the game", window.firstResponder === scene && vm.isComposing)
        check("still before playing", !scene.isAnimating)

        key(49, down: true, in: window)
        key(49, down: false, in: window)
        check("space starts", game.phase == .running)
        try? await Task.sleep(for: .milliseconds(100))
        check("clock runs", scene.isAnimating)
        key(126, down: true, in: window)
        try? await Task.sleep(for: .milliseconds(150))
        check("up jumps", game.engine.isAirborne)
        await shot(window, output, "06-jump", wait: 0)
        key(126, down: false, in: window)
        key(125, down: true, in: window)
        try? await Task.sleep(for: .milliseconds(350))
        check("down flattens", game.engine.isFlat)
        key(125, down: false, in: window)

        key(53, down: true, in: window)
        try? await Task.sleep(for: .milliseconds(200))
        check("escape pauses, clock stops", game.phase == .paused && !scene.isAnimating && vm.status == .open)
        await shot(window, output, "07-paused")
        key(49, down: true, in: window)
        key(49, down: false, in: window)
        try? await Task.sleep(for: .milliseconds(1500))
        check("space resumes after the countdown", game.phase == .running || game.phase == .over)

        // Plays by itself for a while, to measure the cost.
        var picture = 0
        func watch(_ seconds: Double) async -> Double {
            let cpu = cpuTime(), start = Date()
            while Date().timeIntervalSince(start) < seconds {
                if game.phase == .over { try? await Task.sleep(for: .milliseconds(500)); game.play() }
                if game.phase == .running, let next = game.engine.obstacles.filter({ $0.x + $0.kind.size.width > game.engine.x + 4 }).min(by: { $0.x < $1.x }) {
                    let gap = next.x - (game.engine.x + 36), speed = game.engine.speed + next.ownSpeed
                    let low = next.kind == .macaw && next.y > 12
                    if low { gap < speed * 0.2 && next.y < 40 ? game.press(duck: true) : game.release(duck: true) } else {
                        game.release(duck: true)
                        if !game.engine.isAirborne, gap < speed * 0.15 { game.press(jump: true) }
                    }
                }
                try? await Task.sleep(for: .milliseconds(8))
            }
            return (cpuTime() - cpu) / Date().timeIntervalSince(start) * 100
        }
        let playing = await watch(12)
        await shot(window, output, "08-play-\(picture)", wait: 0)
        picture += 1
        _ = await watch(14)
        await shot(window, output, "09-play-\(picture)", wait: 0)
        game.release(duck: true)
        // Hands off: the runner ends on its back.
        let end = Date()
        while game.phase != .over, Date().timeIntervalSince(end) < 12 { try? await Task.sleep(for: .milliseconds(30)) }
        try? await Task.sleep(for: .milliseconds(230))
        await shot(window, output, "10-tumble", wait: 0)
        await shot(window, output, "11-over", wait: 1.2)
        check("over, clock stopped", game.phase == .over && !scene.isAnimating)

        let cpu = cpuTime()
        try? await Task.sleep(for: .seconds(4))
        say(String(format: "CPU: %.1f %% playing (test loop included), %.2f %% once over", playing, (cpuTime() - cpu) / 4 * 100))

        game.play()
        try? await Task.sleep(for: .milliseconds(300))
        withAnimation(.islandOpen) { vm.tab = .notes }
        try? await Task.sleep(for: .milliseconds(700))
        check("leaving the tab pauses", game.phase == .paused && !scene.isAnimating)
        check("keyboard given back", !vm.isComposing)
        vm.tab = .game
        try? await Task.sleep(for: .milliseconds(600))
        check("coming back: paused, no keyboard taken", game.phase == .paused && !vm.isComposing)
        vm.debugKeepOpen = false
        game.play()
        try? await Task.sleep(for: .milliseconds(1500))
        check("resumed", game.phase == .running)
        await shot(window, output, "12-before-close", wait: 0)
        vm.close()
        check("closing pauses", game.phase == .paused)
        check("closing keeps the picture of the game", game.frozen?.phase == .running && game.frozen?.picture != nil)
        for index in 0..<7 { await shot(window, output, "13-closing-\(index)", wait: 0) }
        try? await Task.sleep(for: .seconds(1))
        check("picture released", game.frozen == nil && !vm.expandedPouringOut)
        check("nothing left behind once closed", find(GameSceneView.self, in: window.contentView) == nil)
    }

    // MARK: - Helpers

    private static func check(_ name: String, _ ok: Bool) {
        if !ok { failures += 1 }
        say(ok ? "  ok  " : " FAIL ", name)
    }

    private static func say(_ items: Any...) {
        FileHandle.standardError.write((items.map { "\($0)" }.joined(separator: " ") + "\n").data(using: .utf8)!)
    }

    private static func cpuTime() -> Double {
        var usage = rusage()
        getrusage(RUSAGE_SELF, &usage)
        func seconds(_ time: timeval) -> Double { Double(time.tv_sec) + Double(time.tv_usec) / 1e6 }
        return seconds(usage.ru_utime) + seconds(usage.ru_stime)
    }

    private static func key(_ code: UInt16, down: Bool, in window: NSWindow) {
        guard let event = NSEvent.keyEvent(with: down ? .keyDown : .keyUp, location: .zero, modifierFlags: [],
                                           timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: window.windowNumber, context: nil,
                                           characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: code) else { return }
        window.sendEvent(event)
    }

    private static func click(_ point: NSPoint, in window: NSWindow) {
        for type in [NSEvent.EventType.leftMouseDown, .leftMouseUp] {
            guard let event = NSEvent.mouseEvent(with: type, location: point, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                                 windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1,
                                                 pressure: type == .leftMouseUp ? 0 : 1) else { continue }
            NSApp.postEvent(event, atStart: false)
        }
    }

    private static func find<T: NSView>(_ type: T.Type, in view: NSView?) -> T? {
        guard let view else { return nil }
        if let match = view as? T { return match }
        for subview in view.subviews { if let match = find(type, in: subview) { return match } }
        return nil
    }

    private static func shot(_ window: NSWindow, _ output: URL, _ name: String, wait: Double = 0.3) async {
        if wait > 0 { try? await Task.sleep(for: .seconds(wait)) }
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = ["-x", "-o", "-l\(window.windowNumber)", output.appendingPathComponent("\(name).png").path]
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            process.terminationHandler = { _ in done.resume() }
            do { try process.run() } catch { done.resume() }
        }
    }
}
#endif
