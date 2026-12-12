import AppKit
import CoreServices
import OSLog

/// Brings Claude Desktop's "task finished" / "waiting for you" moments to the island, and
/// opens the matching conversation when clicked.
///
/// Two sources, merged:
/// - Claude Desktop's own banners, seen through the Accessibility API by
///   `NotificationService` and handed here (then dismissed, if the user wants the island to
///   replace them).
/// - Claude Desktop's local session records (`~/Library/Application Support/Claude/
///   claude-code-sessions`): their turn counter moves when a Claude Code task ends, even
///   when no banner is shown (notifications off, or another session on screen).
///
/// The conversation is found by the session's title (what the banner shows) and opened
/// with Claude Desktop's own `claude://` link.
///
/// Privacy: everything is read locally, on demand, and kept in memory. The last answer's
/// first line is read from the session's transcript only to preview it in the island.
@MainActor
final class ClaudeDesktopWatcher {
    static let bundleID = "com.anthropic.claudefordesktop"
    private static let log = Logger(subsystem: "io.github.islet.Islet", category: "claude-desktop")

    struct Event: Equatable {
        enum Kind: Equatable { case finished, needsInput, permission }
        var kind: Kind
        var title: String
        /// The last answer's first line, or the banner's text.
        var detail: String
        /// The project folder's name, for code sessions.
        var project: String?
        var sessionID: String?
        var route: URL?
    }

    /// A task ended or needs the user (only when the user isn't already looking at Claude).
    var onEvent: ((Event) -> Void)?

    private struct Session: Sendable {
        var id: String
        var cliID: String?
        var title: String
        var cwd: String?
        var completedTurns: Int
        var lastActivity: Date
        var isCowork: Bool
        var isArchived: Bool
    }

    private var enabled = false
    private var stream: FSEventStreamRef?
    private var sessions: [String: Session] = [:]
    private var lastIndex = Date.distantPast
    /// Sessions announced lately, by either source (so the other one doesn't repeat it).
    private var recent: [String: Date] = [:]
    private var transcriptPaths: [String: URL] = [:]
    private var launchObserver: NSObjectProtocol?

    private nonisolated static var support: URL {
        #if DEBUG
        // Self-test: a throwaway copy, never Claude Desktop's real data.
        if let path = ProcessInfo.processInfo.environment["ISLET_CLAUDE_SUPPORT"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/Application Support/Claude", isDirectory: true)
    }

    private nonisolated static var projects: URL {
        #if DEBUG
        if let path = ProcessInfo.processInfo.environment["ISLET_CLAUDE_PROJECTS"] { return URL(fileURLWithPath: path) }
        #endif
        return FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".claude/projects")
    }
    private nonisolated static var codeSessions: URL { support.appendingPathComponent("claude-code-sessions", isDirectory: true) }
    private nonisolated static var coworkSessions: URL { support.appendingPathComponent("local-agent-mode-sessions", isDirectory: true) }

    static var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    // MARK: - Lifecycle

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            Task { await reindex(announce: false) }
            startStream()
            // The folders only exist once Claude Desktop has run.
            launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    guard id == Self.bundleID, let self, self.stream == nil else { return }
                    Task { await self.reindex(announce: false) }
                    self.startStream()
                }
            }
        } else {
            stopStream()
            if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
            launchObserver = nil
            sessions.removeAll()
            recent.removeAll()
        }
    }

    // MARK: - Banners

    /// A Claude Desktop banner just appeared. Gives the event to show (nil when the same
    /// task was already announced from its session record) and the conversation's link.
    /// Files are read off the main thread: the island is animating meanwhile.
    func handleBanner(title: String, subtitle: String, body: String) async -> (event: Event?, route: URL?) {
        let cleanTitle = Self.stripAccount(title)
        let text = [subtitle, body].filter { !$0.isEmpty }.joined(separator: " · ")
        let kind = Self.kind(of: text + " " + cleanTitle)
        if Date().timeIntervalSince(lastIndex) > 3 { await reindex(announce: false) }
        let session = session(titled: cleanTitle)
        let route = session.flatMap { Self.route(for: $0) }
        // Already announced from its session record: that announcement stands for this banner
        // (once — the session's next task is announced again).
        if let session, kind == .finished, let last = recent.removeValue(forKey: session.id), Date().timeIntervalSince(last) < 30 {
            return (nil, route)
        }
        if let session, kind == .finished { recent[session.id] = Date() }
        var detail = text
        if let session, kind == .finished, let preview = await lastAnswer(of: session) { detail = preview }
        let event = Event(kind: kind, title: cleanTitle.isEmpty ? "Claude" : cleanTitle, detail: detail,
                          project: session?.cwd.map { ($0 as NSString).lastPathComponent },
                          sessionID: session?.id, route: route)
        return (event, route)
    }

    /// Opens the conversation in Claude Desktop (or just brings the app forward).
    static func open(route: URL?) {
        if let route {
            NSWorkspace.shared.open(route)
            log.notice("Opened Claude Desktop conversation link")
            return
        }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: - Session records

    private func reindex(announce: Bool) async {
        lastIndex = Date()
        let roots = [(Self.codeSessions, false), (Self.coworkSessions, true)]
        let found = await Task.detached(priority: .utility) { Self.readAll(roots) }.value
        if announce { await compare(found) }
        sessions = found
    }

    private nonisolated static func readAll(_ roots: [(URL, Bool)]) -> [String: Session] {
        var found: [String: Session] = [:]
        for (root, cowork) in roots {
            guard let enumerator = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil,
                                                                  options: [.skipsHiddenFiles]) else { continue }
            for case let url as URL in enumerator {
                if enumerator.level > 4 { enumerator.skipDescendants(); continue }
                guard url.lastPathComponent.hasPrefix("local_"), url.pathExtension == "json",
                      let session = readSession(url, cowork: cowork) else { continue }
                found[url.path] = session
            }
        }
        return found
    }

    private var reloading = false
    private var pendingPaths = Set<String>()

    private func reload(paths: [String]) {
        pendingPaths.formUnion(paths.filter { ($0 as NSString).lastPathComponent.hasPrefix("local_") && $0.hasSuffix(".json") })
        guard !reloading, !pendingPaths.isEmpty else { return }
        reloading = true
        let batch = pendingPaths
        pendingPaths.removeAll()
        let cowork = Self.coworkSessions.path
        Task {
            let read = await Task.detached(priority: .utility) {
                batch.map { path in (path, Self.readSession(URL(fileURLWithPath: path), cowork: path.hasPrefix(cowork))) }
            }.value
            var changed = sessions
            for (path, session) in read { changed[path] = session }
            await compare(changed)
            sessions = changed
            lastIndex = Date()
            reloading = false
            if !pendingPaths.isEmpty { reload(paths: []) }
        }
    }

    /// A session whose turn counter moved has just finished a task.
    private func compare(_ updated: [String: Session]) async {
        for (path, session) in updated {
            guard let old = sessions[path], session.completedTurns > old.completedTurns, !session.isArchived,
                  Date().timeIntervalSince(session.lastActivity) < 300 else { continue }
            // Claude Desktop in front: the user is looking at it (it stays quiet too).
            if NSWorkspace.shared.frontmostApplication?.bundleIdentifier == Self.bundleID { continue }
            // Its banner came first: already announced (once).
            if let last = recent.removeValue(forKey: session.id), Date().timeIntervalSince(last) < 30 { continue }
            recent[session.id] = Date()
            let preview = await lastAnswer(of: session)
            let event = Event(kind: .finished, title: session.title.isEmpty ? "Claude Code" : session.title,
                              detail: preview ?? "Claude a terminé une tâche.",
                              project: session.cwd.map { ($0 as NSString).lastPathComponent },
                              sessionID: session.id, route: Self.route(for: session))
            Self.log.notice("Session finished a turn (record)")
            onEvent?(event)
        }
        recent = recent.filter { Date().timeIntervalSince($0.value) < 120 }
    }

    private nonisolated static func readSession(_ url: URL, cowork: Bool) -> Session? {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let id = json["sessionId"] as? String else { return nil }
        let millis = (json["lastActivityAt"] as? Double) ?? 0
        return Session(id: id, cliID: json["cliSessionId"] as? String, title: json["title"] as? String ?? "",
                       cwd: json["cwd"] as? String, completedTurns: json["completedTurns"] as? Int ?? 0,
                       lastActivity: Date(timeIntervalSince1970: millis / 1000), isCowork: cowork,
                       isArchived: json["isArchived"] as? Bool ?? false)
    }

    /// The most recently active session with this title.
    private func session(titled title: String) -> Session? {
        guard !title.isEmpty else { return nil }
        let key = Self.normalize(title)
        return sessions.values
            .filter { !$0.isArchived && Self.normalize($0.title) == key }
            .max { $0.lastActivity < $1.lastActivity }
    }

    private static func route(for session: Session) -> URL? {
        let id = session.id.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-_"))) ?? session.id
        return URL(string: "claude://claude.ai/\(session.isCowork ? "cowork" : "epitaxy")/\(id)")
    }

    // MARK: - Last answer

    /// First line of the last thing Claude wrote in that session (read off the main thread).
    private func lastAnswer(of session: Session) async -> String? {
        guard let cli = session.cliID else { return nil }
        let known = transcriptPaths[cli]
        let projects = Self.projects
        let (file, text) = await Task.detached(priority: .userInitiated) { () -> (URL?, String?) in
            guard let file = Self.transcript(for: cli, known: known, projects: projects) else { return (nil, nil) }
            return (file, Self.lastAnswer(in: file))
        }.value
        if let file { transcriptPaths[cli] = file }
        return text
    }

    private nonisolated static func lastAnswer(in file: URL) -> String? {
        guard let handle = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? handle.close() }
        let size = (try? handle.seekToEnd()) ?? 0
        let window: UInt64 = 160_000
        try? handle.seek(toOffset: size > window ? size - window : 0)
        guard let data = try? handle.readToEnd() else { return nil }
        for line in data.split(separator: 0x0A).reversed() {
            guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
                  json["type"] as? String == "assistant",
                  let message = json["message"] as? [String: Any],
                  let content = message["content"] as? [[String: Any]] else { continue }
            let text = content.compactMap { $0["type"] as? String == "text" ? $0["text"] as? String : nil }
                .joined(separator: " ")
            let flat = ClaudeService.plainLine(text)
            if !flat.isEmpty { return String(flat.prefix(180)) }
        }
        return nil
    }

    private nonisolated static func transcript(for cliID: String, known: URL?, projects: URL) -> URL? {
        if let known, FileManager.default.fileExists(atPath: known.path) { return known }
        guard let folders = try? FileManager.default.contentsOfDirectory(at: projects, includingPropertiesForKeys: nil) else { return nil }
        for folder in folders {
            let candidate = folder.appendingPathComponent("\(cliID).jsonl")
            if FileManager.default.fileExists(atPath: candidate.path) { return candidate }
        }
        return nil
    }

    // MARK: - File events

    private func startStream() {
        guard stream == nil, FileManager.default.fileExists(atPath: Self.support.path) else { return }
        let paths = [Self.codeSessions.path, Self.coworkSessions.path]
            .filter { FileManager.default.fileExists(atPath: $0) } as CFArray
        guard CFArrayGetCount(paths) > 0 else { return }
        var context = FSEventStreamContext(version: 0, info: Unmanaged.passUnretained(self).toOpaque(),
                                           retain: nil, release: nil, copyDescription: nil)
        let callback: FSEventStreamCallback = { _, info, count, paths, _, _ in
            guard let info else { return }
            let watcher = Unmanaged<ClaudeDesktopWatcher>.fromOpaque(info).takeUnretainedValue()
            let list = (unsafeBitCast(paths, to: NSArray.self) as? [String]) ?? []
            let changed = Array(list.prefix(count))
            MainActor.assumeIsolated { watcher.reload(paths: changed) }
        }
        let flags = UInt32(kFSEventStreamCreateFlagFileEvents | kFSEventStreamCreateFlagUseCFTypes | kFSEventStreamCreateFlagNoDefer)
        guard let created = FSEventStreamCreate(nil, callback, &context, paths,
                                                FSEventStreamEventId(kFSEventStreamEventIdSinceNow), 0.25, flags) else { return }
        FSEventStreamSetDispatchQueue(created, .main)
        FSEventStreamStart(created)
        stream = created
        Self.log.info("Watching Claude Desktop sessions")
    }

    private func stopStream() {
        guard let stream else { return }
        FSEventStreamStop(stream)
        FSEventStreamInvalidate(stream)
        FSEventStreamRelease(stream)
        self.stream = nil
    }

    // MARK: - Text helpers

    /// "Titre · Compte" → "Titre" (Claude adds the account when several are signed in).
    private static func stripAccount(_ title: String) -> String {
        guard let range = title.range(of: " · ", options: .backwards) else { return title }
        return String(title[..<range.lowerBound])
    }

    private static func normalize(_ text: String) -> String {
        text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
            .replacingOccurrences(of: "…", with: "").replacingOccurrences(of: "...", with: "")
    }

    private static func kind(of text: String) -> Event.Kind {
        let lower = text.lowercased()
        let permission = ["wants to", "permission", "allow", "autoris", "veut ", "approve", "approuv"]
        if permission.contains(where: lower.contains) { return .permission }
        let waiting = ["waiting", "attend", "input", "question", "needs your", "besoin de vous", "répondre", "answer"]
        if waiting.contains(where: lower.contains) { return .needsInput }
        return .finished
    }
}
