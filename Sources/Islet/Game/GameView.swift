import SwiftUI

/// "Jeu" tab: Crabe Express, a little endless run through the rainforest.
struct GameView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var game: GameService

    private static let spring = Animation.spring(response: 0.42, dampingFraction: 0.78)
    private let shape = RoundedRectangle(cornerRadius: 16, style: .continuous)

    var body: some View {
        ZStack {
            scene
            if let picture = game.frozen?.picture {
                Image(nsImage: picture)
                    .resizable()
                    // Smooth: skipped pixels would flicker as it shrinks.
                    .interpolation(.high)
                    .allowsHitTesting(false)
                    .transition(.identity)
            }
            // Dimmed under the messages; clear while playing.
            Color.black.opacity(dim)
                .allowsHitTesting(false)
            VStack {
                GameCounters(board: game.board, best: game.best, bank: showsBank ? game.bank : nil)
                Spacer()
            }
            .padding(.horizontal, 12)
            .padding(.top, 9)
            .allowsHitTesting(false)
            message
        }
        .clipShape(shape)
        .overlay(shape.strokeBorder(.white.opacity(0.14), lineWidth: 1).allowsHitTesting(false))
        .environment(\.colorScheme, .dark)
        .animation(Self.spring, value: shown)
        .onAppear {
            guard game.wantsKeyboard else { return }
            game.wantsKeyboard = false
            // Once the scene is in the window.
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                vm.focusGame()
            }
        }
        // Another page took its place, or files are being dropped on the island.
        .onDisappear { game.pause() }
    }

    /// The phase to draw: while the island closes, the one it had when that began.
    private var shown: GameService.Phase { game.frozen?.phase ?? game.phase }

    private var showsBank: Bool { shown == .ready || shown == .over }

    private var dim: Double {
        switch shown {
        case .running: 0
        case .ready: 0.2
        case .resuming: 0.18
        case .paused, .over: 0.42
        }
    }

    @ViewBuilder
    private var scene: some View {
        #if DEBUG
        if SnapshotMode.isActive {
            Image(nsImage: GameSceneView.debugImage(game, size: CGSize(width: vm.openWidth - 40, height: NotchViewModel.baseContentHeight - 26)))
        } else {
            liveScene
        }
        #else
        liveScene
        #endif
    }

    private var liveScene: some View {
        GameScene(game: game, phase: game.phase, onClick: { vm.focusGame() }, onEscape: escape)
    }

    /// Escape pauses first, then puts the island away.
    private func escape() {
        if game.phase == .running { game.pause() } else { vm.close() }
    }

    // MARK: - Messages

    @ViewBuilder
    private var message: some View {
        switch shown {
        case .ready:
            VStack(spacing: 8) {
                VStack(spacing: 8) {
                    PopTitle(text: "Crabe Express")
                    HStack(spacing: 12) {
                        KeyHint(keys: ["Espace", "↑"], label: "Sauter")
                        KeyHint(keys: ["↓"], label: "Se baisser")
                        KeyHint(keys: ["←", "→"], label: "Bouger")
                    }
                }
                .allowsHitTesting(false)
                picker(columns: 6)
                Text(vm.isComposing ? "Espace pour commencer" : "Cliquez pour commencer")
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85))
                    .contentTransition(.opacity)
                    .allowsHitTesting(false)
            }
            .shadow(color: .black.opacity(0.35), radius: 3, y: 1)
            .transition(Self.pop)
        case .running:
            EmptyView()
        case .resuming(let left):
            Text("\(left)")
                .font(.system(size: 46, weight: .black, design: .rounded))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 4, y: 2)
                .id(left)
                .allowsHitTesting(false)
                .transition(.asymmetric(insertion: .scale(scale: 1.8).combined(with: .opacity),
                                        removal: .scale(scale: 0.5).combined(with: .opacity)))
        case .paused:
            VStack(spacing: 10) {
                PopTitle(text: "En pause")
                action("Reprendre", symbol: "play.fill")
            }
            .transition(Self.pop)
        case .over:
            HStack(spacing: 34) {
                GameOverCard(score: game.engine.score, best: game.best, record: game.beatsBest) {
                    action("Rejouer", symbol: "arrow.counterclockwise")
                }
                VStack(spacing: 7) {
                    Text(news)
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(game.newcomer == nil ? .white.opacity(0.8) : Color(red: 1, green: 0.85, blue: 0.35))
                        .modifier(RecordShine(active: game.newcomer != nil))
                    picker(columns: 3)
                }
            }
            .transition(Self.pop)
        }
    }

    /// Under the result: who just joined, or how far the next one is.
    private var news: String {
        if let newcomer = game.newcomer { return "\(newcomer.name) vous rejoint !" }
        guard let next = game.nextSkin else { return "Collection complète" }
        let left = next.price - game.bank
        return "Encore \(left) fleur\(left > 1 ? "s" : "") pour \(next.name)"
    }

    private func picker(columns: Int) -> some View {
        SkinPicker(skins: GameSkin.allCases, columns: columns, chosen: game.skin, newcomer: game.newcomer, bank: game.bank) { skin in
            vm.focusGame()
            game.choose(skin)
        }
    }

    private static let pop = AnyTransition.asymmetric(
        insertion: .scale(scale: 0.86).combined(with: .opacity).combined(with: .offset(y: 8)),
        removal: .scale(scale: 1.08).combined(with: .opacity).animation(.easeOut(duration: 0.16)))

    private func action(_ title: String, symbol: String) -> some View {
        Button {
            vm.focusGame()
            game.play()
        } label: {
            HStack(spacing: 6) {
                Image(systemName: symbol).font(.system(size: 10, weight: .bold))
                Text(title).font(.system(size: 12, weight: .semibold))
                if vm.isComposing {
                    Text("Espace")
                        .font(.system(size: 9, weight: .semibold))
                        .padding(.horizontal, 5)
                        .frame(height: 15)
                        .background(RoundedRectangle(cornerRadius: 4, style: .continuous).fill(.black.opacity(0.12)))
                }
            }
            .foregroundStyle(.black)
            .padding(.horizontal, 13)
            .frame(height: 28)
            .background(Capsule().fill(.white))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.92))
    }
}

/// Letters that hop in one after the other.
private struct PopTitle: View {
    var text: String
    @State private var shown = SnapshotMode.isActive

    var body: some View {
        HStack(spacing: 0) {
            ForEach(Array(text.enumerated()), id: \.offset) { index, letter in
                Text(String(letter))
                    .offset(y: shown ? 0 : 14)
                    .scaleEffect(shown ? 1 : 0.5, anchor: .bottom)
                    .opacity(shown ? 1 : 0)
                    .animation(AnimationTuning.reduceMotion ? .easeOut(duration: 0.2)
                               : .spring(response: 0.4, dampingFraction: 0.55).delay(0.06 + Double(index) * 0.022), value: shown)
            }
        }
        .font(.system(size: 21, weight: .black, design: .rounded))
        .foregroundStyle(.white)
        .onAppear { shown = true }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(text)
    }
}

private struct KeyHint: View {
    var keys: [String]
    var label: String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(keys, id: \.self) { key in
                Text(key)
                    .font(.system(size: 9.5, weight: .bold, design: .rounded))
                    .foregroundStyle(.black.opacity(0.8))
                    .padding(.horizontal, 5)
                    .frame(minWidth: 18, minHeight: 17)
                    .background {
                        // A key cap: a lighter face on a darker edge.
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(Color(white: 0.68)).offset(y: 1.5)
                        RoundedRectangle(cornerRadius: 4.5, style: .continuous).fill(.white)
                    }
            }
            Text(label)
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.white)
        }
        .fixedSize()
    }
}

/// The collection: a click chooses who runs. Those still to come are shadows, with the
/// flowers they ask for.
private struct SkinPicker: View {
    var skins: [GameSkin]
    var columns: Int
    var chosen: GameSkin
    var newcomer: GameSkin?
    var bank: Int
    var choose: (GameSkin) -> Void

    var body: some View {
        Grid(horizontalSpacing: 6, verticalSpacing: 6) {
            ForEach(Array(stride(from: 0, to: skins.count, by: columns)), id: \.self) { start in
                GridRow {
                    ForEach(skins[start..<min(start + columns, skins.count)]) { skin in
                        SkinChip(skin: skin, chosen: skin == chosen, unlocked: bank >= skin.price, new: skin == newcomer) { choose(skin) }
                    }
                }
            }
        }
    }
}

private struct SkinChip: View {
    var skin: GameSkin
    var chosen: Bool
    var unlocked: Bool
    var new: Bool
    var choose: () -> Void
    @State private var hovering = false
    @State private var landed = SnapshotMode.isActive

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: 9, style: .continuous)
        let image = GameSprites.look(skin).run[0]
        Button(action: choose) {
            Image(decorative: image, scale: 1)
                .interpolation(.none)
                .resizable()
                // Three backing pixels per pixel (two for the shadows): crisp.
                .frame(width: CGFloat(image.width) * (unlocked ? 1.5 : 1), height: CGFloat(image.height) * (unlocked ? 1.5 : 1))
                .brightness(unlocked ? 0 : -1)
                .opacity(unlocked ? 1 : 0.4)
                .scaleEffect(new && !landed ? 0.2 : (hovering && unlocked ? 1.15 : 1), anchor: .bottom)
                .offset(y: unlocked ? 0 : -5)
                .frame(width: 46, height: 34)
                .overlay(alignment: .bottom) {
                    if !unlocked {
                        HStack(spacing: 2.5) {
                            Image(decorative: GameSprites.flower, scale: 1).interpolation(.none).resizable().frame(width: 7, height: 7)
                            Text("\(skin.price)").font(.system(size: 9, weight: .bold, design: .rounded).monospacedDigit())
                        }
                        .foregroundStyle(.white)
                        .padding(.bottom, 2)
                    }
                }
                .background(shape.fill(Color(red: 0.1, green: 0.16, blue: 0.3).opacity(0.5)))
                .background(shape.fill(.white.opacity(chosen ? 0.34 : (hovering && unlocked ? 0.24 : 0.14))))
                .overlay(shape.strokeBorder(.white.opacity(chosen ? 0.95 : 0.12), lineWidth: chosen ? 1.5 : 1))
                .contentShape(shape)
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.9))
        .disabled(!unlocked)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.6), value: hovering)
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: chosen)
        .onAppear { withAnimation(.spring(response: 0.45, dampingFraction: 0.5).delay(0.45)) { landed = true } }
        .help(unlocked ? skin.name : "\(skin.name) : \(skin.price) fleurs à ramasser")
        .accessibilityLabel(unlocked ? skin.name : "\(skin.name), à débloquer avec \(skin.price) fleurs")
        .accessibilityAddTraits(chosen ? .isSelected : [])
    }
}

/// Flowers on the left, points and record on the right.
private struct GameCounters: View {
    @ObservedObject var board: GameScoreboard
    var best: Int
    /// Every flower picked up so far, between games (nil: this game's).
    var bank: Int?
    @State private var cheering = false

    private var count: Int { bank ?? board.flowers }

    var body: some View {
        HStack(spacing: 6) {
            Image(decorative: GameSprites.flower, scale: 1)
                .interpolation(.none)
                .resizable()
                .frame(width: 14, height: 14)
            Text("\(count)")
                .contentTransition(.numericText(value: Double(count)))
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: count)
            Spacer()
            if best > 0 {
                HStack(spacing: 3) {
                    Image(systemName: "trophy.fill").font(.system(size: 8.5, weight: .bold))
                    Text("\(best)")
                }
                .opacity(0.72)
            }
            Text(String(format: "%05d", board.score))
                .foregroundStyle(cheering ? Color(red: 1, green: 0.87, blue: 0.4) : .white)
                .scaleEffect(cheering ? 1.28 : 1, anchor: .trailing)
        }
        .font(.system(size: 12.5, weight: .bold, design: .rounded).monospacedDigit())
        .foregroundStyle(.white)
        .shadow(color: .black.opacity(0.45), radius: 2, y: 1)
        .onChange(of: board.cheers) { _, _ in
            withAnimation(.spring(response: 0.22, dampingFraction: 0.5)) { cheering = true }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.35)) { cheering = false }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Score \(board.score), \(count) fleurs, record \(best)")
    }
}

private struct GameOverCard<Action: View>: View {
    var score: Int
    var best: Int
    var record: Bool
    @ViewBuilder var action: Action
    @State private var counted = SnapshotMode.isActive

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 5) {
                if record { Image(systemName: "trophy.fill") }
                Text(record ? "Nouveau record !" : "Retourné comme une crêpe")
            }
            .font(.system(size: 11.5, weight: .semibold))
            .foregroundStyle(record ? Color(red: 1, green: 0.85, blue: 0.35) : .white.opacity(0.8))
            .modifier(RecordShine(active: record))
            // The points roll up from zero.
            Text("\(counted ? score : 0)")
                .font(.system(size: 34, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
                .contentTransition(.numericText(value: Double(counted ? score : 0)))
            action
        }
        .onAppear {
            withAnimation(.spring(response: 0.7, dampingFraction: 0.9).delay(0.18)) { counted = true }
        }
    }
}

private struct RecordShine: ViewModifier {
    var active: Bool
    func body(content: Content) -> some View {
        if active { content.shimmerOnce(delay: 0.5) } else { content }
    }
}
