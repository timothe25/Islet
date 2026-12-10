import AppKit
import OSLog
import Security

/// Checks GitHub for a newer release and installs it in place.
///
/// Security:
/// - Only the public GitHub API and GitHub's release downloads are contacted, over HTTPS,
///   with an ephemeral session (no cookies, no disk cache). Nothing about the Mac is sent.
/// - The downloaded disk image must match the SHA-256 published with the release.
/// - The new app must be signed by the **same certificate** as the running one (its
///   designated requirement is checked with the Security framework): a release that
///   wasn't produced by the project's signing key is refused.
/// - If the running copy can't be verified that way (ad hoc signature) or can't be
///   replaced (no write access), Islet opens the release page instead.
@MainActor
final class UpdateService: ObservableObject {
    struct Release: Equatable {
        var version: String
        var notes: String
        var page: URL
        var dmg: URL
        var checksum: URL?
    }

    enum State: Equatable {
        case idle
        case checking
        case upToDate
        case available(Release)
        case downloading(Release, progress: Double)
        case installing(Release)
        case failed(String)
    }

    @Published private(set) var state: State = .idle
    @Published private(set) var lastCheck: Date?

    /// A newer version was found by an automatic check (announced once per version).
    var onAvailable: ((Release) -> Void)?

    static let repository = "timothe25/Islet"
    private static let checkInterval: TimeInterval = 6 * 3600

    private let log = Logger(subsystem: "io.github.islet.Islet", category: "update")
    private var timer: Timer?
    private var downloadObservation: NSKeyValueObservation?

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.timeoutIntervalForResource = 600
        configuration.httpAdditionalHeaders = ["User-Agent": "Islet-Updater"]
        return URLSession(configuration: configuration)
    }()

    var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    var availableRelease: Release? {
        switch state {
        case .available(let release), .downloading(let release, _), .installing(let release): release
        default: nil
        }
    }

    // MARK: - Scheduling

    /// Automatic checks: shortly after launch, then every few hours.
    func startAutomaticChecks() {
        timer?.invalidate()
        guard Preferences.bool(Preferences.Key.autoCheckUpdates) else { return }
        Task { [weak self] in
            try? await Task.sleep(for: .seconds(20))
            await self?.check(userInitiated: false)
        }
        timer = Timer.scheduledTimer(withTimeInterval: Self.checkInterval, repeats: true) { [weak self] _ in
            Task { @MainActor in await self?.check(userInitiated: false) }
        }
    }

    // MARK: - Check

    func check(userInitiated: Bool) async {
        switch state {
        case .checking, .downloading, .installing: return
        default: break
        }
        state = .checking
        do {
            let release = try await fetchLatest()
            lastCheck = Date()
            guard let release, Self.isNewer(release.version, than: currentVersion) else {
                state = .upToDate
                return
            }
            state = .available(release)
            log.notice("Update available: \(release.version, privacy: .public)")
            let announced = UserDefaults.standard.string(forKey: Preferences.Key.lastAnnouncedUpdate)
            if userInitiated || announced != release.version {
                UserDefaults.standard.set(release.version, forKey: Preferences.Key.lastAnnouncedUpdate)
                onAvailable?(release)
            }
        } catch {
            lastCheck = Date()
            log.error("Update check failed: \(error.localizedDescription, privacy: .public)")
            state = userInitiated ? .failed("Vérification impossible. Vérifiez votre connexion.") : .idle
        }
    }

    private func fetchLatest() async throws -> Release? {
        guard let url = URL(string: "https://api.github.com/repos/\(Self.repository)/releases/latest") else { return nil }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        let (data, response) = try await Self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else { return nil }

        struct Payload: Decodable {
            struct Asset: Decodable {
                let name: String
                let browser_download_url: URL
            }
            let tag_name: String
            let body: String?
            let html_url: URL
            let draft: Bool
            let prerelease: Bool
            let assets: [Asset]
        }
        let payload = try JSONDecoder().decode(Payload.self, from: data)
        guard !payload.draft, !payload.prerelease,
              let dmg = payload.assets.first(where: { $0.name.hasSuffix(".dmg") }) else { return nil }
        let checksum = payload.assets.first { $0.name == dmg.name + ".sha256" }
        let version = payload.tag_name.hasPrefix("v") ? String(payload.tag_name.dropFirst()) : payload.tag_name
        return Release(version: version, notes: payload.body ?? "", page: payload.html_url,
                       dmg: dmg.browser_download_url, checksum: checksum?.browser_download_url)
    }

    /// Numeric comparison of dotted versions ("1.10.0" > "1.9.2").
    static func isNewer(_ candidate: String, than current: String) -> Bool {
        let a = candidate.split(separator: ".").map { Int($0) ?? 0 }
        let b = current.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
            if x != y { return x > y }
        }
        return false
    }

    // MARK: - Install

    func install() async {
        guard case .available(let release) = state else { return }
        guard Self.canSelfUpdate else {
            // Ad hoc / unsigned copy: can't verify where an update comes from.
            NSWorkspace.shared.open(release.page)
            return
        }
        do {
            state = .downloading(release, progress: 0)
            let dmg = try await download(release.dmg) { [weak self] progress in
                self?.state = .downloading(release, progress: progress)
            }
            defer { try? FileManager.default.removeItem(at: dmg) }

            state = .installing(release)
            if let checksumURL = release.checksum {
                try await verifyChecksum(of: dmg, against: checksumURL)
            }
            let newApp = try await Self.extractApp(from: dmg)
            defer { try? FileManager.default.removeItem(at: newApp.deletingLastPathComponent()) }
            try Self.verifySignature(of: newApp, version: release.version)
            try Self.replaceRunningApp(with: newApp)
            log.notice("Updated to \(release.version, privacy: .public), relaunching")
            Self.relaunch()
        } catch {
            log.error("Update failed: \(error.localizedDescription, privacy: .public)")
            state = .failed(error.localizedDescription)
            // Still offer the manual route.
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(4))
                if case .failed = self?.state { self?.state = .available(release) }
            }
        }
    }

    private func download(_ url: URL, progress: @escaping @MainActor (Double) -> Void) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let task = Self.session.downloadTask(with: url) { location, response, error in
                if let error { return continuation.resume(throwing: error) }
                guard let location, (response as? HTTPURLResponse)?.statusCode == 200 else {
                    return continuation.resume(throwing: UpdateError.download)
                }
                // Move out of the system's temporary location before it's deleted.
                let destination = FileManager.default.temporaryDirectory
                    .appendingPathComponent("Islet-update-\(UUID().uuidString).dmg")
                do {
                    try FileManager.default.moveItem(at: location, to: destination)
                    continuation.resume(returning: destination)
                } catch {
                    continuation.resume(throwing: error)
                }
            }
            downloadObservation = task.progress.observe(\.fractionCompleted) { value, _ in
                let fraction = value.fractionCompleted
                Task { @MainActor in progress(fraction) }
            }
            task.resume()
        }
    }

    private func verifyChecksum(of file: URL, against checksumURL: URL) async throws {
        let (data, _) = try await Self.session.data(from: checksumURL)
        guard let expected = String(data: data, encoding: .utf8)?.split(separator: " ").first.map(String.init),
              expected.count == 64 else { throw UpdateError.checksum }
        let actual = try await Self.run("/usr/bin/shasum", ["-a", "256", file.path])
            .split(separator: " ").first.map(String.init)
        guard actual?.lowercased() == expected.lowercased() else { throw UpdateError.checksum }
    }

    /// Mounts the image (hidden, read-only), copies the app out, unmounts.
    private static func extractApp(from dmg: URL) async throws -> URL {
        let work = FileManager.default.temporaryDirectory.appendingPathComponent("Islet-update-\(UUID().uuidString)")
        let mount = work.appendingPathComponent("mount")
        try FileManager.default.createDirectory(at: mount, withIntermediateDirectories: true)
        _ = try await run("/usr/bin/hdiutil", ["attach", "-nobrowse", "-readonly", "-noautoopen",
                                                "-mountpoint", mount.path, dmg.path])
        defer { Task { _ = try? await run("/usr/bin/hdiutil", ["detach", "-quiet", "-force", mount.path]) } }

        let source = mount.appendingPathComponent("Islet.app")
        let destination = work.appendingPathComponent("Islet.app")
        guard FileManager.default.fileExists(atPath: source.path) else { throw UpdateError.content }
        _ = try await run("/usr/bin/ditto", [source.path, destination.path])
        return destination
    }

    /// The running app can verify updates only if it's signed by a real certificate (its
    /// designated requirement names a certificate rather than an ad hoc code hash).
    static var canSelfUpdate: Bool {
        guard let requirement = ownRequirement() else { return false }
        var text: CFString?
        SecRequirementCopyString(requirement, [], &text)
        return (text as String?)?.contains("certificate") == true
    }

    private static func ownRequirement() -> SecRequirement? {
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { return nil }
        var staticCode: SecStaticCode?
        guard SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode else { return nil }
        var requirement: SecRequirement?
        guard SecCodeCopyDesignatedRequirement(staticCode, [], &requirement) == errSecSuccess else { return nil }
        return requirement
    }

    private static func verifySignature(of app: URL, version: String) throws {
        guard let bundle = Bundle(url: app),
              bundle.bundleIdentifier == Bundle.main.bundleIdentifier,
              bundle.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String == version
        else { throw UpdateError.content }

        var staticCode: SecStaticCode?
        guard SecStaticCodeCreateWithPath(app as CFURL, [], &staticCode) == errSecSuccess, let staticCode,
              let requirement = ownRequirement() else { throw UpdateError.signature }
        let flags = SecCSFlags(rawValue: kSecCSCheckAllArchitectures | kSecCSStrictValidate | kSecCSCheckNestedCode)
        guard SecStaticCodeCheckValidity(staticCode, flags, requirement) == errSecSuccess else {
            throw UpdateError.signature
        }
    }

    private static func replaceRunningApp(with newApp: URL) throws {
        let current = Bundle.main.bundleURL
        guard FileManager.default.isWritableFile(atPath: current.deletingLastPathComponent().path) else {
            throw UpdateError.permission
        }
        _ = try FileManager.default.replaceItemAt(current, withItemAt: newApp, backupItemName: nil,
                                                  options: [.usingNewMetadataOnly])
    }

    private static func relaunch() {
        let path = Bundle.main.bundlePath
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        // The shell outlives Islet: wait for it to quit, then open the new version.
        process.arguments = ["-c", "sleep 1; /usr/bin/open \"$0\"", path]
        try? process.run()
        NSApp.terminate(nil)
    }

    @discardableResult
    private static func run(_ tool: String, _ arguments: [String]) async throws -> String {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                let process = Process()
                process.executableURL = URL(fileURLWithPath: tool)
                process.arguments = arguments
                let pipe = Pipe()
                process.standardOutput = pipe
                process.standardError = Pipe()
                do {
                    try process.run()
                    let data = pipe.fileHandleForReading.readDataToEndOfFile()
                    process.waitUntilExit()
                    guard process.terminationStatus == 0 else { throw UpdateError.tool(tool) }
                    continuation.resume(returning: String(data: data, encoding: .utf8) ?? "")
                } catch {
                    continuation.resume(throwing: error)
                }
            }
        }
    }

    enum UpdateError: LocalizedError {
        case download, checksum, content, signature, permission, tool(String)

        var errorDescription: String? {
            switch self {
            case .download: "Le téléchargement a échoué."
            case .checksum: "Le fichier téléchargé est corrompu (empreinte invalide)."
            case .content: "La mise à jour ne contient pas une version valide d'Islet."
            case .signature: "La mise à jour n'est pas signée par le projet Islet : installation refusée."
            case .permission: "Islet ne peut pas se remplacer à cet emplacement. Installez la mise à jour manuellement."
            case .tool(let tool): "Échec de \((tool as NSString).lastPathComponent)."
            }
        }
    }
}
