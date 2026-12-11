import AppKit
import SwiftUI

/// "Claude" tab: a quick question, answered right in the island.
struct ClaudeView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var claude: ClaudeService
    @AppStorage(Preferences.Key.claudeModel) private var model = ClaudeService.Model.opus

    @State private var draft = ""
    @FocusState private var fieldFocused: Bool
    @Namespace private var glass

    static let spring = Animation.spring(response: 0.42, dampingFraction: 0.84)
    /// Claude's warm orange, for its mark only.
    static let tint = Color(red: 0.85, green: 0.47, blue: 0.34)

    var body: some View {
        VStack(spacing: 10) {
            switch claude.account {
            case .ready:
                header
                if claude.exchanges.isEmpty {
                    WelcomeView(model: model, ask: ask)
                        .transition(.islandContent(anchor: .center))
                } else {
                    ConversationView(claude: claude)
                        .transition(.opacity)
                }
                composer
            default:
                AccountCard(claude: claude)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.islandContent(anchor: .center))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
        .animation(Self.spring, value: claude.account)
        .animation(Self.spring, value: claude.exchanges.isEmpty)
        .onAppear { claude.refreshStatus() }
        .onDisappear { stopTyping() }
        .onChange(of: vm.isComposing) { _, composing in
            if !composing { fieldFocused = false }
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 8) {
            ClaudeMark(thinking: claude.isBusy, size: 13)
            Text("Claude")
                .font(.system(size: 13, weight: .semibold))
            Menu {
                Picker("Modèle", selection: $model) {
                    ForEach(ClaudeService.Model.allCases) { model in
                        Text("\(model.title) · \(model.detail)").tag(model)
                    }
                }
                .pickerStyle(.inline)
            } label: {
                HStack(spacing: 3) {
                    Text(model.title)
                    Image(systemName: "chevron.down").font(.system(size: 7, weight: .bold))
                }
                .font(.system(size: 10.5, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.6))
                .padding(.horizontal, 8)
                .frame(height: 20)
                .background(Capsule().fill(.primary.opacity(0.07)))
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .fixedSize()
            .help("Modèle utilisé pour les prochaines questions")
            Spacer()
            if !claude.exchanges.isEmpty {
                Button {
                    claude.clear()
                    draft = ""
                } label: {
                    Label("Nouvelle", systemImage: "square.and.pencil")
                }
                .buttonStyle(PillButtonStyle())
                .help("Nouvelle conversation (efface celle-ci)")
                .transition(.scale(scale: 0.8).combined(with: .opacity))
            }
        }
        .frame(height: 22)
    }

    // MARK: - Composer

    private var composer: some View {
        let canSend = !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return IslandGlassGroup(spacing: 8) {
            HStack(spacing: 8) {
                if SnapshotMode.isActive {
                    // ImageRenderer can't draw a text field.
                    Text(claude.exchanges.isEmpty ? "Demandez n'importe quoi à Claude…" : "Une autre question…")
                        .font(.system(size: 12.5))
                        .foregroundStyle(.primary.opacity(0.35))
                        .padding(.horizontal, 14)
                        .frame(height: 36)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .islandGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
                } else {
                TextField(claude.exchanges.isEmpty ? "Demandez n'importe quoi à Claude…" : "Une autre question…",
                          text: $draft, axis: .vertical)
                    .textFieldStyle(.plain)
                    .font(.system(size: 12.5))
                    .lineLimit(1...3)
                    .focused($fieldFocused)
                    .onSubmit(send)
                    .onExitCommand(perform: stopTyping)
                    .allowsHitTesting(vm.isComposing)
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .frame(minHeight: 36)
                .frame(maxWidth: .infinity, alignment: .leading)
                // The panel only takes the keyboard on purpose: a click on the field asks for it.
                .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                .onTapGesture { if !vm.isComposing { startTyping() } }
                .islandGlass(RoundedRectangle(cornerRadius: 18, style: .continuous), interactive: false)
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Self.tint.opacity(fieldFocused ? 0.55 : 0), lineWidth: 1)
                        .animation(.easeOut(duration: 0.2), value: fieldFocused)
                }
                .islandGlassID("field", in: glass)
                }

                if claude.isBusy {
                    ComposerButton(symbol: "stop.fill", tint: Self.tint, enabled: true, help: "Arrêter") { claude.stop() }
                        .islandGlassID("action", in: glass)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                } else {
                    ComposerButton(symbol: "arrow.up", tint: Self.tint, enabled: canSend, help: "Envoyer (Entrée)", action: send)
                        .islandGlassID("action", in: glass)
                        .transition(.scale(scale: 0.6).combined(with: .opacity))
                }
            }
        }
        .animation(Self.spring, value: claude.isBusy)
    }

    private func startTyping() {
        vm.beginComposing()
        Task { @MainActor in
            // Focus once the panel has become key.
            try? await Task.sleep(for: .milliseconds(90))
            fieldFocused = true
        }
    }

    private func stopTyping() {
        fieldFocused = false
        vm.endComposing()
    }

    private func send() {
        let question = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !claude.isBusy else { return }
        draft = ""
        claude.ask(question)
    }

    private func ask(_ question: String, _ label: String?) {
        claude.ask(question, label: label)
    }
}

// MARK: - Welcome

private struct WelcomeView: View {
    var model: ClaudeService.Model
    var ask: (String, String?) -> Void
    @State private var clipboardHint = false

    private struct Action: Identifiable {
        let id: String
        let symbol: String
        let instruction: String
    }

    private static let actions = [
        Action(id: "Résumer", symbol: "text.append", instruction: "Résume ce texte en quelques points."),
        Action(id: "Expliquer", symbol: "lightbulb", instruction: "Explique simplement ce texte."),
        Action(id: "Corriger", symbol: "checkmark.seal", instruction: "Corrige l'orthographe et la grammaire de ce texte, et donne uniquement la version corrigée."),
        Action(id: "Traduire", symbol: "character.bubble", instruction: "Traduis ce texte (en anglais s'il est en français, sinon en français)."),
    ]

    var body: some View {
        VStack(spacing: 12) {
            Spacer(minLength: 0)
            HStack(spacing: 12) {
                ClaudeMark(thinking: false, size: 22)
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(ClaudeView.tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 3) {
                    Text("Une question rapide ?")
                        .font(.system(size: 14, weight: .semibold))
                    Text("Claude répond ici même, avec \(model.title). Rien n'est conservé.")
                        .font(.system(size: 11))
                        .foregroundStyle(.primary.opacity(0.5))
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "doc.on.clipboard")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.4))
                ForEach(Self.actions) { action in
                    Button {
                        useClipboard(action)
                    } label: {
                        Label(action.id, systemImage: action.symbol)
                    }
                    .buttonStyle(PillButtonStyle())
                    .help("\(action.id) le texte copié")
                }
            }
            .overlay(alignment: .bottom) {
                if clipboardHint {
                    Text("Copiez d'abord un texte (⌘C).")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.orange)
                        .offset(y: 18)
                        .transition(.opacity.combined(with: .offset(y: -4)))
                }
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity)
    }

    /// The clipboard is read only now, on the user's click.
    private func useClipboard(_ action: Action) {
        let text = NSPasteboard.general.string(forType: .string)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard !text.isEmpty else {
            withAnimation(ClaudeView.spring) { clipboardHint = true }
            Task { @MainActor in
                try? await Task.sleep(for: .seconds(2))
                withAnimation(.easeOut(duration: 0.3)) { clipboardHint = false }
            }
            return
        }
        let clipped = String(text.prefix(20_000))
        let preview = clipped.replacingOccurrences(of: "\n", with: " ").prefix(60)
        ask("\(action.instruction)\n\n\"\"\"\n\(clipped)\n\"\"\"", "\(action.id) : « \(preview)\(clipped.count > 60 ? "…" : "") »")
    }
}

// MARK: - Conversation

private struct ConversationView: View {
    @ObservedObject var claude: ClaudeService
    private static let bottom = "bottom"

    var body: some View {
        if SnapshotMode.isActive {
            // ImageRenderer can't draw a scroll view: the conversation, bottom-aligned.
            Color.clear
                .overlay(alignment: .bottom) {
                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(claude.exchanges) { exchange in
                            ExchangeView(exchange: exchange, isLast: exchange.id == claude.exchanges.last?.id, claude: claude)
                        }
                    }
                    .fixedSize(horizontal: false, vertical: true)
                }
                .clipped()
        } else {
            scroller
        }
    }

    private var scroller: some View {
        ScrollViewReader { proxy in
            ScrollView(.vertical, showsIndicators: false) {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(claude.exchanges) { exchange in
                        ExchangeView(exchange: exchange, isLast: exchange.id == claude.exchanges.last?.id, claude: claude)
                            .id(exchange.id)
                            .transition(.asymmetric(insertion: .offset(y: 14).combined(with: .opacity), removal: .opacity))
                    }
                    Color.clear.frame(height: 1).id(Self.bottom)
                }
                .padding(.vertical, 6)
            }
            .defaultScrollAnchor(.bottom)
            // Follow the answer as it streams in.
            .onChange(of: claude.exchanges.last?.answer.count) { _, _ in proxy.scrollTo(Self.bottom, anchor: .bottom) }
            .onChange(of: claude.exchanges.count) { _, _ in
                withAnimation(ClaudeView.spring) { proxy.scrollTo(Self.bottom, anchor: .bottom) }
            }
        }
        .mask(
            LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .black, location: 0.06),
                                   .init(color: .black, location: 0.94), .init(color: .clear, location: 1)],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

private struct ExchangeView: View {
    var exchange: ClaudeService.Exchange
    var isLast: Bool
    var claude: ClaudeService
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            // The question, on the right.
            HStack {
                Spacer(minLength: 80)
                Text(exchange.label ?? exchange.question)
                    .font(.system(size: 12, weight: .medium))
                    .lineLimit(4)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.primary.opacity(0.08)))
                    .textSelection(.enabled)
            }

            // The answer, on the left.
            HStack(alignment: .top, spacing: 10) {
                ClaudeMark(thinking: exchange.isRunning, size: 12)
                    .frame(width: 22, height: 22)
                    .background(Circle().fill(ClaudeView.tint.opacity(0.14)))
                VStack(alignment: .leading, spacing: 6) {
                    if exchange.state == .waiting {
                        ThinkingDots()
                            .frame(height: 22)
                            .transition(.opacity)
                    } else if !exchange.answer.isEmpty {
                        Text(Self.markdown(exchange.answer))
                            .font(.system(size: 12.5))
                            .lineSpacing(2)
                            .textSelection(.enabled)
                            .fixedSize(horizontal: false, vertical: true)
                            .padding(.top, 3)
                    }
                    footer
                }
                Spacer(minLength: 20)
            }
        }
    }

    @ViewBuilder
    private var footer: some View {
        switch exchange.state {
        case .done, .cancelled:
            HStack(spacing: 4) {
                if exchange.state == .cancelled {
                    Text("Interrompu")
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.4))
                        .padding(.trailing, 4)
                }
                MiniButton(symbol: copied ? "checkmark" : "doc.on.doc", help: "Copier la réponse") {
                    NSPasteboard.general.clearContents()
                    NSPasteboard.general.setString(exchange.answer, forType: .string)
                    withAnimation(ClaudeView.spring) { copied = true }
                    Task { @MainActor in
                        try? await Task.sleep(for: .seconds(1.4))
                        withAnimation(ClaudeView.spring) { copied = false }
                    }
                }
                if isLast {
                    MiniButton(symbol: "arrow.clockwise", help: "Reformuler la réponse") { claude.retry(exchange) }
                }
            }
            .transition(.opacity.combined(with: .offset(y: -3)))
        case .failed(let message):
            HStack(spacing: 8) {
                Label(message, systemImage: "exclamationmark.triangle.fill")
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.orange)
                    .lineLimit(2)
                if isLast {
                    if claude.account == .signedOut {
                        Button("Se reconnecter") { claude.signIn() }
                            .buttonStyle(PillButtonStyle())
                    } else {
                        Button("Réessayer") { claude.retry(exchange) }
                            .buttonStyle(PillButtonStyle())
                    }
                }
            }
            .padding(.top, 3)
            .transition(.opacity)
        default:
            EmptyView()
        }
    }

    /// Inline Markdown (bold, italics, code, links); line breaks and list markers kept as typed.
    static func markdown(_ text: String) -> AttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace,
                                                              failurePolicy: .returnPartiallyParsedIfPossible)
        var source = text
        // "- item" / "* item" → "• item", which reads better in a short answer.
        source = source.replacingOccurrences(of: #"(?m)^(\s*)[-*] "#, with: "$1• ", options: .regularExpression)
        return (try? AttributedString(markdown: source, options: options)) ?? AttributedString(text)
    }
}

// MARK: - Account states

private struct AccountCard: View {
    @ObservedObject var claude: ClaudeService
    @Environment(\.islandTheme) private var theme

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                Circle().fill(ClaudeView.tint.opacity(0.14))
                if claude.account == .signingIn || claude.account == .checking || claude.account == .unknown {
                    SpinningArc()
                        .padding(3)
                        .transition(.opacity)
                }
                ClaudeMark(thinking: claude.account == .signingIn, size: 24)
            }
            .frame(width: 58, height: 58)

            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.system(size: 14, weight: .semibold))
                    .contentTransition(.opacity)
                Text(message)
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                    .contentTransition(.opacity)
                buttons
                    .padding(.top, 2)
            }
            .frame(maxWidth: 390, alignment: .leading)
        }
    }

    private var title: String {
        switch claude.account {
        case .unknown, .checking: "Connexion à Claude…"
        case .notInstalled: "Installez Claude Code pour commencer"
        case .signedOut: "Connectez votre compte Claude"
        case .signingIn: "Terminez la connexion dans votre navigateur"
        case .failed: "Claude est injoignable"
        case .ready: ""
        }
    }

    private var message: String {
        switch claude.account {
        case .unknown, .checking: "Vérification de votre compte sur ce Mac."
        case .notInstalled: "Cet onglet passe par l'outil Claude Code et votre compte Claude, sans clé API. Installez-le, puis revenez ici."
        case .signedOut: "Vos questions utiliseront votre abonnement Claude. Islet ne stocke ni identifiants ni conversations."
        case .signingIn: "Une page claude.ai s'est ouverte : validez l'accès, puis revenez ici. Islet détecte la connexion tout seul."
        case .failed(let message): message
        case .ready: ""
        }
    }

    @ViewBuilder
    private var buttons: some View {
        HStack(spacing: 8) {
            switch claude.account {
            case .notInstalled:
                Button("Instructions d'installation") { NSWorkspace.shared.open(ClaudeService.installPage) }
                    .buttonStyle(AccentPillStyle())
                Button("Vérifier à nouveau") { claude.refreshStatus(force: true) }
                    .buttonStyle(PillButtonStyle())
            case .signedOut:
                Button {
                    claude.signIn()
                } label: {
                    Label("Se connecter avec Claude", systemImage: "person.crop.circle.badge.checkmark")
                }
                .buttonStyle(AccentPillStyle())
            case .signingIn:
                if claude.loginURL != nil {
                    Button("Rouvrir la page") { claude.openLoginPage() }
                        .buttonStyle(PillButtonStyle())
                        .transition(.scale(scale: 0.8).combined(with: .opacity))
                }
                Button("Annuler") { claude.cancelSignIn() }
                    .buttonStyle(PillButtonStyle())
            case .failed:
                Button("Réessayer") { claude.refreshStatus(force: true) }
                    .buttonStyle(PillButtonStyle())
            default:
                EmptyView()
            }
        }
        .animation(ClaudeView.spring, value: claude.loginURL)
    }
}

// MARK: - Pieces

/// Claude's mark: a sparkle that pulses while Claude is working, and stays still otherwise
/// (no animation runs while idle).
private struct ClaudeMark: View {
    var thinking: Bool
    var size: CGFloat

    var body: some View {
        Image(systemName: "sparkle")
            .font(.system(size: size, weight: .semibold))
            .foregroundStyle(ClaudeView.tint)
            .symbolEffect(.pulse, options: .repeating, isActive: thinking)
            .symbolEffect(.bounce, value: thinking)
    }
}

/// Three dots rising one after the other while the answer is on its way.
private struct ThinkingDots: View {
    @State private var phase = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3) { index in
                Circle()
                    .fill(.primary.opacity(0.45))
                    .frame(width: 5, height: 5)
                    .offset(y: phase ? -3 : 2)
                    .opacity(phase ? 1 : 0.4)
                    .animation(.easeInOut(duration: 0.45).repeatForever(autoreverses: true).delay(Double(index) * 0.15),
                               value: phase)
            }
        }
        .onAppear { phase = true }
    }
}

/// Indeterminate ring around the mark while signing in.
private struct SpinningArc: View {
    @State private var spinning = false

    var body: some View {
        Circle()
            .trim(from: 0, to: 0.28)
            .stroke(ClaudeView.tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
            .rotationEffect(.degrees(spinning ? 360 : 0))
            .animation(.linear(duration: 1).repeatForever(autoreverses: false), value: spinning)
            .onAppear { spinning = true }
    }
}

private struct ComposerButton: View {
    var symbol: String
    var tint: Color
    var enabled: Bool
    var help: String
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(enabled ? Color.white : Color.primary.opacity(0.35))
                .frame(width: 36, height: 36)
                .background(Circle().fill(enabled ? tint : Color.primary.opacity(0.08)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!enabled)
        .animation(.easeOut(duration: 0.18), value: enabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct MiniButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 10, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 22, height: 20)
                .foregroundStyle(.primary.opacity(hovering ? 0.85 : 0.45))
                .background(RoundedRectangle(cornerRadius: 6).fill(.primary.opacity(hovering ? 0.08 : 0)))
                .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct AccentPillStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 11, weight: .semibold))
            .padding(.horizontal, 11)
            .frame(height: 24)
            .foregroundStyle(.white)
            .background(Capsule().fill(ClaudeView.tint))
            .scaleEffect(configuration.isPressed ? 0.93 : 1)
            .animation(.spring(response: 0.22, dampingFraction: 0.6), value: configuration.isPressed)
    }
}
