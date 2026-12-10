import SwiftUI

/// The "Notifications" tab: a carousel of Liquid Glass cards. "Répondre" morphs the
/// card into an inline composer (the glass itself morphs on macOS 26).
struct NotificationsView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var notifications: NotificationService

    @Namespace private var glass
    @State private var replyingTo: NotificationService.Item.ID?
    @State private var draft = ""
    @State private var feedback: Feedback?
    @State private var sending = false
    @FocusState private var fieldFocused: Bool
    @Environment(\.islandTheme) private var theme

    private enum Feedback: Equatable {
        case sent, copied, failed

        var text: String {
            switch self {
            case .sent: "Envoyé"
            case .copied: "Copié, collez-le dans l'app"
            case .failed: "Impossible d'envoyer"
            }
        }
        var symbol: String {
            switch self {
            case .sent: "checkmark.circle.fill"
            case .copied: "doc.on.clipboard.fill"
            case .failed: "exclamationmark.triangle.fill"
            }
        }
        var tint: Color {
            switch self {
            case .sent: .green
            case .copied: .blue
            case .failed: .orange
            }
        }
    }

    private static let spring = Animation.spring(response: 0.42, dampingFraction: 0.82)

    var body: some View {
        Group {
            if !notifications.isTrusted {
                permissionState
                    .transition(.islandContent(anchor: .center))
            } else if let id = replyingTo, let item = notifications.items.first(where: { $0.id == id }) {
                composer(for: item)
                    .transition(.opacity)
            } else if notifications.items.isEmpty {
                emptyState
                    .transition(.islandContent(anchor: .center))
            } else {
                list
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onChange(of: vm.isComposing) { _, composing in
            // Island closed / clicked away while typing: leave the composer.
            if !composing && replyingTo != nil && !sending { withAnimation(Self.spring) { replyingTo = nil } }
        }
    }

    // MARK: - List

    private var list: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                Text("Notifications")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(notifications.items.count)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.6))
                    .contentTransition(.numericText())
                    .padding(.horizontal, 6)
                    .frame(height: 16)
                    .background(Capsule().fill(.primary.opacity(0.12)))
                Spacer()
                Button("Tout effacer") {
                    withAnimation(Self.spring) { notifications.clear() }
                }
                .buttonStyle(PillButtonStyle())
            }
            .frame(height: 22)

            HorizontalScroll {
                IslandGlassGroup(spacing: 10) {
                    HStack(spacing: 10) {
                        ForEach(notifications.items) { item in
                            NotificationCard(item: item, icon: notifications.icon(for: item.bundleID), glass: glass,
                                             onReply: { startReply(item) },
                                             onOpen: { notifications.open(item); vm.close() },
                                             onDismiss: { withAnimation(Self.spring) { notifications.remove(item) } })
                                .transition(.scale(scale: 0.85, anchor: .leading).combined(with: .opacity))
                        }
                    }
                    .padding(.vertical, 2)
                    .animation(Self.spring, value: notifications.items.map(\.id))
                }
            }
        }
    }

    // MARK: - Composer

    private func composer(for item: NotificationService.Item) -> some View {
        IslandGlassGroup(spacing: 12) {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .top, spacing: 10) {
                    AppIconView(icon: notifications.icon(for: item.bundleID), size: 30)
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            Text(item.title)
                                .font(.system(size: 13, weight: .semibold))
                                .lineLimit(1)
                            Text(item.appName)
                                .font(.system(size: 10, weight: .medium))
                                .foregroundStyle(.primary.opacity(0.45))
                        }
                        Text(item.body.isEmpty ? item.subtitle : item.body)
                            .font(.system(size: 11.5))
                            .foregroundStyle(.primary.opacity(0.7))
                            .lineLimit(2)
                    }
                    Spacer(minLength: 8)
                    IslandIconButton(symbol: "xmark", size: 11, frame: 26, help: "Annuler") { cancelReply() }
                        .islandGlass(Circle())
                }
                .padding(12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .islandGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
                .islandGlassID("card-\(item.id)", in: glass)

                HStack(spacing: 8) {
                    ZStack(alignment: .leading) {
                        if let feedback {
                            Label(feedback.text, systemImage: feedback.symbol)
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(feedback.tint)
                                .symbolEffect(.bounce, value: feedback)
                                .transition(.islandContent(anchor: .leading))
                        } else {
                            TextField("Répondre à \(item.title)…", text: $draft)
                                .textFieldStyle(.plain)
                                .font(.system(size: 12.5))
                                .focused($fieldFocused)
                                .onSubmit(send)
                                .onExitCommand(perform: cancelReply)
                                .disabled(sending)
                                .transition(.opacity)
                        }
                    }
                    .padding(.horizontal, 14)
                    .frame(height: 36)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .islandGlass(Capsule(), interactive: false)
                    .islandGlassID("field", in: glass)

                    SendButton(enabled: !draft.trimmingCharacters(in: .whitespaces).isEmpty && !sending,
                               sending: sending, action: send)
                        .islandGlassID("send", in: glass)
                }
            }
        }
    }

    private func startReply(_ item: NotificationService.Item) {
        draft = ""
        feedback = nil
        vm.beginComposing()
        withAnimation(Self.spring) { replyingTo = item.id }
        // Focus once the panel has become key.
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(120))
            fieldFocused = true
        }
    }

    private func cancelReply() {
        fieldFocused = false
        withAnimation(Self.spring) { replyingTo = nil }
        vm.endComposing()
    }

    private func send() {
        guard let id = replyingTo, let item = notifications.items.first(where: { $0.id == id }),
              !draft.trimmingCharacters(in: .whitespaces).isEmpty, !sending else { return }
        sending = true
        let text = draft
        Task { @MainActor in
            let result = await notifications.reply(to: item, text: text)
            withAnimation(Self.spring) {
                feedback = switch result {
                case .sent: .sent
                case .copiedAndOpened: .copied
                case .failed: .failed
                }
            }
            try? await Task.sleep(for: .milliseconds(result == .sent ? 900 : 1600))
            sending = false
            if result == .sent { notifications.remove(item) }
            fieldFocused = false
            withAnimation(Self.spring) {
                replyingTo = nil
                feedback = nil
            }
            vm.endComposing()
        }
    }

    // MARK: - Empty / permission states

    private var emptyState: some View {
        HStack(spacing: 16) {
            GlassSymbol(symbol: "bell.badge", tint: .primary)
            VStack(alignment: .leading, spacing: 4) {
                Text("Aucune notification pour l'instant")
                    .font(.system(size: 13, weight: .semibold))
                Text("Elles s'afficheront ici dès leur arrivée. Pour pouvoir répondre plus tard, choisissez le style « Alertes » pour l'app dans Réglages Système › Notifications.")
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.5))
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: 380, alignment: .leading)
        }
    }

    private var permissionState: some View {
        HStack(spacing: 16) {
            GlassSymbol(symbol: "bell.and.waves.left.and.right.fill", tint: theme.uiAccent)
            VStack(alignment: .leading, spacing: 6) {
                Text("Vos notifications, dans l'encoche")
                    .font(.system(size: 13, weight: .semibold))
                Text("Islet lit les bannières de macOS grâce à l'Accessibilité, pour les afficher et y répondre. Rien n'est enregistré ni envoyé.")
                    .font(.system(size: 11))
                    .foregroundStyle(.primary.opacity(0.55))
                    .fixedSize(horizontal: false, vertical: true)
                Button("Autoriser l'accès") { notifications.requestAccess() }
                    .buttonStyle(PillButtonStyle())
            }
            .frame(maxWidth: 400, alignment: .leading)
        }
    }
}

#if DEBUG
extension NotificationsView {
    /// Snapshot helper: the card row without its ScrollView (which ImageRenderer can't draw).
    static func debugCards(_ service: NotificationService) -> some View {
        DebugCards(service: service)
    }
}

private struct DebugCards: View {
    var service: NotificationService
    @Namespace private var glass

    var body: some View {
        HStack(spacing: 10) {
            ForEach(service.items) { item in
                NotificationCard(item: item, icon: service.icon(for: item.bundleID), glass: glass,
                                 onReply: {}, onOpen: {}, onDismiss: {})
            }
        }
        .padding(20)
        .background(.black)
        .environment(\.colorScheme, .dark)
    }
}
#endif

// MARK: - Card

private struct NotificationCard: View {
    var item: NotificationService.Item
    var icon: NSImage?
    var glass: Namespace.ID
    var onReply: () -> Void
    var onOpen: () -> Void
    var onDismiss: () -> Void

    @State private var hovering = false

    private var canReply: Bool { item.canReply || item.bundleID == "com.apple.MobileSMS" }

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                AppIconView(icon: icon, size: 16)
                Text(item.appName)
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.55))
                    .lineLimit(1)
                Spacer(minLength: 4)
                if hovering {
                    Button(action: onDismiss) {
                        Image(systemName: "xmark")
                            .font(.system(size: 8, weight: .bold))
                            .frame(width: 16, height: 16)
                            .background(Circle().fill(.primary.opacity(0.14)))
                    }
                    .buttonStyle(PressScaleButtonStyle())
                    .help("Retirer")
                    .transition(.scale.combined(with: .opacity))
                } else {
                    Text(item.date, format: .relative(presentation: .named, unitsStyle: .abbreviated))
                        .font(.system(size: 9.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.38))
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            .frame(height: 16)

            Text(item.title)
                .font(.system(size: 12.5, weight: .semibold))
                .lineLimit(1)
            Text([item.subtitle, item.body].filter { !$0.isEmpty }.joined(separator: "\n"))
                .font(.system(size: 11))
                .foregroundStyle(.primary.opacity(0.68))
                .lineLimit(2)
                .frame(maxHeight: .infinity, alignment: .top)

            HStack(spacing: 6) {
                if canReply {
                    CardAction(title: "Répondre", symbol: "arrowshape.turn.up.left.fill", prominent: true, action: onReply)
                }
                CardAction(title: "Ouvrir", symbol: "arrow.up.forward.app.fill", prominent: false, action: onOpen)
            }
        }
        .padding(11)
        .frame(width: 228, height: 118, alignment: .topLeading)
        .islandGlass(RoundedRectangle(cornerRadius: 20, style: .continuous), interactive: false)
        .islandGlassID("card-\(item.id)", in: glass)
        .scaleEffect(hovering ? 1.015 : 1)
        .contentShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
        // Clicking the card opens the notification (its buttons keep their own action).
        .onTapGesture(perform: onOpen)
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.3, dampingFraction: 0.75), value: hovering)
        .contextMenu {
            if canReply { Button("Répondre", action: onReply) }
            Button("Ouvrir", action: onOpen)
            Button("Retirer", role: .destructive, action: onDismiss)
        }
    }
}

private struct CardAction: View {
    var title: String
    var symbol: String
    var prominent: Bool
    var action: () -> Void
    @Environment(\.islandTheme) private var theme

    var body: some View {
        Button(action: action) {
            Label(title, systemImage: symbol)
                .labelStyle(.titleAndIcon)
                .font(.system(size: 10.5, weight: .semibold))
                .padding(.horizontal, 9)
                .frame(height: 22)
                .foregroundStyle(prominent ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary.opacity(0.8)))
                .background(Capsule().fill(prominent ? theme.uiAccent.opacity(0.85) : .primary.opacity(0.1)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.92))
    }
}

private struct SendButton: View {
    var enabled: Bool
    var sending: Bool
    var action: () -> Void
    @Environment(\.islandTheme) private var theme

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(enabled ? theme.uiAccent : .primary.opacity(0.12))
                if sending {
                    ProgressView().controlSize(.small).tint(theme.onAccent)
                        .transition(.scale.combined(with: .opacity))
                } else {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(enabled ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary.opacity(0.4)))
                        .transition(.scale.combined(with: .opacity))
                }
            }
            .frame(width: 36, height: 36)
            .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle())
        .disabled(!enabled)
        .islandGlass(Circle())
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: enabled)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: sending)
        .help("Envoyer")
        .accessibilityLabel("Envoyer")
    }
}

private struct GlassSymbol: View {
    var symbol: String
    var tint: Color

    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 22, weight: .semibold))
            .foregroundStyle(tint.opacity(0.9))
            .symbolEffect(.bounce, options: .nonRepeating, value: symbol)
            .frame(width: 58, height: 58)
            .islandGlass(Circle(), interactive: false)
    }
}

struct AppIconView: View {
    var icon: NSImage?
    var size: CGFloat

    var body: some View {
        Group {
            if let icon {
                Image(nsImage: icon).resizable().interpolation(.high)
            } else {
                Image(systemName: "app.badge.fill")
                    .resizable()
                    .scaledToFit()
                    .foregroundStyle(.primary.opacity(0.6))
                    .padding(size * 0.12)
            }
        }
        .frame(width: size, height: size)
    }
}
