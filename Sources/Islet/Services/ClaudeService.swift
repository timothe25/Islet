import AppKit
import Combine
import OSLog
import SwiftUI

/// Quick questions to Claude, through the Claude Code command-line tool and the account
/// the user is signed in with on this Mac (or signs in with from the island).
///
/// - Nothing runs in the background: the tool is started for one question and exits.
/// - No API key is stored by Islet; questions and answers stay in memory (and are gone
///   when the conversation is cleared or Islet quits). Sessions are not saved by the tool.
/// - The question is sent on the tool's standard input, never on its command line (which
///   other processes can read).
@MainActor
final class ClaudeService: ObservableObject {
    private static let log = Logger(subsystem: "io.github.islet.Islet", category: "claude")

    enum Model: String, CaseIterable, Identifiable {
        case opus = "claude-opus-5-5"
        case sonnet = "claude-sonnet-5-5"
        case haiku = "claude-haiku-5-5"
        var id: Self { self }
        var title: String {
            switch self {
            case .opus: "Opus 5.5"
            case .sonnet: "Sonnet 5.5"
            case .haiku: "Haiku 5.5"
            }
        }
        var detail: String {
            switch self {
            case .opus: "Le plus capable"
            case .sonnet: "Équilibré"
            case .haiku: "Le plus rapide"
            }
        }
    }

    enum Effort: String, CaseIterable, Identifiable {
        case low, medium, high
        var id: Self { self }
        var title: String {
            switch self {
            case .low: "Rapides"
            case .medium: "Équilibrées"
            case .high: "Approfondies"
            }
        }
    }

    enum Account: Equatable {
        case unknown
        case checking
        /// The Claude Code tool isn't installed.
        case notInstalled
        case signedOut
        /// Browser sign-in in progress (`claude auth login`).
        case signingIn
        case ready
        case failed(String)
    }

    struct Exchange: Identifiable, Equatable {
        enum State: Equatable {
            case waiting, streaming, done, cancelled
            case failed(String)
        }
        let id = UUID()
        let question: String
        /// Shown instead of the question when it carries a long text (clipboard actions).
        var label: String?
        var answer = ""
        var state: State = .waiting
        var isRunning: Bool { state == .waiting || state == .streaming }
    }

    @Published private(set) var account: Account = .unknown
    @Published private(set) var exchanges: [Exchange] = []
    /// Sign-in page, in case the browser didn't open by itself.
    @Published private(set) var loginURL: URL?

    var isBusy: Bool { exchanges.last?.isRunning ?? false }

    private var executable: URL?
    private var environment: [String: String]?
    private var lastStatusCheck = Date.distantPast
    private var running: Process?
    private var loginProcess: Process?

    // MARK: - Account

    /// Checks the tool and the sign-in state (cheap; skipped if done recently).
    func refreshStatus(force: Bool = false) {
        guard account != .signingIn, account != .checking else { return }
        if !force, account != .unknown, Date().timeIntervalSince(lastStatusCheck) < 60 { return }
        lastStatusCheck = Date()
        if account == .unknown { account = .checking }
        Task {
            guard let tool = await locateTool() else {
                setAccount(.notInstalled)
                return
            }
            let result = await Self.run(tool, ["auth", "status", "--json"], environment: environment ?? [:])
            if let data = result.stdout.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
               let loggedIn = json["loggedIn"] as? Bool {
                setAccount(loggedIn ? .ready : .signedOut)
            } else if result.status == 0 {
                setAccount(.ready)
            } else {
                setAccount(.signedOut)
            }
        }
    }

    private func setAccount(_ value: Account) {
        guard account != .signingIn || value == .ready else { return }
        withAnimation(ClaudeView.spring) { account = value }
    }

    /// Signs in with the user's Claude account: the tool opens the browser and waits for
    /// the sign-in to come back on a local port.
    func signIn() {
        guard loginProcess == nil else { return }
        Task {
            guard let tool = await locateTool() else { return setAccount(.notInstalled) }
            let process = Process()
            process.executableURL = tool
            process.arguments = ["auth", "login", "--claudeai"]
            process.environment = environment
            process.currentDirectoryURL = Self.workingDirectory
            let output = Pipe()
            process.standardOutput = output
            process.standardError = output
            process.standardInput = Pipe()
            output.fileHandleForReading.readabilityHandler = { [weak self] handle in
                let data = handle.availableData
                guard !data.isEmpty, let text = String(data: data, encoding: .utf8),
                      let url = Self.firstURL(in: text) else { return }
                Task { @MainActor in self?.loginURL = url }
            }
            process.terminationHandler = { [weak self] process in
                output.fileHandleForReading.readabilityHandler = nil
                let status = process.terminationStatus
                Task { @MainActor in self?.loginFinished(status: status) }
            }
            do {
                try process.run()
                loginProcess = process
                loginURL = nil
                withAnimation(ClaudeView.spring) { account = .signingIn }
                Self.log.notice("Sign-in started")
                // Give up after a while (browser closed, sign-in abandoned).
                Task { [weak self] in
                    try? await Task.sleep(for: .seconds(300))
                    guard let self, self.loginProcess === process else { return }
                    process.terminate()
                }
            } catch {
                setAccount(.failed("Impossible de lancer Claude Code."))
            }
        }
    }

    func cancelSignIn() {
        loginProcess?.terminate()
    }

    private func loginFinished(status: Int32) {
        loginProcess = nil
        loginURL = nil
        Self.log.notice("Sign-in ended: \(status, privacy: .public)")
        // Through `.unknown` so the check below runs (and shows its spinner).
        account = .unknown
        refreshStatus(force: true)
    }

    func openLoginPage() {
        if let loginURL { NSWorkspace.shared.open(loginURL) }
    }

    static let installPage = URL(string: "https://code.claude.com/docs")!

    // MARK: - Questions

    func ask(_ rawQuestion: String, label: String? = nil) {
        let question = rawQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, !isBusy, account == .ready, let tool = executable else { return }
        let prompt = Self.prompt(for: question, after: exchanges.filter { $0.state == .done }.suffix(4))
        let exchange = Exchange(question: question, label: label)
        withAnimation(ClaudeView.spring) { exchanges.append(exchange) }
        start(tool, prompt: prompt, for: exchange.id)
    }

    /// Stops the current answer (what arrived so far stays).
    func stop() {
        running?.terminate()
        running = nil
        update(exchanges.last?.id) { if $0.isRunning { $0.state = .cancelled } }
    }

    func clear() {
        running?.terminate()
        running = nil
        withAnimation(ClaudeView.spring) { exchanges.removeAll() }
    }

    func retry(_ exchange: Exchange) {
        guard exchange.id == exchanges.last?.id, !exchange.isRunning else { return }
        exchanges.removeLast()
        ask(exchange.question, label: exchange.label)
    }

    private func start(_ tool: URL, prompt: String, for id: UUID) {
        let model = UserDefaults.standard.string(forKey: Preferences.Key.claudeModel).flatMap(Model.init) ?? .opus
        let effort = UserDefaults.standard.string(forKey: Preferences.Key.claudeEffort).flatMap(Effort.init) ?? .low

        let process = Process()
        process.executableURL = tool
        process.arguments = [
            "-p", "--output-format", "stream-json", "--verbose", "--include-partial-messages",
            "--no-session-persistence", "--tools", "", "--strict-mcp-config", "--disable-slash-commands",
            "--setting-sources", "", "--model", model.rawValue, "--effort", effort.rawValue,
            "--system-prompt", Self.systemPrompt,
        ]
        process.environment = environment
        process.currentDirectoryURL = Self.workingDirectory
        let input = Pipe(), output = Pipe(), errors = Pipe()
        process.standardInput = input
        process.standardOutput = output
        process.standardError = errors

        let parser = StreamParser { [weak self] event in
            Task { @MainActor in self?.handle(event, for: id) }
        }
        output.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if data.isEmpty {
                handle.readabilityHandler = nil
                parser.finish()
            } else {
                parser.feed(data)
            }
        }
        process.terminationHandler = { [weak self] process in
            let status = process.terminationStatus
            let stderr = String(data: errors.fileHandleForReading.readDataToEndOfFile(), encoding: .utf8) ?? ""
            Task { @MainActor in self?.finished(id, status: status, stderr: stderr, process: process) }
        }

        do {
            try process.run()
            running = process
            input.fileHandleForWriting.write(Data(prompt.utf8))
            try? input.fileHandleForWriting.close()
        } catch {
            update(id) { $0.state = .failed("Impossible de lancer Claude Code.") }
        }
    }

    private func handle(_ event: StreamParser.Event, for id: UUID) {
        switch event {
        case .text(let chunk):
            update(id) {
                guard $0.isRunning else { return }
                $0.state = .streaming
                $0.answer += chunk
            }
        case .result(let text, let isError):
            update(id) {
                guard $0.isRunning else { return }
                if isError {
                    $0.state = .failed(Self.describe(error: text))
                    if Self.looksLikeAuthError(text) { self.account = .signedOut }
                } else {
                    // The final text is authoritative (a late chunk can't be missing from it).
                    if !text.isEmpty { $0.answer = text }
                    $0.state = .done
                }
            }
        case .rateLimited(let resetsAt):
            update(id) {
                guard $0.isRunning else { return }
                let when = resetsAt.map { " Réessayez " + Self.relative($0) + "." } ?? ""
                $0.state = .failed("Limite d'utilisation de votre forfait Claude atteinte." + when)
            }
        }
    }

    private func finished(_ id: UUID, status: Int32, stderr: String, process: Process) {
        if running === process { running = nil }
        // Let the parser's last events land first.
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.update(id) {
                guard $0.isRunning else { return }
                if status == 0 && !$0.answer.isEmpty {
                    $0.state = .done
                } else {
                    let message = stderr.trimmingCharacters(in: .whitespacesAndNewlines)
                    if Self.looksLikeAuthError(message) { self.account = .signedOut }
                    $0.state = .failed(message.isEmpty ? "Claude n'a pas répondu." : Self.describe(error: message))
                    Self.log.error("Claude exited \(status, privacy: .public)")
                }
            }
        }
    }

    private func update(_ id: UUID?, _ change: (inout Exchange) -> Void) {
        guard let id, let index = exchanges.firstIndex(where: { $0.id == id }) else { return }
        var exchange = exchanges[index]
        change(&exchange)
        guard exchange != exchanges[index] else { return }
        if exchange.state != exchanges[index].state {
            withAnimation(ClaudeView.spring) { exchanges[index] = exchange }
        } else {
            exchanges[index] = exchange
        }
    }

    // MARK: - Prompt

    private static let systemPrompt = """
    Tu es Claude, ouvert depuis l'encoche du Mac de l'utilisateur (l'app Islet) pour une question rapide. \
    Réponds dans la langue de la question, directement et brièvement : quelques phrases ou une courte liste, \
    sans préambule ni formule de politesse. Mise en forme : Markdown simple uniquement (gras, italique, `code`, \
    listes à puces) ; pas de titres, de tableaux ni de longs blocs de code sauf si on te les demande.
    """

    private static func prompt(for question: String, after history: ArraySlice<Exchange>) -> String {
        guard !history.isEmpty else { return question }
        var text = "Échanges précédents de cette conversation :\n\n"
        for exchange in history {
            text += "Utilisateur : \(exchange.question)\n"
            text += "Claude : \(exchange.answer.prefix(3000))\n\n"
        }
        return text + "Nouvelle question de l'utilisateur :\n\(question)"
    }

    // MARK: - Locating the tool

    /// The `claude` executable, looked up in the usual install places, then in the user's
    /// login shell PATH (apps don't inherit it). Cached once found.
    private func locateTool() async -> URL? {
        if let executable, FileManager.default.isExecutableFile(atPath: executable.path) { return executable }
        let home = FileManager.default.homeDirectoryForCurrentUser.path
        let shell = await Self.loginShellPath()
        var directories = ["\(home)/.local/bin", "/opt/homebrew/bin", "/usr/local/bin", "\(home)/.claude/local",
                           "\(home)/.npm-global/bin", "\(home)/.bun/bin", "\(home)/.volta/bin"]
        directories += shell.split(separator: ":").map(String.init)
        var seen = Set<String>()
        let found = directories.filter { seen.insert($0).inserted }
            .map { URL(fileURLWithPath: $0).appendingPathComponent("claude") }
            .first { FileManager.default.isExecutableFile(atPath: $0.path) }

        var env = ProcessInfo.processInfo.environment
        env.removeValue(forKey: "CLAUDECODE")
        let path = ([found?.deletingLastPathComponent().path, shell.isEmpty ? nil : shell,
                     "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin"] as [String?]).compactMap { $0 }
        env["PATH"] = path.joined(separator: ":")
        environment = env
        executable = found
        return found
    }

    private static func loginShellPath() async -> String {
        let shell = ProcessInfo.processInfo.environment["SHELL"] ?? "/bin/zsh"
        let result = await run(URL(fileURLWithPath: shell), ["-lc", "printf %s \"$PATH\""], environment: [:], timeout: 3)
        return result.status == 0 ? result.stdout.trimmingCharacters(in: .whitespacesAndNewlines) : ""
    }

    /// An empty private folder, so the tool picks up no project files.
    private nonisolated static let workingDirectory: URL = {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("io.github.islet.Islet/claude", isDirectory: true)
        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true,
                                                 attributes: [.posixPermissions: 0o700])
        return base
    }()

    // MARK: - Helpers

    private nonisolated static func run(_ tool: URL, _ arguments: [String], environment: [String: String],
                                        timeout: TimeInterval = 15) async -> (status: Int32, stdout: String) {
        await withCheckedContinuation { continuation in
            let process = Process()
            process.executableURL = tool
            process.arguments = arguments
            if !environment.isEmpty { process.environment = environment }
            process.currentDirectoryURL = workingDirectory
            let output = Pipe()
            process.standardOutput = output
            process.standardError = FileHandle.nullDevice
            process.standardInput = FileHandle.nullDevice
            process.terminationHandler = { process in
                let data = output.fileHandleForReading.readDataToEndOfFile()
                continuation.resume(returning: (process.terminationStatus, String(data: data, encoding: .utf8) ?? ""))
            }
            do {
                try process.run()
                DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                    if process.isRunning { process.terminate() }
                }
            } catch {
                continuation.resume(returning: (-1, ""))
            }
        }
    }

    private nonisolated static func firstURL(in text: String) -> URL? {
        guard let range = text.range(of: #"https://[^\s\u{1b}\u{07}]+"#, options: .regularExpression) else { return nil }
        return URL(string: String(text[range]))
    }

    private static func looksLikeAuthError(_ text: String) -> Bool {
        let lower = text.lowercased()
        return lower.contains("/login") || lower.contains("not logged in") || lower.contains("invalid api key")
            || lower.contains("oauth") && lower.contains("expired") || lower.contains("authentication")
    }

    private static func describe(error text: String) -> String {
        if looksLikeAuthError(text) { return "Votre session Claude a expiré. Reconnectez-vous." }
        let line = text.split(separator: "\n").last.map(String.init) ?? text
        return String(line.prefix(160))
    }

    private static func relative(_ date: Date) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = Locale(identifier: "fr_FR")
        return formatter.localizedString(for: date, relativeTo: Date())
    }
}

// MARK: - Stream parsing

/// Turns the tool's JSON lines into text chunks, off the main thread. Text is coalesced and
/// handed over at most ~25 times a second, so a fast answer doesn't redraw on every token.
private final class StreamParser: @unchecked Sendable {
    enum Event {
        case text(String)
        case result(String, isError: Bool)
        case rateLimited(Date?)
    }

    private let lock = NSLock()
    private var buffer = Data()
    private var pendingText = ""
    private var flushScheduled = false
    private let emit: (Event) -> Void

    init(emit: @escaping (Event) -> Void) { self.emit = emit }

    func feed(_ data: Data) {
        lock.lock()
        buffer.append(data)
        var lines: [Data] = []
        while let newline = buffer.firstIndex(of: 0x0A) {
            lines.append(buffer[buffer.startIndex..<newline])
            buffer.removeSubrange(buffer.startIndex...newline)
        }
        lock.unlock()
        lines.forEach(parse)
    }

    func finish() {
        lock.lock()
        let rest = buffer
        buffer.removeAll()
        lock.unlock()
        if !rest.isEmpty { parse(rest) }
        flush()
    }

    private func parse(_ line: Data) {
        guard let json = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = json["type"] as? String else { return }
        switch type {
        case "stream_event":
            guard let event = json["event"] as? [String: Any], event["type"] as? String == "content_block_delta",
                  let delta = event["delta"] as? [String: Any], delta["type"] as? String == "text_delta",
                  let text = delta["text"] as? String else { return }
            lock.lock()
            pendingText += text
            let schedule = !flushScheduled
            flushScheduled = true
            lock.unlock()
            if schedule {
                DispatchQueue.global().asyncAfter(deadline: .now() + 0.04) { [weak self] in self?.flush() }
            }
        case "rate_limit_event":
            guard let info = json["rate_limit_info"] as? [String: Any], let status = info["status"] as? String,
                  status == "rejected" else { return }
            let resets = (info["resetsAt"] as? Double).map { Date(timeIntervalSince1970: $0) }
            flush()
            emit(.rateLimited(resets))
        case "result":
            flush()
            let isError = json["is_error"] as? Bool ?? false
            let text = json["result"] as? String ?? (json["subtype"] as? String ?? "")
            emit(.result(text, isError: isError))
        default:
            break
        }
    }

    private func flush() {
        lock.lock()
        let text = pendingText
        pendingText = ""
        flushScheduled = false
        lock.unlock()
        if !text.isEmpty { emit(.text(text)) }
    }
}

#if DEBUG
extension ClaudeService {
    /// README / snapshot helper: a signed-in account and a finished conversation.
    func debugInject(_ exchanges: [(question: String, label: String?, answer: String)]) {
        account = .ready
        self.exchanges = exchanges.map { Exchange(question: $0.question, label: $0.label, answer: $0.answer, state: .done) }
    }
}
#endif
