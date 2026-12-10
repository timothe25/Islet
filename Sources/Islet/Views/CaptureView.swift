import SwiftUI

// MARK: - "Capture" tab

/// Every macOS capture, one click away: screenshots (screen, window, zone) and
/// recordings (screen, zone), with a few options and the latest capture ready to drag.
struct CaptureView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var capture: ScreenCaptureService
    @ObservedObject var shelf: ShelfStore

    var body: some View {
        HStack(alignment: .top, spacing: 14) {
            ZStack(alignment: .topLeading) {
                if case .recording(let started) = capture.state {
                    RecordingPanel(started: started) { capture.stopRecording() }
                        .transition(.islandContent(anchor: .leading))
                } else {
                    launcher
                        .transition(.islandContent(anchor: .leading))
                }
            }
            .frame(maxHeight: .infinity, alignment: .topLeading)
            .animation(.spring(response: 0.4, dampingFraction: 0.84), value: capture.isRecording)

            Rectangle()
                .fill(.primary.opacity(0.08))
                .frame(width: 1)
                .padding(.vertical, 4)

            LatestCapture(capture: capture, shelf: shelf)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
        }
        .onAppear { capture.refreshPermission() }
    }

    private var launcher: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 10) {
                group("Photo", [.screen, .window, .selection])
                Rectangle()
                    .fill(.primary.opacity(0.08))
                    .frame(width: 1, height: 54)
                    .padding(.top, 21)
                group("Vidéo", [.recordScreen, .recordSelection])
            }
            if capture.hasPermission {
                CaptureOptions(capture: capture)
            } else {
                PermissionRow { capture.requestPermission() }
            }
            Text(hint)
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary.opacity(0.38))
                .lineLimit(1)
                .contentTransition(.opacity)
                .animation(.easeInOut(duration: 0.2), value: hint)
        }
    }

    private var hint: String {
        var parts: [String] = []
        if capture.delay > 0 { parts.append("Départ après \(capture.delay) s") }
        parts.append(capture.toClipboard ? "Photos copiées dans le presse-papiers"
                                         : "Enregistré dans « \(ScreenCaptureService.saveDirectoryName) »")
        parts.append("Clic sur l’encoche pour arrêter")
        return parts.joined(separator: " · ")
    }

    private func group(_ title: String, _ modes: [ScreenCaptureService.Mode]) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title.uppercased())
                .font(.system(size: 9, weight: .bold))
                .kerning(0.6)
                .foregroundStyle(.primary.opacity(0.4))
                .padding(.leading, 2)
            HStack(spacing: 6) {
                ForEach(modes) { mode in
                    CaptureModeTile(mode: mode) { vm.startCapture(mode) }
                }
            }
        }
    }
}

/// One capture mode: a glass tile whose symbol hops on hover and that sinks when pressed.
private struct CaptureModeTile: View {
    var mode: ScreenCaptureService.Mode
    var action: () -> Void

    @State private var hovering = false
    @State private var hops = 0
    @Environment(\.islandTheme) private var theme

    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: mode.symbol)
                    .font(.system(size: 19, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .foregroundStyle(mode.isVideo && hovering ? AnyShapeStyle(Color.red) : AnyShapeStyle(.primary))
                    .symbolEffect(.bounce.up, value: hops)
                    .frame(height: 24)
                Text(mode.title)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(.primary.opacity(hovering ? 0.95 : 0.7))
            }
            .frame(width: 62, height: 62)
            .background(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(.primary.opacity(hovering ? 0.12 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .strokeBorder(.primary.opacity(hovering ? 0.16 : 0.06), lineWidth: 0.75)
            )
            .overlay(alignment: .topTrailing) {
                if mode.isVideo {
                    Circle().fill(.red).frame(width: 5, height: 5).padding(7)
                }
            }
            .scaleEffect(hovering ? 1.04 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.9))
        .onHover { inside in
            hovering = inside
            if inside { hops += 1 }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: hovering)
        .help(mode.help)
        .accessibilityLabel(mode.help)
    }
}

/// Delay, clipboard, cursor, microphone, clicks.
private struct CaptureOptions: View {
    @ObservedObject var capture: ScreenCaptureService

    var body: some View {
        HStack(spacing: 5) {
            OptionChip(symbol: "timer", title: capture.delay == 0 ? "Délai" : "\(capture.delay) s",
                       on: capture.delay > 0, help: "Délai avant la capture (clic pour changer)") {
                let delays = ScreenCaptureService.delays
                let index = delays.firstIndex(of: capture.delay) ?? 0
                capture.delay = delays[(index + 1) % delays.count]
            }
            OptionChip(symbol: "doc.on.clipboard", title: "Copier", on: capture.toClipboard,
                       help: "Copier les captures d'écran dans le presse-papiers au lieu de les enregistrer") {
                capture.toClipboard.toggle()
            }
            OptionChip(symbol: "cursorarrow", title: "Curseur", on: capture.showCursor,
                       help: "Inclure le pointeur dans les captures d'écran") {
                capture.showCursor.toggle()
            }
            OptionChip(symbol: capture.microphone ? "mic.fill" : "mic.slash", title: "Micro", on: capture.microphone,
                       help: "Enregistrer le son du micro avec les vidéos") {
                capture.microphone.toggle()
            }
            OptionChip(symbol: "cursorarrow.click.2", title: "Clics", on: capture.showClicks,
                       help: "Montrer les clics dans les vidéos") {
                capture.showClicks.toggle()
            }
        }
    }
}

private struct OptionChip: View {
    var symbol: String
    var title: String
    var on: Bool
    var help: String
    var action: () -> Void

    @Environment(\.islandTheme) private var theme
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) { action() }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 9.5, weight: .bold))
                    .contentTransition(.symbolEffect(.replace))
                Text(title)
                    .font(.system(size: 10.5, weight: .semibold).monospacedDigit())
                    .contentTransition(.numericText())
                    .fixedSize()
            }
            .padding(.horizontal, 8)
            .frame(height: 22)
            .foregroundStyle(on ? AnyShapeStyle(theme.onAccent) : AnyShapeStyle(.primary.opacity(0.75)))
            .background(Capsule().fill(on ? AnyShapeStyle(theme.uiAccent) : AnyShapeStyle(.primary.opacity(0.08))))
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.92))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityValue(on ? "activé" : "désactivé")
    }
}

private struct PermissionRow: View {
    var request: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.lock.fill")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.orange)
            Text("Autorisez Islet dans Enregistrement de l'écran")
                .font(.system(size: 10.5, weight: .medium))
                .foregroundStyle(.primary.opacity(0.75))
                .lineLimit(1)
            Button("Autoriser", action: request)
                .buttonStyle(PillButtonStyle())
        }
        .frame(height: 22)
    }
}

/// Shown in place of the modes while a recording runs.
private struct RecordingPanel: View {
    var started: Date
    var stop: () -> Void

    var body: some View {
        HStack(spacing: 18) {
            ZStack {
                PulsingHalo(color: .red, size: 54)
                Circle().fill(.red).frame(width: 22, height: 22)
            }
            .frame(width: 64, height: 64)
            VStack(alignment: .leading, spacing: 6) {
                Text("Enregistrement en cours")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.6))
                RecordingClock(started: started, size: 28, tint: .primary)
                Button(action: stop) {
                    Label("Arrêter", systemImage: "stop.fill")
                        .font(.system(size: 11.5, weight: .semibold))
                        .padding(.horizontal, 14)
                        .frame(height: 26)
                        .foregroundStyle(.white)
                        .background(Capsule().fill(.red))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.92))
                .keyboardShortcut(.escape, modifiers: [])
            }
        }
        .frame(width: 360, alignment: .leading)
        .padding(.top, 8)
    }
}

/// The most recent capture: drag it anywhere, or act on it.
private struct LatestCapture: View {
    @ObservedObject var capture: ScreenCaptureService
    @ObservedObject var shelf: ShelfStore

    var body: some View {
        if let shot = capture.lastCapture {
            VStack(spacing: 8) {
                CaptureThumbnail(capture: shot, height: 86, maxWidth: 196)
                    .id(shot.id)
                    .transition(.asymmetric(insertion: .scale(scale: 0.7).combined(with: .opacity),
                                            removal: .opacity))
                HStack(spacing: 2) {
                    IslandIconButton(symbol: "doc.on.doc", size: 11.5, frame: 26, help: "Copier") { capture.copy(shot) }
                    if shot.url != nil {
                        IslandIconButton(symbol: shot.isVideo ? "play.fill" : "eye", size: 11.5, frame: 26,
                                         help: shot.isVideo ? "Lire" : "Ouvrir") { capture.open(shot) }
                        IslandIconButton(symbol: "folder", size: 11.5, frame: 26, help: "Afficher dans le Finder") {
                            capture.reveal(shot)
                        }
                        IslandIconButton(symbol: "tray.and.arrow.down", size: 11.5, frame: 26, help: "Mettre sur l'étagère") {
                            if let url = shot.url { withAnimation(.snappy) { _ = shelf.add([url]) } }
                        }
                        IslandIconButton(symbol: "trash", size: 11.5, frame: 26, help: "Placer dans la corbeille") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { capture.trash(shot) }
                        }
                    } else {
                        IslandIconButton(symbol: "xmark", size: 11.5, frame: 26, help: "Oublier") {
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { capture.forget(shot) }
                        }
                    }
                }
                .foregroundStyle(.primary)
            }
            .frame(maxWidth: .infinity)
            .animation(.spring(response: 0.42, dampingFraction: 0.78), value: shot.id)
        } else {
            VStack(spacing: 6) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 22, weight: .medium))
                    .foregroundStyle(.primary.opacity(0.35))
                Text("Aucune capture")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.6))
                Text("Enregistrées dans « \(ScreenCaptureService.saveDirectoryName) »")
                    .font(.system(size: 10))
                    .foregroundStyle(.primary.opacity(0.4))
                    .multilineTextAlignment(.center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }
}

/// A capture's preview, draggable to any app (as the file, or the image for clipboard
/// captures). Double-click opens it.
struct CaptureThumbnail: View {
    var capture: ScreenCaptureService.Capture
    var height: CGFloat
    var maxWidth: CGFloat
    var cornerRadius: CGFloat = 10

    var body: some View {
        let width = min(height * capture.aspect, maxWidth)
        ZStack {
            if let image = capture.thumbnail {
                Image(nsImage: image)
                    .resizable()
                    .interpolation(.high)
                    .aspectRatio(contentMode: .fill)
            } else {
                Color.primary.opacity(0.1)
            }
            if capture.isVideo {
                Image(systemName: "play.fill")
                    .font(.system(size: height * 0.18, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(height * 0.12)
                    .background(Circle().fill(.black.opacity(0.45)))
            }
        }
        .frame(width: width, height: height)
        .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(.white.opacity(0.22), lineWidth: 0.75)
        )
        .shadow(color: .black.opacity(0.35), radius: 6, y: 3)
        .contentShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        .onTapGesture(count: 2) {
            if let url = capture.url { NSWorkspace.shared.open(url) }
        }
        .onDrag {
            if let url = capture.url { return NSItemProvider(contentsOf: url) ?? NSItemProvider() }
            if let image = capture.thumbnail { return NSItemProvider(object: image) }
            return NSItemProvider()
        }
        .help(capture.url?.lastPathComponent ?? "Glissez l'image vers une app")
    }
}

// MARK: - Closed island pieces

/// The capture drops into the notch: the thumbnail falls in from above, big and blurred,
/// with a shutter flash, then title and location slide in beside it.
struct CaptureLandedCard: View {
    var capture: ScreenCaptureService.Capture
    var directory: String
    @State private var landed = false
    @State private var flash = true

    var body: some View {
        HStack(spacing: 12) {
            CaptureThumbnail(capture: capture, height: 44, maxWidth: 78, cornerRadius: 8)
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(.white)
                        .opacity(flash ? 0.9 : 0)
                        .allowsHitTesting(false)
                )
                .scaleEffect(landed ? 1 : 1.9, anchor: .top)
                .offset(y: landed ? 0 : -26)
                .blur(radius: landed ? 0 : 10)
                .opacity(landed ? 1 : 0)
                .animation(.spring(response: 0.5, dampingFraction: 0.72), value: landed)
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white)
                    .offset(x: landed ? 0 : 12)
                    .blur(radius: landed ? 0 : 5)
                    .opacity(landed ? 1 : 0)
                    .animation(.spring(response: 0.48, dampingFraction: 0.82).delay(0.16), value: landed)
                Text(subtitle)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(.white.opacity(0.55))
                    .offset(x: landed ? 0 : 12)
                    .blur(radius: landed ? 0 : 5)
                    .opacity(landed ? 1 : 0)
                    .animation(.spring(response: 0.48, dampingFraction: 0.82).delay(0.26), value: landed)
            }
            .lineLimit(1)
            .truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 16)
        .onAppear {
            landed = true
            withAnimation(.easeOut(duration: 0.45).delay(0.12)) { flash = false }
        }
    }

    private var title: String {
        if capture.isVideo { return "Enregistrement terminé" }
        return capture.url == nil ? "Copiée" : "Capture enregistrée"
    }

    private var subtitle: String {
        if capture.url == nil { return "Dans le presse-papiers" }
        if let duration = capture.duration, capture.isVideo {
            return "\(TimerService.format(duration)) · \(directory)"
        }
        return "Dans « \(directory) »"
    }
}

/// Red recording light with a soft halo; turns into a stop button while hovered.
struct RecordingDot: View {
    var stop: Bool

    var body: some View {
        ZStack {
            if stop {
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .fill(.red)
                    .frame(width: 10, height: 10)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            } else {
                PulsingHalo(color: .red, size: 18)
                Circle()
                    .fill(.red)
                    .frame(width: 9, height: 9)
                    .transition(.scale(scale: 0.4).combined(with: .opacity))
            }
        }
        .frame(width: 18, height: 18)
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: stop)
        .help("Arrêter l'enregistrement")
    }
}

/// Elapsed recording time; digits roll as they change.
struct RecordingClock: View {
    var started: Date
    var size: CGFloat = 12
    var tint: Color = .red

    var body: some View {
        TimelineView(.periodic(from: started, by: 1)) { context in
            let elapsed = max(0, context.date.timeIntervalSince(started))
            Text(TimerService.format(elapsed))
                .font(.system(size: size, weight: .semibold).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText())
                .animation(.smooth(duration: 0.3), value: Int(elapsed))
        }
    }
}

/// Countdown before a capture: the digit rolls and a ring empties over each second.
struct CountdownDigits: View {
    var remaining: Int
    var tint: Color

    var body: some View {
        ZStack {
            Circle().stroke(tint.opacity(0.22), lineWidth: 2)
            SecondRing(tint: tint).id(remaining)
            Text("\(remaining)")
                .font(.system(size: 10.5, weight: .bold, design: .rounded).monospacedDigit())
                .foregroundStyle(tint)
                .contentTransition(.numericText(countsDown: true))
                .animation(.spring(response: 0.3, dampingFraction: 0.7), value: remaining)
        }
        .frame(width: 19, height: 19)
    }

    private struct SecondRing: View {
        var tint: Color
        @State private var progress: CGFloat = 1

        var body: some View {
            Circle()
                .trim(from: 0, to: progress)
                .stroke(tint, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                .rotationEffect(.degrees(-90))
                .onAppear { withAnimation(.linear(duration: 1)) { progress = 0 } }
        }
    }
}

/// A slow, soft pulse around a light.
struct PulsingHalo: View {
    var color: Color
    var size: CGFloat
    @State private var on = false

    var body: some View {
        Circle()
            .fill(color.opacity(0.35))
            .frame(width: size, height: size)
            .scaleEffect(on ? 1 : 0.45)
            .opacity(on ? 0 : 0.9)
            .onAppear {
                withAnimation(.easeOut(duration: 1.3).repeatForever(autoreverses: false)) { on = true }
            }
    }
}
