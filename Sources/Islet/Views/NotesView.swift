import SwiftUI

// MARK: - "Notes" tab

/// Quick notes and sketches: a list on the left, the note on the right. The island grows
/// taller on this tab to give the page some room.
struct NotesView: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var store: NotesStore

    static let spring = Animation.spring(response: 0.4, dampingFraction: 0.84)

    var body: some View {
        ZStack {
            if store.notes.isEmpty {
                NotesEmptyState(store: store, shortcut: QuickNoteShortcut.current)
                    .transition(.islandContent(anchor: .center))
            } else {
                HStack(alignment: .top, spacing: 12) {
                    NotesSidebar(store: store)
                        .frame(width: 150)
                    Rectangle()
                        .fill(.primary.opacity(0.08))
                        .frame(width: 1)
                        .padding(.vertical, 4)
                    editor
                }
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(Self.spring, value: store.notes.isEmpty)
        .overlay(alignment: .bottomLeading) {
            if store.recentlyDeleted != nil {
                UndoDeleteToast { withAnimation(Self.spring) { store.restoreDeleted() } }
                    .padding(.bottom, 2)
                    .transition(.offset(y: 14).combined(with: .opacity).combined(with: .scale(scale: 0.9, anchor: .bottom)))
            }
        }
        .animation(.spring(response: 0.36, dampingFraction: 0.8), value: store.recentlyDeleted?.id)
        .onDisappear { vm.endComposing() }
    }

    private var editor: some View {
        ZStack {
            if let note = store.selected {
                NoteEditor(vm: vm, store: store, note: note)
                    .id(note.id)
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.22).delay(0.04)),
                                            removal: .opacity.animation(.easeOut(duration: 0.1))))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Sidebar

private struct NotesSidebar: View {
    @ObservedObject var store: NotesStore
    @Namespace private var selection

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text("Notes")
                    .font(.system(size: 13, weight: .semibold))
                Text("\(store.notes.count)")
                    .font(.system(size: 10, weight: .bold).monospacedDigit())
                    .foregroundStyle(.primary.opacity(0.55))
                    .contentTransition(.numericText())
                    .padding(.horizontal, 5)
                    .frame(minWidth: 16, minHeight: 16)
                    .background(Capsule().fill(.primary.opacity(0.08)))
                Spacer(minLength: 0)
                NewNoteButton(symbol: "square.and.pencil", help: "Nouvelle note") {
                    withAnimation(NotesView.spring) { _ = store.create(.text) }
                }
                NewNoteButton(symbol: "scribble.variable", help: "Nouveau croquis") {
                    withAnimation(NotesView.spring) { _ = store.create(.sketch) }
                }
            }
            .frame(height: 22)

            VerticalScroll {
                LazyVStack(spacing: 2) {
                    ForEach(store.notes) { note in
                        NoteRow(note: note, selected: note.id == store.selectedID, selection: selection) {
                            withAnimation(NotesView.spring) { store.select(note.id) }
                        } delete: {
                            withAnimation(NotesView.spring) { store.delete(note.id) }
                        }
                        .transition(.asymmetric(insertion: .offset(y: -10).combined(with: .opacity).combined(with: .scale(scale: 0.94, anchor: .top)),
                                                removal: .opacity.combined(with: .scale(scale: 0.9, anchor: .leading))))
                    }
                }
                .padding(.bottom, 30)
            }
            .mask(
                LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.86),
                                       .init(color: .black.opacity(0), location: 1)],
                               startPoint: .top, endPoint: .bottom)
            )
            .animation(NotesView.spring, value: store.notes.map(\.id))
        }
    }
}

private struct NewNoteButton: View {
    var symbol: String
    var help: String
    var action: () -> Void
    @State private var hovering = false
    @State private var bounce = 0

    var body: some View {
        Button {
            bounce += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11.5, weight: .semibold))
                .symbolEffect(.bounce, value: bounce)
                .frame(width: 24, height: 22)
                .background(Capsule().fill(.primary.opacity(hovering ? 0.14 : 0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.88))
        .foregroundStyle(.primary)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .help(help)
        .accessibilityLabel(help)
    }
}

private struct NoteRow: View {
    var note: Note
    var selected: Bool
    var selection: Namespace.ID
    var select: () -> Void
    var delete: () -> Void
    @State private var hovering = false

    var body: some View {
        HStack(spacing: 8) {
            NoteIcon(note: note)
                .equatable()
                .frame(width: 30, height: 30)
            VStack(alignment: .leading, spacing: 1) {
                Text(note.title)
                    .font(.system(size: 11.5, weight: .semibold))
                    .foregroundStyle(.primary.opacity(note.isEmpty ? 0.45 : 0.95))
                HStack(spacing: 4) {
                    Text(NoteDate.short(note.modified))
                        .foregroundStyle(.primary.opacity(0.55))
                    if !note.preview.isEmpty {
                        Text(note.preview)
                            .foregroundStyle(.primary.opacity(0.38))
                    }
                }
                .font(.system(size: 10, weight: .medium))
            }
            .lineLimit(1)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 6)
        .padding(.vertical, 5)
        .background {
            if selected {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.primary.opacity(0.11))
                    .matchedGeometryEffect(id: "selection", in: selection)
            } else if hovering {
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(.primary.opacity(0.05))
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .onTapGesture(perform: select)
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.12), value: hovering)
        .onDrag { NoteExport.itemProvider(for: note) }
        .contextMenu {
            Button(note.kind == .sketch ? "Copier l'image" : "Copier le texte") { NoteExport.copy(note) }
                .disabled(note.isEmpty)
            Divider()
            Button("Supprimer", role: .destructive, action: delete)
        }
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(selected ? [.isSelected, .isButton] : .isButton)
    }
}

/// Sketch thumbnail, or a symbol for a text note. Equatable: the sidebar re-renders on
/// every keystroke, the thumbnails only when their drawing changes.
private struct NoteIcon: View, Equatable {
    var note: Note

    static func == (a: NoteIcon, b: NoteIcon) -> Bool {
        a.note.id == b.note.id && a.note.kind == b.note.kind && a.note.strokes.count == b.note.strokes.count
            && a.note.strokes.last?.id == b.note.strokes.last?.id && a.symbol == b.symbol
    }

    private var symbol: String {
        if note.text.contains(NoteText.unchecked) || note.text.contains(NoteText.checked) { return "checklist" }
        return "text.alignleft"
    }

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(.primary.opacity(0.07))
            if note.kind == .sketch {
                SketchThumbnail(strokes: note.strokes)
                    .padding(3)
            } else {
                Image(systemName: symbol)
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.55))
            }
        }
    }
}

/// The whole sketch, scaled to fit.
struct SketchThumbnail: View {
    var strokes: [InkStroke]
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if strokes.isEmpty {
            Image(systemName: "scribble")
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.4))
        } else {
            Canvas { context, size in
                let content = strokes.map(InkGeometry.bounds(of:)).reduce(CGRect.null) { $0.union($1) }
                guard content.width > 0, content.height > 0 else { return }
                let scale = min(size.width / content.width, size.height / content.height, 1)
                context.translateBy(x: (size.width - content.width * scale) / 2, y: (size.height - content.height * scale) / 2)
                context.scaleBy(x: scale, y: scale)
                context.translateBy(x: -content.minX, y: -content.minY)
                let dark = scheme == .dark
                context.withCGContext { InkGeometry.draw(strokes, in: $0, dark: dark) }
            }
        }
    }
}

// MARK: - Editor

private struct NoteEditor: View {
    @ObservedObject var vm: NotchViewModel
    @ObservedObject var store: NotesStore
    var note: Note

    @StateObject private var sketch = SketchController()
    @StateObject private var text = TextNoteController()
    @State private var copied = false
    @State private var showActions = false
    @Environment(\.islandTheme) private var theme

    var body: some View {
        VStack(spacing: 7) {
            header
                .frame(height: 24)
            surface
        }
    }

    // MARK: Header

    @ViewBuilder
    private var header: some View {
        HStack(spacing: 6) {
            ZStack(alignment: .leading) {
                if showActions {
                    actions
                        .transition(.asymmetric(insertion: .offset(x: 14).combined(with: .opacity),
                                                removal: .offset(x: 10).combined(with: .opacity)))
                } else if note.kind == .sketch {
                    SketchToolbar(store: store, controller: sketch)
                        .transition(.asymmetric(insertion: .offset(x: -14).combined(with: .opacity),
                                                removal: .offset(x: -10).combined(with: .opacity)))
                } else {
                    Text(NoteDate.long(note.modified))
                        .font(.system(size: 10.5, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.45))
                        .contentTransition(.opacity)
                        .lineLimit(1)
                        .transition(.opacity)
                }
            }
            Spacer(minLength: 4)
            if !showActions {
                Group {
                    if note.kind == .text {
                        SmallButton(symbol: "checklist", help: "Liste de cases à cocher") { text.toggleChecklist() }
                    }
                    SmallButton(symbol: copied ? "checkmark" : "doc.on.doc",
                                help: note.kind == .sketch ? "Copier l'image" : "Copier le texte",
                                tint: copied ? .green : nil) { copy() }
                        .disabled(note.isEmpty)
                }
                .transition(.scale(scale: 0.6).combined(with: .opacity))
            }
            // "More" opens its actions inside the island: a separate menu window would show
            // up behind it (the island lives in a window space above regular menus).
            SmallButton(symbol: showActions ? "xmark" : "ellipsis", help: showActions ? "Fermer" : "Plus") {
                withAnimation(Self.actionsSpring) { showActions.toggle() }
            }
        }
        .animation(Self.actionsSpring, value: showActions)
    }

    private static let actionsSpring = Animation.spring(response: 0.34, dampingFraction: 0.82)

    /// Actions shown in place of the toolbar by the "…" button.
    private var actions: some View {
        HStack(spacing: 6) {
            if note.kind == .sketch {
                ActionPill(symbol: "eraser", title: "Tout effacer") {
                    sketch.clear()
                    withAnimation(Self.actionsSpring) { showActions = false }
                }
                .disabled(sketch.isEmpty)
            }
            ActionPill(symbol: "doc.on.doc", title: note.kind == .sketch ? "Copier l'image" : "Copier le texte") {
                copy()
                withAnimation(Self.actionsSpring) { showActions = false }
            }
            .disabled(note.isEmpty)
            let id = note.id
            ActionPill(symbol: "trash", title: "Supprimer", tint: .red) {
                withAnimation(NotesView.spring) { store.delete(id) }
            }
        }
    }

    private func copy() {
        NoteExport.copy(note)
        withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { copied = true }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(1.4))
            withAnimation(.easeInOut(duration: 0.25)) { copied = false }
        }
    }

    // MARK: Page

    private var surface: some View {
        let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
        return ZStack(alignment: .topLeading) {
            shape.fill(.primary.opacity(0.045))
            switch note.kind {
            case .text:
                NoteTextEditor(
                    text: note.text, accent: theme.uiAccent, wantsFocus: store.wantsFocus, controller: text,
                    onChange: { store.updateText(note.id, $0) },
                    onFocus: { vm.beginComposing() },
                    onFocusConsumed: { store.focusConsumed() },
                    onEscape: { vm.close() }
                )
                .padding(2)
                if note.text.isEmpty {
                    Text("Titre de la note")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(.primary.opacity(0.25))
                        .padding(.leading, 13)
                        .padding(.top, 11)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            case .sketch:
                SketchCanvas(
                    strokes: note.strokes, mode: store.mode, shapeTool: store.shapeTool, color: store.color,
                    width: store.width, controller: sketch,
                    onChange: { store.updateStrokes(note.id, $0) },
                    onFocus: { vm.beginComposing() },
                    onEscape: { vm.close() }
                )
                .clipShape(shape)
                if note.strokes.isEmpty {
                    SketchHint()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .allowsHitTesting(false)
                        .transition(.opacity)
                }
            }
        }
        .overlay(shape.strokeBorder(.primary.opacity(0.07), lineWidth: 0.75).allowsHitTesting(false))
        .animation(.easeOut(duration: 0.2), value: note.isEmpty)
    }
}

private struct SketchHint: View {
    var body: some View {
        VStack(spacing: 4) {
            Image(systemName: "hand.draw")
                .font(.system(size: 18, weight: .medium))
            Text("Dessinez ici")
                .font(.system(size: 12, weight: .semibold))
            Text("Maintenez à la fin d'un trait pour le redresser")
                .font(.system(size: 10, weight: .medium))
                .foregroundStyle(.primary.opacity(0.6))
        }
        .foregroundStyle(.primary.opacity(0.35))
    }
}

// MARK: - Sketch toolbar

/// Tools, colours, thickness, undo / redo. Choosing "Formes" swaps the colours for the
/// shapes in place, then they come back once a shape is picked.
private struct SketchToolbar: View {
    @ObservedObject var store: NotesStore
    @ObservedObject var controller: SketchController
    @State private var choosingShape = false
    @Namespace private var tools

    private static let spring = Animation.spring(response: 0.34, dampingFraction: 0.8)

    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 1) {
                ForEach(SketchMode.allCases) { mode in
                    ToolButton(symbol: symbol(for: mode), help: mode.title, selected: store.mode == mode,
                               namespace: tools) {
                        select(mode)
                    }
                }
            }
            .padding(2)
            .background(Capsule().fill(.primary.opacity(0.07)))

            ZStack(alignment: .leading) {
                if choosingShape {
                    shapePicker
                        .transition(.asymmetric(insertion: .offset(x: -12).combined(with: .opacity),
                                                removal: .offset(x: -8).combined(with: .opacity)))
                } else {
                    colors
                        .transition(.asymmetric(insertion: .offset(x: 12).combined(with: .opacity),
                                                removal: .offset(x: 8).combined(with: .opacity)))
                }
            }
            .opacity(store.mode == .eraser && !choosingShape ? 0.35 : 1)
            .animation(.easeOut(duration: 0.15), value: store.mode == .eraser)

            Rectangle()
                .fill(.primary.opacity(0.1))
                .frame(width: 1, height: 14)
            SmallButton(symbol: "arrow.uturn.backward", help: "Annuler") { controller.undo() }
                .disabled(!controller.canUndo)
            SmallButton(symbol: "arrow.uturn.forward", help: "Rétablir") { controller.redo() }
                .disabled(!controller.canRedo)
        }
        .animation(Self.spring, value: choosingShape)
    }

    private func symbol(for mode: SketchMode) -> String {
        switch mode {
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .shape: store.shapeTool.symbol
        case .eraser: "eraser"
        }
    }

    private func select(_ mode: SketchMode) {
        withAnimation(Self.spring) {
            if mode == .shape {
                choosingShape = store.mode == .shape ? !choosingShape : true
            } else {
                choosingShape = false
            }
            store.mode = mode
        }
    }

    private var colors: some View {
        HStack(spacing: 3) {
            ForEach(InkColor.allCases) { color in
                Swatch(color: color, selected: store.color == color) {
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.62)) {
                        store.color = color
                        if store.mode == .eraser { store.mode = .pen }
                    }
                }
            }
            WidthButton(width: store.width) {
                withAnimation(.spring(response: 0.28, dampingFraction: 0.7)) { store.width = store.width.next }
            }
            .padding(.leading, 2)
        }
    }

    private var shapePicker: some View {
        HStack(spacing: 2) {
            ForEach([InkTool.line, .arrow, .rectangle, .ellipse]) { tool in
                Button {
                    withAnimation(Self.spring) {
                        store.shapeTool = tool
                        store.mode = .shape
                        choosingShape = false
                    }
                } label: {
                    Image(systemName: tool.symbol)
                        .font(.system(size: 11, weight: .semibold))
                        .frame(width: 26, height: 22)
                        .background(Capsule().fill(.primary.opacity(store.shapeTool == tool ? 0.14 : 0.05)))
                        .contentShape(Capsule())
                }
                .buttonStyle(PressScaleButtonStyle(scale: 0.86))
                .foregroundStyle(.primary)
                .help(tool.title)
                .accessibilityLabel(tool.title)
            }
        }
    }
}

private struct ToolButton: View {
    var symbol: String
    var help: String
    var selected: Bool
    var namespace: Namespace.ID
    var action: () -> Void
    @State private var bounce = 0
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Button {
            bounce += 1
            action()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .symbolEffect(.bounce.up, value: bounce)
                .frame(width: 24, height: 20)
                .foregroundStyle(selected ? AnyShapeStyle(scheme == .dark ? Color.black : .white)
                                          : AnyShapeStyle(.primary.opacity(0.75)))
                .background {
                    if selected {
                        Capsule()
                            .fill(.primary)
                            .matchedGeometryEffect(id: "tool", in: namespace)
                    }
                }
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.86))
        .help(help)
        .accessibilityLabel(help)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct Swatch: View {
    var color: InkColor
    var selected: Bool
    var action: () -> Void
    @Environment(\.colorScheme) private var scheme
    @State private var hovering = false

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle()
                    .strokeBorder(.primary.opacity(selected ? 0.75 : 0), lineWidth: 1.5)
                    .frame(width: 17, height: 17)
                    .scaleEffect(selected ? 1 : 0.6)
                Circle()
                    .fill(Color(nsColor: color.nsColor(dark: scheme == .dark)))
                    .overlay(Circle().strokeBorder(.primary.opacity(color == .ink ? 0.25 : 0), lineWidth: 0.75))
                    .frame(width: selected ? 10 : 12, height: selected ? 10 : 12)
                    .scaleEffect(hovering && !selected ? 1.12 : 1)
            }
            .frame(width: 17, height: 22)
            .contentShape(Rectangle())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.8))
        .onHover { hovering = $0 }
        .animation(.spring(response: 0.25, dampingFraction: 0.65), value: hovering)
        .help(color.title)
        .accessibilityLabel(color.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct WidthButton: View {
    var width: InkWidth
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            Capsule()
                .fill(.primary.opacity(0.8))
                .frame(width: 13, height: width.rawValue * 0.75 + 0.8)
                .frame(width: 24, height: 22)
                .background(Capsule().fill(.primary.opacity(0.07)))
                .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.86))
        .help("Épaisseur : \(width.title.lowercased())")
        .accessibilityLabel("Épaisseur")
        .accessibilityValue(width.title)
    }
}

/// Labelled action in the "…" strip.
private struct ActionPill: View {
    var symbol: String
    var title: String
    var tint: Color?
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            HStack(spacing: 5) {
                Image(systemName: symbol)
                    .font(.system(size: 10, weight: .semibold))
                Text(title)
                    .font(.system(size: 11, weight: .semibold))
                    .fixedSize()
            }
            .padding(.horizontal, 10)
            .frame(height: 22)
            .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary))
            .background(Capsule().fill((tint ?? .primary).opacity(hovering && enabled ? 0.2 : 0.1)))
            .opacity(enabled ? 1 : 0.35)
            .contentShape(Capsule())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.9))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .accessibilityLabel(title)
    }
}

/// Compact icon button for the editor's header.
private struct SmallButton: View {
    var symbol: String
    var help: String
    var tint: Color?
    var action: () -> Void
    @State private var hovering = false
    @Environment(\.isEnabled) private var enabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 11, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .foregroundStyle(tint.map { AnyShapeStyle($0) } ?? AnyShapeStyle(.primary.opacity(enabled ? 0.8 : 0.25)))
                .frame(width: 22, height: 22)
                .background(Circle().fill(.primary.opacity(hovering && enabled ? 0.1 : 0)))
                .contentShape(Circle())
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.86))
        .onHover { hovering = $0 }
        .animation(.easeOut(duration: 0.15), value: hovering)
        .animation(.easeOut(duration: 0.15), value: enabled)
        .help(help)
        .accessibilityLabel(help)
    }
}

// MARK: - Empty state & toast

private struct NotesEmptyState: View {
    @ObservedObject var store: NotesStore
    var shortcut: QuickNoteShortcut

    var body: some View {
        VStack(spacing: 14) {
            HStack(spacing: 12) {
                NewNoteTile(symbol: "square.and.pencil", title: "Note", subtitle: "Texte, listes, cases") {
                    withAnimation(NotesView.spring) { _ = store.create(.text) }
                }
                NewNoteTile(symbol: "scribble.variable", title: "Croquis", subtitle: "Dessin, schéma") {
                    withAnimation(NotesView.spring) { _ = store.create(.sketch) }
                }
            }
            HStack(spacing: 6) {
                Image(systemName: "lock.fill")
                    .font(.system(size: 8.5, weight: .bold))
                Text(caption)
            }
            .font(.system(size: 10, weight: .medium))
            .foregroundStyle(.primary.opacity(0.4))
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var caption: String {
        guard let keys = shortcut.symbols else { return "Enregistrées sur ce Mac uniquement" }
        return "Enregistrées sur ce Mac uniquement · \(keys) pour une note rapide"
    }
}

private struct NewNoteTile: View {
    var symbol: String
    var title: String
    var subtitle: String
    var action: () -> Void
    @State private var hovering = false
    @State private var hops = 0

    var body: some View {
        Button(action: action) {
            VStack(spacing: 7) {
                Image(systemName: symbol)
                    .font(.system(size: 24, weight: .medium))
                    .symbolRenderingMode(.hierarchical)
                    .symbolEffect(.bounce.up, value: hops)
                    .frame(height: 30)
                VStack(spacing: 2) {
                    Text(title)
                        .font(.system(size: 12.5, weight: .semibold))
                    Text(subtitle)
                        .font(.system(size: 10, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.45))
                }
            }
            .foregroundStyle(.primary.opacity(hovering ? 1 : 0.8))
            .frame(width: 136, height: 104)
            .background(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(.primary.opacity(hovering ? 0.11 : 0.05))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .strokeBorder(.primary.opacity(hovering ? 0.15 : 0.06), lineWidth: 0.75)
            )
            .scaleEffect(hovering ? 1.03 : 1)
            .contentShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
        .buttonStyle(PressScaleButtonStyle(scale: 0.92))
        .onHover { inside in
            hovering = inside
            if inside { hops += 1 }
        }
        .animation(.spring(response: 0.28, dampingFraction: 0.7), value: hovering)
        .accessibilityLabel("Nouveau : \(title)")
    }
}

private struct UndoDeleteToast: View {
    var restore: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "trash")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.primary.opacity(0.6))
            Text("Supprimée")
                .font(.system(size: 11, weight: .medium))
                .foregroundStyle(.primary.opacity(0.75))
            Button("Annuler", action: restore)
                .buttonStyle(.plain)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.primary)
        }
        .padding(.horizontal, 11)
        .frame(height: 26)
        .islandGlass(Capsule(), interactive: false)
        .shadow(color: .black.opacity(0.18), radius: 6, y: 2)
    }
}

// MARK: - Helpers

enum NoteDate {
    /// "14:32", "Hier", "lundi", "12 déc."
    static func short(_ date: Date) -> String {
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return date.formatted(date: .omitted, time: .shortened) }
        if calendar.isDateInYesterday(date) { return "Hier" }
        if let days = calendar.dateComponents([.day], from: date, to: Date()).day, days < 6 {
            return date.formatted(.dateTime.weekday(.wide))
        }
        return date.formatted(.dateTime.day().month(.abbreviated))
    }

    /// "Aujourd'hui à 14:32", "12 décembre à 09:10"
    static func long(_ date: Date) -> String {
        let time = date.formatted(date: .omitted, time: .shortened)
        let calendar = Calendar.current
        if calendar.isDateInToday(date) { return "Aujourd'hui à \(time)" }
        if calendar.isDateInYesterday(date) { return "Hier à \(time)" }
        return "\(date.formatted(.dateTime.day().month(.wide))) à \(time)"
    }
}

enum NoteExport {
    static func copy(_ note: Note) {
        switch note.kind {
        case .text:
            let pasteboard = NSPasteboard.general
            pasteboard.clearContents()
            pasteboard.setString(note.text, forType: .string)
        case .sketch:
            if let png = InkGeometry.png(note.strokes) { SketchExport.copy(png) }
        }
    }

    /// Text, or the sketch as a PNG file, for dragging into another app.
    static func itemProvider(for note: Note) -> NSItemProvider {
        switch note.kind {
        case .text:
            return NSItemProvider(object: note.text as NSString)
        case .sketch:
            if let png = InkGeometry.png(note.strokes),
               let url = SketchExport.temporaryFile(png, name: "Croquis \(NoteDate.short(note.modified).replacingOccurrences(of: ":", with: "h"))"),
               let provider = NSItemProvider(contentsOf: url) {
                return provider
            }
            return NSItemProvider()
        }
    }
}
