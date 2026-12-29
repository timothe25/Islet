import AppKit
import SwiftUI

/// The points, apart from the rest: only the counter redraws while playing.
@MainActor
final class GameScoreboard: ObservableObject {
    @Published fileprivate(set) var score = 0
    @Published fileprivate(set) var flowers = 0
    /// Changes at each milestone (the counter celebrates).
    @Published fileprivate(set) var cheers = 0
}

/// State of the island's little game. It holds no timer: the scene's display link drives
/// it, and only exists while a game is being played on screen. Paused, over or out of
/// sight, the game costs nothing.
@MainActor
final class GameService: ObservableObject {
    enum Phase: Equatable {
        case ready, running, paused, over
        /// Seconds-like countdown before a paused game goes on.
        case resuming(Int)
    }

    @Published private(set) var phase: Phase = .ready
    @Published private(set) var best = UserDefaults.standard.integer(forKey: Preferences.Key.gameBest)
    @Published private(set) var beatsBest = false
    /// Who runs.
    @Published private(set) var skin = GameSkin(rawValue: UserDefaults.standard.string(forKey: Preferences.Key.gameSkin) ?? "") ?? .red
    /// Joined during the last game (the result announces it).
    @Published private(set) var newcomer: GameSkin?
    /// The island is closing: what it showed at that instant (see `freeze`).
    @Published private(set) var frozen: Frozen?
    /// Flowers picked up, all games together. Not published: it changes while playing, and
    /// is only shown between games.
    private(set) var bank = UserDefaults.standard.integer(forKey: Preferences.Key.gameFlowers)
    let board = GameScoreboard()

    struct Frozen {
        let phase: Phase
        let picture: NSImage?
    }

    private(set) var engine = GameEngine()
    /// The game's tab was just clicked: the scene takes the keyboard when it appears.
    var wantsKeyboard = false
    /// Makes the scene the first responder (set by the scene).
    var takeKeyboard: (() -> Void)?
    /// Draws the new state (set by the scene).
    var onFrame: (([GameEngine.Event], CGFloat) -> Void)?
    /// A new game starts on a clean forest (set by the scene).
    var onRestart: (() -> Void)?

    /// The new runner takes its place (set by the scene).
    var onSkin: (() -> Void)?
    /// A picture of the scene as it is on screen (set by the scene).
    var takePicture: (() -> NSImage?)?

    private var bankAtStart = 0
    private var pausedFrom: (phase: Phase, date: Date)?
    private var countdown: Task<Void, Never>?
    private var overDate = Date.distantPast

    var width: CGFloat {
        get { engine.width }
        set { if newValue > 0 { engine.width = newValue } }
    }

    /// Space, a click, or the button: start, go on, or play again.
    func play() {
        switch phase {
        case .ready:
            start()
        case .over:
            // A jump pressed a hair too late must not skip the result.
            if Date().timeIntervalSince(overDate) > 0.45 { start() }
        case .paused:
            resume()
        case .running, .resuming:
            break
        }
    }

    private func start() {
        let width = engine.width
        engine = GameEngine()
        engine.width = width
        board.score = 0
        board.flowers = 0
        beatsBest = false
        newcomer = nil
        bankAtStart = bank
        onRestart?()
        phase = .running
    }

    private func resume() {
        countdown?.cancel()
        countdown = Task { [weak self] in
            for left in stride(from: 3, through: 1, by: -1) {
                self?.phase = .resuming(left)
                try? await Task.sleep(for: .milliseconds(420))
                if Task.isCancelled { return }
            }
            self?.phase = .running
        }
    }

    func pause() {
        wantsKeyboard = false
        releaseKeys()
        switch phase {
        case .running, .resuming:
            countdown?.cancel()
            pausedFrom = (phase, Date())
            phase = .paused
        default:
            break
        }
    }

    // MARK: - Runners

    func isUnlocked(_ skin: GameSkin) -> Bool { bank >= skin.price }

    /// The next one to join, if any is left.
    var nextSkin: GameSkin? { GameSkin.allCases.first { !isUnlocked($0) } }

    func choose(_ next: GameSkin) {
        guard isUnlocked(next), next != skin else { return }
        skin = next
        haptic(.alignment)
        onSkin?()
        #if DEBUG
        if isSelfTest { return }
        #endif
        UserDefaults.standard.set(next.rawValue, forKey: Preferences.Key.gameSkin)
    }

    private func pickUp(_ count: Int) {
        bank += count
        #if DEBUG
        if isSelfTest { return }
        #endif
        UserDefaults.standard.set(bank, forKey: Preferences.Key.gameFlowers)
    }

    // MARK: - Closing

    /// The island is about to close: the page keeps showing this instant while it shrinks
    /// back into the camera. An AppKit view doesn't follow SwiftUI's fades (it would vanish
    /// at once), a picture of it does; and "En pause" must not pop up on the way out.
    func freeze() {
        var shown = phase
        // The click outside may have taken the keyboard, hence paused, just before.
        if phase == .paused, let pausedFrom, Date().timeIntervalSince(pausedFrom.date) < 0.3 { shown = pausedFrom.phase }
        frozen = Frozen(phase: shown, picture: takePicture?())
    }

    func thaw() {
        if frozen != nil { frozen = nil }
    }

    // MARK: - Keys

    func press(jump: Bool = false, duck: Bool = false, left: Bool = false, right: Bool = false) {
        if jump {
            if phase == .running { engine.pressJump() } else { play() }
        }
        if duck { engine.input.duck = true }
        if left { engine.input.left = true }
        if right { engine.input.right = true }
    }

    func release(jump: Bool = false, duck: Bool = false, left: Bool = false, right: Bool = false) {
        if jump { engine.releaseJump() }
        if duck { engine.input.duck = false }
        if left { engine.input.left = false }
        if right { engine.input.right = false }
    }

    func releaseKeys() { engine.input = GameEngine.Input() }

    // MARK: - Frames

    /// One frame of the display link.
    func tick(_ time: CGFloat) {
        guard phase == .running else { return }
        let events = engine.advance(by: time)
        if engine.score != board.score { board.score = engine.score }
        if engine.flowerCount != board.flowers {
            pickUp(engine.flowerCount - board.flowers)
            board.flowers = engine.flowerCount
        }
        onFrame?(events, time)
        for event in events {
            switch event {
            case .milestone:
                board.cheers += 1
                haptic(.alignment)
            case .crashed:
                crash()
            default:
                break
            }
        }
    }

    private func crash() {
        haptic(.levelChange)
        overDate = Date()
        newcomer = GameSkin.allCases.last { $0.price > bankAtStart && $0.price <= bank }
        if engine.score > best {
            beatsBest = best > 0
            best = engine.score
            #if DEBUG
            if isSelfTest { phase = .over; return }
            #endif
            UserDefaults.standard.set(best, forKey: Preferences.Key.gameBest)
        }
        phase = .over
    }

    private func haptic(_ pattern: NSHapticFeedbackManager.FeedbackPattern) {
        guard Preferences.bool(Preferences.Key.hapticFeedback) else { return }
        NSHapticFeedbackManager.defaultPerformer.perform(pattern, performanceTime: .now)
    }

    #if DEBUG
    /// Never writes the user's best score, flowers or crab.
    var isSelfTest = false

    func debugSet(phase: Phase, engine: GameEngine, best: Int, beatsBest: Bool = false,
                  bank: Int = 0, skin: GameSkin = .red, newcomer: GameSkin? = nil) {
        self.bank = bank
        self.skin = skin
        self.newcomer = newcomer
        self.engine = engine
        self.best = best
        self.beatsBest = beatsBest
        board.score = engine.score
        board.flowers = engine.flowerCount
        self.phase = phase
    }
    #endif
}
