import AppKit
import OSLog

// MARK: - Model

/// A quick note: either text (first line = title, bullets, checklists) or a sketch.
struct Note: Identifiable, Codable, Equatable {
    enum Kind: String, Codable { case text, sketch }

    var id = UUID()
    var kind: Kind
    var text = ""
    var strokes: [InkStroke] = []
    var created = Date()
    var modified = Date()

    var isEmpty: Bool {
        switch kind {
        case .text: text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        case .sketch: strokes.isEmpty
        }
    }

    /// First non-empty line, without its list marker.
    var title: String {
        guard kind == .text else { return "Croquis" }
        return lines.first ?? "Nouvelle note"
    }

    /// Second non-empty line (or the stroke count for a sketch).
    var preview: String {
        switch kind {
        case .text:
            return lines.dropFirst().first ?? ""
        case .sketch:
            return strokes.isEmpty ? "Vide" : (strokes.count == 1 ? "1 tracé" : "\(strokes.count) tracés")
        }
    }

    private var lines: [String] {
        text.split(whereSeparator: \.isNewline).lazy
            .map { NoteText.stripMarker(String($0)).trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
            .prefix(2)
            .map { $0 }
    }
}

/// List markers understood by the text editor.
enum NoteText {
    static let bullet = "•"
    static let unchecked = "☐"
    static let checked = "☑"
    static let markers = [bullet, unchecked, checked]

    static func stripMarker(_ line: String) -> String {
        let trimmed = line.drop(while: { $0 == " " || $0 == "\t" })
        for marker in markers where trimmed.hasPrefix(marker + " ") {
            return String(trimmed.dropFirst(marker.count + 1))
        }
        return line
    }
}

enum InkTool: String, Codable, CaseIterable, Identifiable {
    case pen, highlighter, line, arrow, rectangle, ellipse
    var id: Self { self }

    var isShape: Bool { self != .pen && self != .highlighter }

    var title: String {
        switch self {
        case .pen: "Stylo"
        case .highlighter: "Surligneur"
        case .line: "Ligne"
        case .arrow: "Flèche"
        case .rectangle: "Rectangle"
        case .ellipse: "Ellipse"
        }
    }

    var symbol: String {
        switch self {
        case .pen: "pencil.tip"
        case .highlighter: "highlighter"
        case .line: "line.diagonal"
        case .arrow: "arrow.up.right"
        case .rectangle: "rectangle"
        case .ellipse: "circle"
        }
    }
}

enum InkColor: String, Codable, CaseIterable, Identifiable {
    case ink, red, orange, yellow, green, blue, purple
    var id: Self { self }

    var title: String {
        switch self {
        case .ink: "Encre"
        case .red: "Rouge"
        case .orange: "Orange"
        case .yellow: "Jaune"
        case .green: "Vert"
        case .blue: "Bleu"
        case .purple: "Violet"
        }
    }

    /// `ink` follows the surface: white on a dark island, near-black on a light one (and on
    /// exported images, which have a white background).
    func nsColor(dark: Bool) -> NSColor {
        switch self {
        case .ink: dark ? NSColor(white: 0.96, alpha: 1) : NSColor(white: 0.1, alpha: 1)
        case .red: NSColor(srgbRed: 1, green: 0.27, blue: 0.23, alpha: 1)
        case .orange: NSColor(srgbRed: 1, green: 0.58, blue: 0.0, alpha: 1)
        case .yellow: dark ? NSColor(srgbRed: 1, green: 0.84, blue: 0.04, alpha: 1)
                           : NSColor(srgbRed: 0.96, green: 0.72, blue: 0.0, alpha: 1)
        case .green: NSColor(srgbRed: 0.2, green: 0.78, blue: 0.35, alpha: 1)
        case .blue: NSColor(srgbRed: 0.04, green: 0.52, blue: 1, alpha: 1)
        case .purple: NSColor(srgbRed: 0.69, green: 0.32, blue: 0.87, alpha: 1)
        }
    }
}

/// What a drag on the canvas does.
enum SketchMode: String, CaseIterable, Identifiable {
    case pen, highlighter, shape, eraser
    var id: Self { self }

    var title: String {
        switch self {
        case .pen: "Stylo"
        case .highlighter: "Surligneur"
        case .shape: "Formes"
        case .eraser: "Gomme"
        }
    }
}

/// Stroke thickness presets.
enum InkWidth: CGFloat, CaseIterable {
    case fine = 1.8, regular = 3, bold = 5.5

    var next: InkWidth {
        let all = Self.allCases
        return all[(all.firstIndex(of: self)! + 1) % all.count]
    }

    var title: String {
        switch self {
        case .fine: "Fin"
        case .regular: "Moyen"
        case .bold: "Épais"
        }
    }
}

struct InkPoint: Equatable {
    var x: CGFloat
    var y: CGFloat
    /// Simulated pen pressure (0…1), from the drawing speed.
    var pressure: CGFloat = 0.5

    var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

/// One stroke. Pen and highlighter keep every sampled point; shapes keep two points
/// (start and end, or two opposite corners).
struct InkStroke: Identifiable, Equatable, Codable {
    var id = UUID()
    var tool: InkTool
    var color: InkColor
    var width: CGFloat
    var points: [InkPoint]

    init(id: UUID = UUID(), tool: InkTool, color: InkColor, width: CGFloat, points: [InkPoint]) {
        self.id = id
        self.tool = tool
        self.color = color
        self.width = width
        self.points = points
    }

    // Points are stored as a flat [x, y, p, x, y, p…] array of rounded numbers: notes stay
    // small on disk and fast to load.
    private enum CodingKeys: String, CodingKey { case id, tool, color, width, points }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        tool = try c.decode(InkTool.self, forKey: .tool)
        color = (try? c.decode(InkColor.self, forKey: .color)) ?? .ink
        width = try c.decode(CGFloat.self, forKey: .width)
        let flat = try c.decode([Float].self, forKey: .points)
        points = stride(from: 0, to: flat.count - 2, by: 3).map {
            InkPoint(x: CGFloat(flat[$0]), y: CGFloat(flat[$0 + 1]), pressure: CGFloat(flat[$0 + 2]))
        }
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(tool, forKey: .tool)
        try c.encode(color, forKey: .color)
        try c.encode(width, forKey: .width)
        var flat: [Float] = []
        flat.reserveCapacity(points.count * 3)
        for p in points {
            flat.append(Float((p.x * 10).rounded() / 10))
            flat.append(Float((p.y * 10).rounded() / 10))
            flat.append(Float((p.pressure * 100).rounded() / 100))
        }
        try c.encode(flat, forKey: .points)
    }
}

// MARK: - Store

/// Quick notes and sketches. Stored only on this Mac, in
/// `~/Library/Application Support/Islet/Notes.json` (readable by the user only), and
/// written a moment after the last change, off the main thread.
@MainActor
final class NotesStore: ObservableObject {
    private nonisolated static let log = Logger(subsystem: "io.github.islet.Islet", category: "notes")

    /// Most recently modified first.
    @Published private(set) var notes: [Note] = []
    @Published private(set) var selectedID: Note.ID?
    /// The selected text note should take keyboard focus as soon as it shows (new note,
    /// quick-note shortcut). Consumed by the editor.
    @Published private(set) var wantsFocus = false
    /// The note that was just deleted, kept a few seconds so it can be restored.
    @Published private(set) var recentlyDeleted: Note?

    // Drawing tools, remembered for the session.
    @Published var mode: SketchMode = .pen
    @Published var shapeTool: InkTool = .arrow
    @Published var color: InkColor = .ink
    @Published var width: InkWidth = .regular

    private let fileURL: URL?
    private var saveTask: Task<Void, Never>?
    private var undoDeleteTask: Task<Void, Never>?
    private var deletedIndex = 0

    nonisolated static var defaultURL: URL? {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
            .appendingPathComponent("Islet", isDirectory: true).appendingPathComponent("Notes.json")
    }

    /// `fileURL: nil` keeps notes in memory only.
    init(fileURL: URL? = NotesStore.defaultURL) {
        self.fileURL = fileURL
        load()
        selectedID = notes.first?.id
    }

    var selected: Note? {
        guard let selectedID else { return nil }
        return notes.first { $0.id == selectedID }
    }

    // MARK: Editing

    @discardableResult
    func create(_ kind: Note.Kind) -> Note {
        dropEmptySelection()
        let note = Note(kind: kind)
        notes.insert(note, at: 0)
        selectedID = note.id
        wantsFocus = kind == .text
        return note
    }

    func select(_ id: Note.ID) {
        guard id != selectedID else { return }
        dropEmptySelection(keeping: id)
        wantsFocus = false
        selectedID = id
    }

    /// For the quick-note shortcut: reuse an untouched text note, or start a new one.
    func prepareQuickNote() {
        if let selected, selected.kind == .text, selected.isEmpty {
            // Already there.
        } else if let empty = notes.first(where: { $0.kind == .text && $0.isEmpty }) {
            select(empty.id)
        } else {
            create(.text)
        }
        wantsFocus = true
    }

    /// The island closed: an untouched note isn't kept.
    func endSession() {
        wantsFocus = false
        guard let selected, selected.isEmpty else { return }
        notes.removeAll { $0.id == selected.id }
        selectedID = notes.first?.id
    }

    func focusConsumed() {
        if wantsFocus { wantsFocus = false }
    }

    func updateText(_ id: Note.ID, _ text: String) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].text != text else { return }
        notes[index].text = text
        touch(index)
    }

    func updateStrokes(_ id: Note.ID, _ strokes: [InkStroke]) {
        guard let index = notes.firstIndex(where: { $0.id == id }), notes[index].strokes != strokes else { return }
        notes[index].strokes = strokes
        touch(index)
    }

    func delete(_ id: Note.ID) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        let note = notes.remove(at: index)
        if selectedID == id {
            selectedID = notes.isEmpty ? nil : notes[min(index, notes.count - 1)].id
        }
        scheduleSave()
        guard !note.isEmpty else { return }
        recentlyDeleted = note
        deletedIndex = index
        undoDeleteTask?.cancel()
        undoDeleteTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(5))
            guard !Task.isCancelled else { return }
            self?.recentlyDeleted = nil
        }
    }

    func restoreDeleted() {
        guard let note = recentlyDeleted else { return }
        undoDeleteTask?.cancel()
        recentlyDeleted = nil
        dropEmptySelection()
        notes.insert(note, at: min(deletedIndex, notes.count))
        notes.sort { $0.modified > $1.modified }
        selectedID = note.id
        scheduleSave()
    }

    /// Moves the edited note to the top and saves shortly after.
    private func touch(_ index: Int) {
        notes[index].modified = Date()
        if index != 0 {
            let note = notes.remove(at: index)
            notes.insert(note, at: 0)
        }
        scheduleSave()
    }

    /// An untouched note isn't kept once the user moves on (as in Notes).
    private func dropEmptySelection(keeping keep: Note.ID? = nil) {
        guard let selected, selected.isEmpty, selected.id != keep else { return }
        notes.removeAll { $0.id == selected.id }
        selectedID = nil
        scheduleSave()
    }

    // MARK: Persistence

    private func load() {
        guard let fileURL, let data = try? Data(contentsOf: fileURL) else { return }
        do {
            notes = try JSONDecoder.notes.decode([Note].self, from: data)
                .filter { !$0.isEmpty }
                .sorted { $0.modified > $1.modified }
        } catch {
            // Never overwrite a file we can't read: set it aside and start afresh.
            Self.log.error("Notes file unreadable, backed up: \(error.localizedDescription, privacy: .public)")
            let backup = fileURL.deletingLastPathComponent()
                .appendingPathComponent("Notes-\(Int(Date().timeIntervalSince1970)).bak.json")
            try? FileManager.default.moveItem(at: fileURL, to: backup)
        }
    }

    private func scheduleSave() {
        guard fileURL != nil else { return }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(800))
            guard !Task.isCancelled else { return }
            self?.save()
        }
    }

    /// Writes now (called on quit).
    func flush() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        save(synchronously: true)
    }

    private func save(synchronously: Bool = false) {
        saveTask = nil
        guard let fileURL else { return }
        // Untouched notes aren't worth keeping across launches.
        let snapshot = notes.filter { !$0.isEmpty }
        guard let data = try? JSONEncoder.notes.encode(snapshot) else { return }
        let write = {
            let directory = fileURL.deletingLastPathComponent()
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                     attributes: [.posixPermissions: 0o700])
            do {
                try data.write(to: fileURL, options: .atomic)
                try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: fileURL.path)
            } catch {
                Self.log.error("Could not save notes: \(error.localizedDescription, privacy: .public)")
            }
        }
        if synchronously {
            write()
        } else {
            Task.detached(priority: .utility) { write() }
        }
    }
}

private extension JSONEncoder {
    static var notes: JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }
}

private extension JSONDecoder {
    static var notes: JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }
}

#if DEBUG
extension NotesStore {
    func debugInject(_ notes: [Note]) {
        self.notes = notes
        selectedID = notes.first?.id
    }
}
#endif
