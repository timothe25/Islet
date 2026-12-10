import AppKit
import AVFoundation
import CoreGraphics
import OSLog

/// Screenshots and screen recordings, driven by macOS's own `screencapture` tool: the
/// same engine as ⇧⌘3/4/5, so files, formats and the save location match the system's.
///
/// Flow: the island closes, an optional zone is picked (`RegionSelector`), an optional
/// countdown runs in the notch, then the capture starts once the island is tucked away
/// behind the camera (it never appears in a screenshot). Recordings run until stopped
/// from the island or the menu bar (SIGINT, which makes `screencapture` finish the file).
@MainActor
final class ScreenCaptureService: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case screen, window, selection, recordScreen, recordSelection
        var id: Self { self }

        var isVideo: Bool { self == .recordScreen || self == .recordSelection }
        var title: String {
            switch self {
            case .screen, .recordScreen: "Écran"
            case .window: "Fenêtre"
            case .selection, .recordSelection: "Zone"
            }
        }
        var symbol: String {
            switch self {
            case .screen: "macbook"
            case .window: "macwindow"
            case .selection: "rectangle.dashed"
            case .recordScreen: "record.circle"
            case .recordSelection: "rectangle.dashed.badge.record"
            }
        }
        var help: String {
            switch self {
            case .screen: "Capturer tout l'écran"
            case .window: "Capturer une fenêtre"
            case .selection: "Capturer une zone"
            case .recordScreen: "Enregistrer tout l'écran"
            case .recordSelection: "Enregistrer une zone"
            }
        }
    }

    enum State: Equatable {
        case idle
        /// Waiting for the island to close, or for the zone to be drawn.
        case preparing(Mode)
        case countdown(Mode, remaining: Int)
        case capturing(Mode)
        case recording(started: Date)
    }

    struct Capture: Identifiable, Equatable {
        let id = UUID()
        /// Nil when the capture went to the clipboard only.
        let url: URL?
        let thumbnail: NSImage?
        let isVideo: Bool
        let date: Date
        var duration: TimeInterval?

        var aspect: CGFloat {
            guard let size = thumbnail?.size, size.height > 0 else { return 16 / 10 }
            return min(max(size.width / size.height, 0.5), 2.4)
        }

        static func == (lhs: Capture, rhs: Capture) -> Bool { lhs.id == rhs.id }
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var recents: [Capture] = []
    @Published private(set) var hasPermission = CGPreflightScreenCaptureAccess()

    /// Called on the main actor once a capture is saved (or copied).
    var onCaptured: ((Capture) -> Void)?
    /// Each second of the countdown, for haptics.
    var onTick: ((Int) -> Void)?

    var isRecording: Bool { if case .recording = state { true } else { false } }
    var isBusy: Bool { state != .idle }
    var lastCapture: Capture? { recents.first }

    private static let log = Logger(subsystem: "io.github.islet.Islet", category: "capture")
    private static let maxRecents = 8
    private var process: Process?
    private var flow: Task<Void, Never>?
    private var outline: RegionOutline?

    // MARK: - Options (persisted)

    var delay: Int {
        get { UserDefaults.standard.integer(forKey: Preferences.Key.captureDelay) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Preferences.Key.captureDelay) }
    }
    var toClipboard: Bool {
        get { Preferences.bool(Preferences.Key.captureToClipboard) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Preferences.Key.captureToClipboard) }
    }
    var showCursor: Bool {
        get { Preferences.bool(Preferences.Key.captureCursor) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Preferences.Key.captureCursor) }
    }
    var showClicks: Bool {
        get { Preferences.bool(Preferences.Key.captureClicks) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Preferences.Key.captureClicks) }
    }
    var microphone: Bool {
        get { Preferences.bool(Preferences.Key.captureMicrophone) }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: Preferences.Key.captureMicrophone) }
    }
    static let delays = [0, 3, 5, 10]

    // MARK: - Permission

    func refreshPermission() {
        hasPermission = CGPreflightScreenCaptureAccess()
    }

    /// Shows the system prompt the first time, then opens the right Settings pane.
    func requestPermission() {
        _ = ensurePermission()
    }

    /// True when captures can go ahead; otherwise asks for the permission.
    func ensurePermission() -> Bool {
        refreshPermission()
        if hasPermission { return true }
        let asked = UserDefaults.standard.bool(forKey: "captureAccessRequested")
        UserDefaults.standard.set(true, forKey: "captureAccessRequested")
        let granted = CGRequestScreenCaptureAccess()
        // The system prompt only shows once: afterwards, take the user to the setting.
        if !granted && asked,
           let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ScreenCapture") {
            NSWorkspace.shared.open(url)
        }
        refreshPermission()
        return granted
    }

    // MARK: - Flow

    /// Starts a capture. `settle` is how long the island needs to finish closing.
    func start(_ mode: Mode, settle: Duration = .milliseconds(380)) {
        guard state == .idle else { return }
        refreshPermission()
        state = .preparing(mode)
        flow = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: settle)
            guard !Task.isCancelled else { return self.reset() }

            // Our own zone picker when the zone must be known before the capture starts
            // (recordings, or a countdown); otherwise macOS's interactive crosshair.
            var rect: CGRect?
            if mode == .recordSelection || (mode == .selection && self.delay > 0) {
                guard let picked = await RegionSelector.pick(confirm: mode.isVideo ? "Enregistrer" : nil) else {
                    return self.reset()
                }
                rect = picked
            }
            if self.delay > 0 {
                for remaining in stride(from: self.delay, through: 1, by: -1) {
                    self.state = .countdown(mode, remaining: remaining)
                    self.onTick?(remaining)
                    try? await Task.sleep(for: .seconds(1))
                    guard !Task.isCancelled else { return self.reset() }
                }
                // Let the island tuck itself back behind the camera before shooting.
                self.state = .capturing(mode)
                try? await Task.sleep(for: .milliseconds(420))
                guard !Task.isCancelled else { return self.reset() }
            }
            self.state = .capturing(mode)
            self.run(mode, rect: rect)
        }
    }

    /// Cancels a countdown or a zone selection (not a running recording: see `stop`).
    func cancel() {
        switch state {
        case .preparing, .countdown:
            flow?.cancel()
            RegionSelector.dismissActive()
            reset()
        default:
            break
        }
    }

    /// Ends the recording: `screencapture` finishes writing the movie on SIGINT.
    func stopRecording() {
        guard isRecording, let process, process.isRunning else { return }
        process.interrupt()
    }

    private func reset() {
        state = .idle
        process = nil
        outline?.close()
        outline = nil
    }

    private func run(_ mode: Mode, rect: CGRect?) {
        let url = toClipboard && !mode.isVideo ? nil : Self.outputURL(video: mode.isVideo)
        var arguments: [String] = []
        switch mode {
        case .screen:
            arguments += ["-D", String(Self.displayIndexUnderPointer())]
            if showCursor { arguments.append("-C") }
        case .window:
            arguments += ["-i", "-w"]
        case .selection:
            if let rect {
                arguments.append("-R" + Self.rectArgument(rect))
                if showCursor { arguments.append("-C") }
            } else {
                arguments += ["-i", "-s"]
            }
        case .recordScreen:
            arguments += ["-v", "-D", String(Self.displayIndexUnderPointer())]
        case .recordSelection:
            arguments.append("-v")
            if let rect { arguments.append("-R" + Self.rectArgument(rect)) }
        }
        if mode.isVideo {
            if showClicks { arguments.append("-k") }
            if microphone { arguments.append("-g") }
        } else {
            arguments.append("-t" + Self.imageFormat)
        }
        if let url {
            arguments.append(url.path)
        } else {
            arguments.append("-c")
        }

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
        process.arguments = arguments
        let pasteboardCount = NSPasteboard.general.changeCount
        let started = Date()
        process.terminationHandler = { [weak self] finished in
            let status = finished.terminationStatus
            Task { @MainActor [weak self] in
                self?.finished(mode: mode, url: url, status: status, started: started, pasteboardCount: pasteboardCount)
            }
        }
        do {
            try process.run()
            self.process = process
            Self.log.notice("Capture started: \(mode.rawValue, privacy: .public)")
            if mode.isVideo {
                state = .recording(started: Date())
                if let rect { outline = RegionOutline(around: rect) }
            }
        } catch {
            Self.log.error("screencapture failed to launch: \(error.localizedDescription, privacy: .public)")
            reset()
        }
    }

    private func finished(mode: Mode, url: URL?, status: Int32, started: Date, pasteboardCount: Int) {
        let duration = Date().timeIntervalSince(started)
        reset()
        Task { [weak self] in
            var capture: Capture?
            if let url {
                // Interactive captures cancelled with Échap leave no file.
                guard FileManager.default.fileExists(atPath: url.path) else { return }
                let thumbnail = await Self.thumbnail(for: url, video: mode.isVideo)
                capture = Capture(url: url, thumbnail: thumbnail, isVideo: mode.isVideo, date: Date(),
                                  duration: mode.isVideo ? duration : nil)
            } else if NSPasteboard.general.changeCount != pasteboardCount,
                      let image = NSImage(pasteboard: NSPasteboard.general) {
                capture = Capture(url: nil, thumbnail: Self.downscaled(image), isVideo: false, date: Date())
            }
            guard let self, let capture else { return }
            self.recents.insert(capture, at: 0)
            if self.recents.count > Self.maxRecents { self.recents.removeLast(self.recents.count - Self.maxRecents) }
            self.onCaptured?(capture)
        }
    }

    // MARK: - Actions on a capture

    func copy(_ capture: Capture) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        if let url = capture.url {
            if !capture.isVideo, let image = NSImage(contentsOf: url) {
                pasteboard.writeObjects([url as NSURL, image])
            } else {
                pasteboard.writeObjects([url as NSURL])
            }
        } else if let image = capture.thumbnail {
            pasteboard.writeObjects([image])
        }
    }

    func open(_ capture: Capture) {
        guard let url = capture.url else { return }
        NSWorkspace.shared.open(url)
    }

    func reveal(_ capture: Capture) {
        guard let url = capture.url else { return }
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }

    /// Moves the file to the Trash (recoverable) and forgets it.
    func trash(_ capture: Capture) {
        if let url = capture.url { try? FileManager.default.trashItem(at: url, resultingItemURL: nil) }
        recents.removeAll { $0.id == capture.id }
    }

    func forget(_ capture: Capture) {
        recents.removeAll { $0.id == capture.id }
    }

    // MARK: - Helpers

    /// The folder chosen in the Screenshot app (⇧⌘5 › Options), or the Desktop.
    static var saveDirectory: URL {
        let fileManager = FileManager.default
        if let raw = CFPreferencesCopyAppValue("location" as CFString, "com.apple.screencapture" as CFString) as? String {
            let url = URL(fileURLWithPath: (raw as NSString).expandingTildeInPath, isDirectory: true)
            var isDirectory: ObjCBool = false
            if fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue,
               fileManager.isWritableFile(atPath: url.path) {
                return url
            }
        }
        return fileManager.urls(for: .desktopDirectory, in: .userDomainMask).first ?? fileManager.homeDirectoryForCurrentUser
    }

    static var saveDirectoryName: String {
        FileManager.default.displayName(atPath: saveDirectory.path)
    }

    private static var imageFormat: String {
        let type = CFPreferencesCopyAppValue("type" as CFString, "com.apple.screencapture" as CFString) as? String
        return ["png", "jpg", "heic", "tiff", "pdf"].contains(type ?? "") ? type! : "png"
    }

    /// Same naming as macOS: "Capture d’écran 2026-12-10 à 14.32.05.png".
    private static func outputURL(video: Bool) -> URL {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyy-MM-dd 'à' HH.mm.ss"
        let stem = (video ? "Enregistrement de l’écran " : "Capture d’écran ") + formatter.string(from: Date())
        let ext = video ? "mov" : (imageFormat == "jpg" ? "jpg" : imageFormat)
        let directory = saveDirectory
        var url = directory.appendingPathComponent(stem).appendingPathExtension(ext)
        var index = 2
        while FileManager.default.fileExists(atPath: url.path) {
            url = directory.appendingPathComponent("\(stem) (\(index))").appendingPathExtension(ext)
            index += 1
        }
        return url
    }

    /// `screencapture -D` numbering: 1 is the main display, in `NSScreen.screens` order.
    private static func displayIndexUnderPointer() -> Int {
        let mouse = NSEvent.mouseLocation
        let index = NSScreen.screens.firstIndex { NSMouseInRect(mouse, $0.frame, false) } ?? 0
        return index + 1
    }

    /// Global top-left based coordinates, as `screencapture -R` expects.
    private static func rectArgument(_ rect: CGRect) -> String {
        let mainHeight = NSScreen.screens.first?.frame.maxY ?? rect.maxY
        let y = mainHeight - rect.maxY
        return [rect.minX, y, rect.width, rect.height].map { String(Int($0.rounded())) }.joined(separator: ",")
    }

    nonisolated private static func thumbnail(for url: URL, video: Bool) async -> NSImage? {
        if video {
            let generator = AVAssetImageGenerator(asset: AVURLAsset(url: url))
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 480, height: 480)
            guard let image = try? await generator.image(at: .zero).image else { return nil }
            return NSImage(cgImage: image, size: NSSize(width: image.width, height: image.height))
        }
        guard let image = NSImage(contentsOf: url) else { return nil }
        return await MainActor.run { downscaled(image) }
    }

    private static func downscaled(_ image: NSImage, max side: CGFloat = 480) -> NSImage {
        let size = image.size
        guard size.width > 0, size.height > 0 else { return image }
        let scale = min(1, side / max(size.width, size.height))
        let target = NSSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        let result = NSImage(size: target)
        result.lockFocus()
        NSGraphicsContext.current?.imageInterpolation = .high
        image.draw(in: NSRect(origin: .zero, size: target))
        result.unlockFocus()
        return result
    }
}

#if DEBUG
extension ScreenCaptureService {
    func debugInject(_ capture: Capture, state: State = .idle) {
        recents.insert(capture, at: 0)
        self.state = state
    }
}
#endif
