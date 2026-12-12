import AppKit
import ApplicationServices
import OSLog

/// Mirrors the notifications macOS shows, so they can be read and answered from the island.
///
/// macOS has no public API for other apps' notifications. Islet reads the banners that
/// Notification Center puts on screen through the Accessibility API (the same way screen
/// readers do), and answers through the banner's own "Reply" action.
///
/// Privacy: requires the user to grant Accessibility. Notifications are kept in memory
/// only (last 40), never written to disk or sent anywhere, and are gone when Islet quits.
/// Only the Notification Center process is ever inspected.
@MainActor
final class NotificationService: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id = UUID()
        var bundleID: String?
        var appName: String
        var title: String
        var subtitle: String
        var body: String
        var date: Date
        /// The banner is still on screen (its actions can be performed).
        var isLive: Bool
        var canReply: Bool
        /// Opens the exact conversation (Claude Desktop), when known.
        var route: URL?

        fileprivate var key: String { "\(bundleID ?? appName)|\(title)|\(subtitle)|\(body)" }

        static func == (a: Item, b: Item) -> Bool {
            a.id == b.id && a.isLive == b.isLive && a.canReply == b.canReply && a.date == b.date
                && a.title == b.title && a.subtitle == b.subtitle && a.body == b.body
                && a.bundleID == b.bundleID && a.appName == b.appName && a.route == b.route
        }
    }

    enum ReplyResult { case sent, copiedAndOpened, failed }

    @Published private(set) var items: [Item] = []
    @Published private(set) var isTrusted = AXIsProcessTrusted()
    @Published private(set) var unreadCount = 0

    /// A new notification arrived (not one found in bulk when Notification Center opens).
    var onNew: ((Item) -> Void)?
    /// Claude Desktop's banners are handed to this watcher instead of `onNew`.
    var claudeDesktop: ClaudeDesktopWatcher?
    /// A Claude Desktop task to show in the island.
    var onClaudeDesktop: ((ClaudeDesktopWatcher.Event) -> Void)?

    private static let notificationCenterID = "com.apple.notificationcenterui"
    private static let maxItems = 40
    fileprivate let log = Logger(subsystem: "io.github.islet.Islet", category: "notifications")

    private var enabled = false
    private var observer: AXObserver?
    private var observedPID: pid_t = 0
    private var banners: [UUID: AXUIElement] = [:]
    private var scanScheduled = false
    private var pollTimer: Timer?
    private var trustTimer: Timer?
    private var trustObserver: NSObjectProtocol?
    private var launchObserver: NSObjectProtocol?
    private var iconCache: [String: NSImage] = [:]
    /// Notification Center's banner window, moved off screen to hide a Claude banner, and
    /// where it was (put back once the banner is gone).
    private var hiddenWindow: (window: AXUIElement, origin: CGPoint)?
    private var restoreTask: Task<Void, Never>?
    /// Banners hidden that way, still on their way out.
    private var suppressed: [AXUIElement] = []

    // MARK: - Lifecycle

    func setEnabled(_ on: Bool) {
        guard on != enabled else { return }
        enabled = on
        if on {
            refreshTrust()
            if isTrusted { attach() } else { watchTrust() }
            launchObserver = NSWorkspace.shared.notificationCenter.addObserver(
                forName: NSWorkspace.didLaunchApplicationNotification, object: nil, queue: .main
            ) { [weak self] note in
                let id = (note.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication)?.bundleIdentifier
                MainActor.assumeIsolated {
                    // Notification Center restarted: re-attach to the new process.
                    if id == Self.notificationCenterID { self?.attach() }
                }
            }
        } else {
            detach()
            trustTimer?.invalidate(); trustTimer = nil
            if let launchObserver { NSWorkspace.shared.notificationCenter.removeObserver(launchObserver) }
            launchObserver = nil
            items.removeAll()
            banners.removeAll()
            unreadCount = 0
        }
    }

    /// Shows the system prompt and opens the Accessibility settings pane.
    func requestAccess() {
        let options = [kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String: true] as CFDictionary
        isTrusted = AXIsProcessTrustedWithOptions(options)
        if !isTrusted {
            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                NSWorkspace.shared.open(url)
            }
            watchTrust()
        }
    }

    func markAllRead() { unreadCount = 0 }

    /// A notification seen by other means than a banner (Claude Desktop's session records).
    func addExternal(bundleID: String, appName: String, title: String, subtitle: String, body: String, route: URL?) {
        guard enabled else { return }
        let item = Item(bundleID: bundleID, appName: appName, title: title, subtitle: subtitle, body: body,
                        date: Date(), isLive: false, canReply: false, route: route)
        items.insert(item, at: 0)
        if items.count > Self.maxItems { items.removeLast(items.count - Self.maxItems) }
        unreadCount += 1
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
        banners[item.id] = nil
    }

    func clear() {
        items.removeAll()
        banners.removeAll()
        unreadCount = 0
    }

    func icon(for bundleID: String?) -> NSImage? {
        guard let bundleID else { return nil }
        if let cached = iconCache[bundleID] { return cached }
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        let icon = NSWorkspace.shared.icon(forFile: url.path)
        iconCache[bundleID] = icon
        return icon
    }

    /// Opens the notification: clicks the banner if still on screen, else opens the app.
    func open(_ item: Item) {
        if item.bundleID == ClaudeDesktopWatcher.bundleID, !item.isLive || banners[item.id] == nil {
            ClaudeDesktopWatcher.open(route: item.route)
            return
        }
        // Clicking the live banner opens the exact conversation / document.
        var pressed = false
        if item.isLive, let banner = banners[item.id] {
            pressed = AXUIElementPerformAction(banner, kAXPressAction as CFString) == .success
        }
        // Always bring the app forward too: the banner may be gone, or the press may only
        // dismiss it on some macOS versions.
        guard let bundleID = item.bundleID ?? AppDirectory.bundleID(named: item.appName),
              let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else {
            log.notice("Open: app unknown (banner pressed: \(pressed, privacy: .public))")
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.activates = true
        NSWorkspace.shared.openApplication(at: url, configuration: configuration)
    }

    // MARK: - Reply

    func reply(to item: Item, text: String) async -> ReplyResult {
        let text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return .failed }

        // Messages: answered by script, which works whether or not the banner is still on
        // screen (banners only last a few seconds).
        if item.bundleID == "com.apple.MobileSMS" {
            let sent = await MessagesSender.send(text, conversation: item.title, sender: item.subtitle)
            log.notice("Reply via Messages script: \(sent ? "sent" : "no matching conversation", privacy: .public)")
            if sent { return .sent }
        }
        if item.isLive, let banner = banners[item.id] {
            let sent = await replyThroughBanner(banner, text: text)
            log.notice("Reply via banner: \(sent ? "sent" : "failed", privacy: .public)")
            if sent { return .sent }
        } else {
            log.notice("Reply via banner skipped: banner no longer on screen")
        }
        // Last resort: put the text on the clipboard and bring the app forward.
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
        open(item)
        return .copiedAndOpened
    }

    private func replyThroughBanner(_ banner: AXUIElement, text: String) async -> Bool {
        guard let (target, action) = Self.replyTarget(in: banner) else {
            log.notice("Banner has no reply action. Actions: \(Self.actions(of: banner), privacy: .public)")
            return false
        }
        let performed = AXUIElementPerformAction(target, action as CFString)
        guard performed == .success else {
            log.notice("Reply action failed: \(performed.rawValue, privacy: .public)")
            return false
        }

        // The banner expands into an inline reply field; wait for it (up to ~1.2 s).
        var field: AXUIElement?
        for _ in 0..<24 {
            try? await Task.sleep(for: .milliseconds(50))
            field = findReplyField()
            if field != nil { break }
        }
        guard let field else {
            log.notice("Reply field did not appear")
            return false
        }

        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        guard AXUIElementSetAttributeValue(field, kAXValueAttribute as CFString, text as CFString) == .success else { return false }
        try? await Task.sleep(for: .milliseconds(80))

        if let send = findSendButton(near: field), AXUIElementPerformAction(send, kAXPressAction as CFString) == .success {
            return true
        }
        if AXUIElementPerformAction(field, kAXConfirmAction as CFString) == .success,
           await fieldWasSubmitted(field, text: text) {
            return true
        }
        // Some apps only listen to the Return key.
        AXUIElementSetAttributeValue(field, kAXFocusedAttribute as CFString, kCFBooleanTrue)
        for down in [true, false] {
            CGEvent(keyboardEventSource: nil, virtualKey: 36, keyDown: down)?.post(tap: .cghidEventTap)
        }
        return await fieldWasSubmitted(field, text: text)
    }

    /// After a send, the inline field disappears or is emptied.
    private func fieldWasSubmitted(_ field: AXUIElement, text: String) async -> Bool {
        try? await Task.sleep(for: .milliseconds(350))
        guard let value = Self.string(field, kAXValueAttribute) else { return true }
        return value != text
    }

    /// The element carrying the "Reply" action: the banner itself or one of its children.
    private static func replyTarget(in banner: AXUIElement) -> (AXUIElement, String)? {
        if let action = actions(of: banner).first(where: isReplyAction) { return (banner, action) }
        var found: (AXUIElement, String)?
        _ = firstDescendant(of: banner, maxDepth: 4) { element in
            guard let action = actions(of: element).first(where: isReplyAction) else { return false }
            found = (element, action)
            return true
        }
        return found
    }

    private func findReplyField() -> AXUIElement? {
        guard let app = notificationCenterElement() else { return nil }
        return Self.firstDescendant(of: app, maxDepth: 12) { element in
            let role = Self.string(element, kAXRoleAttribute) ?? ""
            return role == kAXTextFieldRole || role == kAXTextAreaRole
        }
    }

    private func findSendButton(near field: AXUIElement) -> AXUIElement? {
        var parent: AXUIElement? = field
        for _ in 0..<3 {
            guard let current = parent else { break }
            if let button = Self.firstDescendant(of: current, maxDepth: 4, where: { element in
                guard Self.string(element, kAXRoleAttribute) == kAXButtonRole else { return false }
                let label = [Self.string(element, kAXTitleAttribute), Self.string(element, kAXDescriptionAttribute)]
                    .compactMap { $0?.lowercased() }.joined(separator: " ")
                return label.contains("envoyer") || label.contains("send")
            }) {
                return button
            }
            parent = Self.element(current, kAXParentAttribute)
        }
        return nil
    }

    // MARK: - Accessibility observation

    private func refreshTrust() {
        isTrusted = AXIsProcessTrusted()
    }

    private func watchTrust() {
        guard trustTimer == nil else { return }
        // macOS posts this when the Accessibility list changes in System Settings.
        if trustObserver == nil {
            trustObserver = DistributedNotificationCenter.default().addObserver(
                forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
            ) { [weak self] _ in
                // The new state is readable a moment after the notification.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) {
                    MainActor.assumeIsolated {
                        guard let self else { return }
                        self.refreshTrust()
                        if self.isTrusted, self.enabled, self.observer == nil { self.attach() }
                    }
                }
            }
        }
        // Only while waiting for the user to flip the switch in System Settings.
        trustTimer = Timer.scheduledTimer(withTimeInterval: 1.5, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.refreshTrust()
                if self.isTrusted {
                    self.trustTimer?.invalidate()
                    self.trustTimer = nil
                    if self.enabled { self.attach() }
                }
            }
        }
    }

    private func notificationCenterElement() -> AXUIElement? {
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.notificationCenterID).first else { return nil }
        return AXUIElementCreateApplication(app.processIdentifier)
    }

    private func attach() {
        detach()
        guard isTrusted,
              let app = NSRunningApplication.runningApplications(withBundleIdentifier: Self.notificationCenterID).first else { return }
        let pid = app.processIdentifier
        var created: AXObserver?
        let callback: AXObserverCallback = { _, _, _, refcon in
            guard let refcon else { return }
            let service = Unmanaged<NotificationService>.fromOpaque(refcon).takeUnretainedValue()
            MainActor.assumeIsolated { service.scheduleScan() }
        }
        guard AXObserverCreate(pid, callback, &created) == .success, let created else { return }
        let element = AXUIElementCreateApplication(pid)
        let refcon = Unmanaged.passUnretained(self).toOpaque()
        for name in [kAXWindowCreatedNotification, kAXCreatedNotification, kAXLayoutChangedNotification,
                     kAXUIElementDestroyedNotification, kAXValueChangedNotification] {
            AXObserverAddNotification(created, element, name as CFString, refcon)
        }
        CFRunLoopAddSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(created), .defaultMode)
        observer = created
        observedPID = pid

        // Safety net: some macOS versions don't post events for every banner. A light
        // scan of Notification Center's (usually empty) window list catches the rest.
        pollTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.scheduleScan() }
        }
        log.info("Observing Notification Center (pid \(pid, privacy: .public))")
        scan()
    }

    /// Puts Notification Center's window back if a hidden banner was still on its way out
    /// (Islet quitting, notifications turned off).
    func restoreHiddenWindow() {
        restoreTask?.cancel()
        if let hidden = hiddenWindow { Self.setPosition(hidden.window, hidden.origin) }
        hiddenWindow = nil
        suppressed.removeAll()
    }

    private func detach() {
        restoreHiddenWindow()
        if let observer {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), AXObserverGetRunLoopSource(observer), .defaultMode)
        }
        observer = nil
        observedPID = 0
        pollTimer?.invalidate()
        pollTimer = nil
    }

    fileprivate func scheduleScan() {
        guard !scanScheduled else { return }
        scanScheduled = true
        // Coalesce bursts of AX events (a banner posts several while it animates in).
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.015) { [weak self] in
            MainActor.assumeIsolated {
                self?.scanScheduled = false
                self?.scan()
            }
        }
    }

    private func scan() {
        guard enabled, isTrusted, observedPID != 0 else { return }
        let app = AXUIElementCreateApplication(observedPID)
        let windows = Self.elements(app, kAXWindowsAttribute)

        var found: [(Item, AXUIElement)] = []
        for window in windows {
            Self.collectBanners(in: window, depth: 0, into: &found, service: self)
        }

        // Match each banner on screen to a known item: first by its accessibility element
        // (the same banner, even if its text changed, e.g. Messages adding a line to it),
        // then by content. Only truly new banners count as arrivals, so a banner that
        // updates while on screen never re-triggers the island.
        var matched = Set<UUID>()
        var fresh: [Item] = []
        for (candidate, element) in found {
            let byElement = items.firstIndex { item in
                guard !matched.contains(item.id), item.isLive, item.title == candidate.title,
                      let known = banners[item.id] else { return false }
                return CFEqual(known, element)
            }
            // Same text as an earlier notification: only the same banner if that one is still
            // on screen (or just left it). Apps repeat identical texts ("Claude finished a
            // task"): an old one must not swallow a new arrival.
            let byContent = items.firstIndex {
                !matched.contains($0.id) && $0.key == candidate.key && ($0.isLive || Date().timeIntervalSince($0.date) < 4)
            }
            if let index = byElement ?? byContent {
                var updated = items[index]
                updated.title = candidate.title
                updated.subtitle = candidate.subtitle
                updated.body = candidate.body
                updated.isLive = true
                updated.canReply = candidate.canReply
                updated.bundleID = updated.bundleID ?? candidate.bundleID
                if updated.appName == "Notification" { updated.appName = candidate.appName }
                if updated != items[index] { items[index] = updated }
                matched.insert(updated.id)
                banners[updated.id] = element
            } else {
                banners[candidate.id] = element
                matched.insert(candidate.id)
                fresh.append(candidate)
            }
        }
        for index in items.indices where items[index].isLive && !matched.contains(items[index].id) {
            items[index].isLive = false
            banners[items[index].id] = nil
        }
        for item in fresh {
            log.notice("New notification: app=\(item.bundleID ?? "?", privacy: .public) reply=\(item.canReply, privacy: .public)")
        }
        sweepClaudeBanners(found, fresh: Set(fresh.map(\.id)))
        guard !fresh.isEmpty else { return }

        // Many at once = the user opened Notification Center (history), not new arrivals.
        let arrivals = fresh.count <= 2
        var announced: [Item] = []
        for index in fresh.indices {
            guard fresh[index].bundleID == ClaudeDesktopWatcher.bundleID, let watcher = claudeDesktop else {
                announced.append(fresh[index])
                continue
            }
            let item = fresh[index]
            guard arrivals else { continue }
            // Its link and last words are read in the background, then the island shows it.
            Task { @MainActor [weak self] in
                let handled = await watcher.handleBanner(title: item.title, subtitle: item.subtitle, body: item.body)
                if let index = self?.items.firstIndex(where: { $0.id == item.id }) { self?.items[index].route = handled.route }
                if let event = handled.event { self?.onClaudeDesktop?(event) }
            }
            if Preferences.bool(Preferences.Key.claudeReplaceBanners), let element = banners[item.id] {
                // The island shows it instead: take the system banner off the screen.
                let dismissed = suppress(element)
                log.notice("Claude banner dismissed: \(dismissed, privacy: .public)")
                if dismissed {
                    fresh[index].isLive = false
                    banners[item.id] = nil
                } else {
                    // Still sliding in: its actions may not be there yet.
                    retryDismiss(element, id: item.id)
                }
            }
        }

        items.insert(contentsOf: fresh, at: 0)
        if items.count > Self.maxItems {
            for dropped in items[Self.maxItems...] { banners[dropped.id] = nil }
            items.removeLast(items.count - Self.maxItems)
        }
        if arrivals {
            unreadCount += fresh.count
            announced.reversed().forEach { onNew?($0) }
        }
    }

    // MARK: - Banner parsing

    private static func collectBanners(in element: AXUIElement, depth: Int,
                                       into found: inout [(Item, AXUIElement)], service: NotificationService) {
        guard depth < 10 else { return }
        if let item = parseBanner(element, service: service) {
            found.append((item, element))
            return
        }
        for child in elements(element, kAXChildrenAttribute) {
            collectBanners(in: child, depth: depth + 1, into: &found, service: service)
        }
    }

    private static func parseBanner(_ element: AXUIElement, service: NotificationService) -> Item? {
        let subrole = string(element, kAXSubroleAttribute) ?? ""
        let stacking = string(element, "AXStackingIdentifier")
        guard subrole.hasPrefix("AXNotificationCenter") && !subrole.contains("Widget") || stacking != nil else { return nil }

        var texts: [String] = []
        collectTexts(element, depth: 0, into: &texts)
        let description = string(element, kAXDescriptionAttribute) ?? ""

        // Identify the app: stacking identifier (a bundle ID) first, then the
        // description, which reads "App, Title, Body".
        var bundleID = stacking.flatMap { id -> String? in
            let candidate = id.split(separator: ";").first.map(String.init) ?? id
            return NSWorkspace.shared.urlForApplication(withBundleIdentifier: candidate) != nil ? candidate : nil
        }
        var appName = bundleID.flatMap(appDisplayName) ?? ""
        if appName.isEmpty, let first = description.split(separator: ",").first {
            appName = first.trimmingCharacters(in: .whitespaces)
            // The app is often not running (Messages notifications arrive anyway):
            // look it up among installed apps, not just running ones.
            bundleID = bundleID ?? AppDirectory.bundleID(named: appName)
        }
        if bundleID == Bundle.main.bundleIdentifier { return nil }

        texts.removeAll { $0 == appName || isTimestamp($0) }
        if texts.isEmpty {
            // Fall back on the description minus the app name.
            texts = description.split(separator: ",", maxSplits: 2).dropFirst()
                .map { $0.trimmingCharacters(in: .whitespaces) }
        }
        guard let title = texts.first, !title.isEmpty else { return nil }
        let subtitle = texts.count > 2 ? texts[1] : ""
        let body = texts.count > 2 ? texts[2...].joined(separator: "\n") : (texts.count == 2 ? texts[1] : "")

        let canReply = replyTarget(in: element) != nil
        return Item(bundleID: bundleID, appName: appName.isEmpty ? "Notification" : appName,
                    title: title, subtitle: subtitle, body: body, date: Date(),
                    isLive: true, canReply: canReply)
    }

    private static func collectTexts(_ element: AXUIElement, depth: Int, into texts: inout [String]) {
        guard depth < 6, texts.count < 6 else { return }
        if string(element, kAXRoleAttribute) == kAXStaticTextRole,
           let value = string(element, kAXValueAttribute)?.trimmingCharacters(in: .whitespacesAndNewlines),
           !value.isEmpty {
            texts.append(value)
        }
        for child in elements(element, kAXChildrenAttribute) {
            collectTexts(child, depth: depth + 1, into: &texts)
        }
    }

    private static func isTimestamp(_ text: String) -> Bool {
        let lower = text.lowercased()
        if ["maintenant", "now", "à l’instant", "à l'instant", "hier", "yesterday"].contains(lower) { return true }
        if lower.hasPrefix("il y a") || lower.hasSuffix(" ago") { return true }
        return lower.range(of: #"^\d{1,2}([:h]\d{2})?\s?(min|h|s|am|pm)?$"#, options: .regularExpression) != nil
    }

    /// Every Claude Desktop banner on screen goes, not only new ones: Claude re-posts the
    /// same notification to alert again, and the copy looks like one already handled.
    private func sweepClaudeBanners(_ found: [(Item, AXUIElement)], fresh: Set<UUID>) {
        guard claudeDesktop != nil, Preferences.bool(Preferences.Key.claudeReplaceBanners) else { return }
        for (candidate, element) in found where candidate.bundleID == ClaudeDesktopWatcher.bundleID {
            // New ones are handled (and dismissed) with their announcement.
            guard let id = banners.first(where: { CFEqual($0.value, element) })?.key, !fresh.contains(id) else { continue }
            let dismissed = suppress(element)
            log.notice("Repeated Claude banner dismissed: \(dismissed, privacy: .public)")
            if dismissed, let index = items.firstIndex(where: { $0.id == id }) {
                items[index].isLive = false
                banners[id] = nil
            }
        }
    }

    /// Hides a banner at once and closes it. Closing alone leaves it on screen for most of
    /// a second (macOS finishes sliding it in first): its window is moved off screen right
    /// away, then put back where it was once the banner has gone, for the next ones.
    func suppress(_ banner: AXUIElement) -> Bool {
        var window: AXUIElement? = banner
        while let current = window, Self.string(current, kAXRoleAttribute) != kAXWindowRole {
            window = Self.element(current, kAXParentAttribute)
        }
        if let window {
            if hiddenWindow == nil || !CFEqual(hiddenWindow!.window, window), let origin = Self.position(of: window) {
                if let previous = hiddenWindow { Self.setPosition(previous.window, previous.origin) }
                hiddenWindow = (window, origin)
            }
            Self.setPosition(window, CGPoint(x: -20_000, y: -20_000))
            suppressed.append(banner)
            scheduleRestore()
        }
        return Self.dismiss(banner)
    }

    private func scheduleRestore() {
        restoreTask?.cancel()
        restoreTask = Task { @MainActor [weak self] in
            // Until no Claude banner is left in the window (at most ~3 s).
            for _ in 0..<15 {
                try? await Task.sleep(for: .milliseconds(200))
                guard let self, !Task.isCancelled, let hidden = self.hiddenWindow else { return }
                _ = hidden
                // A banner that left has no role any more.
                self.suppressed.removeAll { Self.string($0, kAXRoleAttribute) == nil }
                if self.suppressed.isEmpty { break }
            }
            guard let self, !Task.isCancelled, let hidden = self.hiddenWindow else { return }
            // A little later: the close animation runs off screen too.
            try? await Task.sleep(for: .milliseconds(150))
            guard !Task.isCancelled else { return }
            Self.setPosition(hidden.window, hidden.origin)
            self.hiddenWindow = nil
            self.suppressed.removeAll()
        }
    }

    private static func position(of element: AXUIElement) -> CGPoint? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXPositionAttribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXValueGetTypeID() else { return nil }
        var point = CGPoint.zero
        return AXValueGetValue(value as! AXValue, .cgPoint, &point) ? point : nil
    }

    private static func setPosition(_ element: AXUIElement, _ point: CGPoint) {
        var point = point
        guard let value = AXValueCreate(.cgPoint, &point) else { return }
        AXUIElementSetAttributeValue(element, kAXPositionAttribute as CFString, value)
    }

    private func retryDismiss(_ element: AXUIElement, id: UUID) {
        Task { @MainActor [weak self] in
            for delay in [120, 250, 450, 800] {
                try? await Task.sleep(for: .milliseconds(delay))
                if Self.dismiss(element) {
                    self?.log.notice("Claude banner dismissed on retry")
                    if let self, let index = self.items.firstIndex(where: { $0.id == id }) {
                        self.items[index].isLive = false
                        self.banners[id] = nil
                    }
                    return
                }
            }
        }
    }

    /// Closes a banner through its own "Close" action (the banner itself, or one of its
    /// children, carries it).
    static func dismiss(_ banner: AXUIElement) -> Bool {
        func closeAction(_ element: AXUIElement) -> String? {
            actions(of: element).first { name in
                let lower = name.lowercased()
                return ["close", "fermer", "schließen", "cerrar", "chiudi", "fechar", "sluiten"].contains(where: lower.contains)
                    && !lower.contains("all") && !lower.contains("tout")
            }
        }
        if let action = closeAction(banner) {
            Logger(subsystem: "io.github.islet.Islet", category: "notifications")
                .notice("Dismissing banner with \(action.replacingOccurrences(of: "\n", with: " | "), privacy: .public); all: \(actions(of: banner), privacy: .public)")
            return AXUIElementPerformAction(banner, action as CFString) == .success
        }
        var target: (AXUIElement, String)?
        _ = firstDescendant(of: banner, maxDepth: 4) { element in
            if let action = closeAction(element) { target = (element, action); return true }
            guard string(element, kAXRoleAttribute) == kAXButtonRole else { return false }
            let label = [string(element, kAXTitleAttribute), string(element, kAXDescriptionAttribute)]
                .compactMap { $0?.lowercased() }.joined(separator: " ")
            if ["close", "fermer"].contains(where: label.contains) { target = (element, kAXPressAction); return true }
            return false
        }
        if let (element, action) = target {
            return AXUIElementPerformAction(element, action as CFString) == .success
        }
        Logger(subsystem: "io.github.islet.Islet", category: "notifications")
            .notice("No close action on banner. Actions: \(actions(of: banner), privacy: .public)")
        return false
    }

    private static func isReplyAction(_ name: String) -> Bool {
        let lower = name.lowercased()
        return lower.contains("répondre") || lower.contains("reply")
    }

    private static func appDisplayName(_ bundleID: String) -> String? {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) else { return nil }
        return FileManager.default.displayName(atPath: url.path).replacingOccurrences(of: ".app", with: "")
    }

    // MARK: - AX helpers

    static func actions(of element: AXUIElement) -> [String] {
        var names: CFArray?
        guard AXUIElementCopyActionNames(element, &names) == .success else { return [] }
        return (names as? [String]) ?? []
    }

    static func string(_ element: AXUIElement, _ attribute: String) -> String? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return nil }
        return value as? String
    }

    static func element(_ element: AXUIElement, _ attribute: String) -> AXUIElement? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success,
              let value, CFGetTypeID(value) == AXUIElementGetTypeID() else { return nil }
        return (value as! AXUIElement)
    }

    static func elements(_ element: AXUIElement, _ attribute: String) -> [AXUIElement] {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else { return [] }
        return (value as? [AXUIElement]) ?? []
    }

    static func firstDescendant(of root: AXUIElement, maxDepth: Int, where match: (AXUIElement) -> Bool) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if depth > 0, match(element) { return element }
            if depth < maxDepth {
                queue.append(contentsOf: elements(element, kAXChildrenAttribute).map { ($0, depth + 1) })
            }
        }
        return nil
    }
}

#if DEBUG
extension NotificationService {
    /// `Islet --banner-test <file>` (launched with `open`, so Islet's own Accessibility
    /// grant applies): shows a test notification, dumps its banner's accessibility tree with
    /// every action, tries to dismiss it, and reports whether it left the screen.
    static func debugBannerTest(output: URL) {
        Task { @MainActor in
            var report = ""
            @MainActor func dumpTree(_ element: AXUIElement, _ depth: Int) {
                guard depth < 12 else { return }
                let role = string(element, kAXRoleAttribute) ?? "?"
                let subrole = string(element, kAXSubroleAttribute).map { "/\($0)" } ?? ""
                let desc = string(element, kAXDescriptionAttribute).map { " desc=\"\($0)\"" } ?? ""
                let title = string(element, kAXTitleAttribute).map { " title=\"\($0)\"" } ?? ""
                let value = string(element, kAXValueAttribute).map { " value=\"\($0.prefix(40))\"" } ?? ""
                let stack = string(element, "AXStackingIdentifier").map { " stack=\($0)" } ?? ""
                let acts = actions(of: element).map { $0.replacingOccurrences(of: "\n", with: " | ") }
                report += String(repeating: "  ", count: depth) + role + subrole + title + desc + value + stack
                    + (acts.isEmpty ? "" : " actions=\(acts)") + "\n"
                for child in elements(element, kAXChildrenAttribute) { dumpTree(child, depth + 1) }
            }
            guard AXIsProcessTrusted(),
                  let app = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterID).first else {
                try? "not trusted".write(to: output, atomically: true, encoding: .utf8)
                NSApp.terminate(nil)
                return
            }
            let nc = AXUIElementCreateApplication(app.processIdentifier)
            let script = Process()
            script.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
            script.arguments = ["-e", "display notification \"Corps du test\" with title \"Titre test\""]
            try? script.run()
            var banner: AXUIElement?
            for _ in 0..<400 {
                try? await Task.sleep(for: .milliseconds(10))
                banner = firstDescendant(of: nc, maxDepth: 10) { element in
                    let subrole = string(element, kAXSubroleAttribute) ?? ""
                    return subrole.hasPrefix("AXNotificationCenter") && !subrole.contains("Widget")
                        || string(element, "AXStackingIdentifier") != nil
                }
                if banner != nil { break }
            }
            report += "=== tree with banner\n"
            dumpTree(nc, 0)
            if let banner {
                func shot(_ name: String) {
                    let process = Process()
                    process.executableURL = URL(fileURLWithPath: "/usr/sbin/screencapture")
                    process.arguments = ["-x", "-R", "1100,30,412,160", output.deletingLastPathComponent().appendingPathComponent("\(name).png").path]
                    try? process.run()
                }
                let service = NotificationService()
                report += "=== suppress returned \(service.suppress(banner))\n"
                for step in 0..<4 {
                    try? await Task.sleep(for: .milliseconds(250))
                    shot("hidden-\(step)")
                }
                try? await Task.sleep(for: .seconds(2.5))
                report += "window restored: \(service.hiddenWindow == nil)\n"
                // An ordinary notification afterwards must show as usual.
                let second = Process()
                second.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
                second.arguments = ["-e", "display notification \"Doit rester visible\" with title \"Deuxième\""]
                try? second.run()
                for step in 0..<3 {
                    try? await Task.sleep(for: .milliseconds(500))
                    shot("after-\(step)")
                }
            } else {
                report += "no banner found\n"
            }
            try? report.write(to: output, atomically: true, encoding: .utf8)
            NSApp.terminate(nil)
        }
    }

    func debugInject(_ samples: [Item]) {
        items = samples
        isTrusted = true
        unreadCount = samples.count
    }

    /// `Islet --ax-dump`: prints Notification Center's accessibility tree, to adapt the
    /// banner parser when a macOS update changes it. Show a notification first.
    static func debugDump() {
        guard AXIsProcessTrusted() else {
            print("Accessibility not granted to this binary.")
            return
        }
        guard let app = NSRunningApplication.runningApplications(withBundleIdentifier: notificationCenterID).first else { return }
        func dump(_ element: AXUIElement, _ depth: Int) {
            guard depth < 12 else { return }
            let role = string(element, kAXRoleAttribute) ?? "?"
            let subrole = string(element, kAXSubroleAttribute).map { "/\($0)" } ?? ""
            let value = string(element, kAXValueAttribute).map { " value=\"\($0)\"" } ?? ""
            let desc = string(element, kAXDescriptionAttribute).map { " desc=\"\($0)\"" } ?? ""
            let stack = string(element, "AXStackingIdentifier").map { " stack=\($0)" } ?? ""
            let acts = actions(of: element)
            print(String(repeating: "  ", count: depth) + role + subrole + value + desc + stack + (acts.isEmpty ? "" : " actions=\(acts)"))
            for child in elements(element, kAXChildrenAttribute) { dump(child, depth + 1) }
        }
        dump(AXUIElementCreateApplication(app.processIdentifier), 0)
    }
}
#endif

// MARK: - Installed apps

/// Maps app display names (localised, as shown in notification banners) to bundle IDs.
/// Built once, lazily, from the standard application folders.
@MainActor
enum AppDirectory {
    private static var index: [String: String]?

    static func bundleID(named name: String) -> String? {
        let key = name.lowercased()
        guard !key.isEmpty else { return nil }
        if let running = NSWorkspace.shared.runningApplications.first(where: { $0.localizedName?.lowercased() == key }),
           let id = running.bundleIdentifier {
            return id
        }
        if index == nil { index = build() }
        return index?[key]
    }

    private static func build() -> [String: String] {
        let folders = ["/Applications", "/Applications/Utilities", "/System/Applications",
                       "/System/Applications/Utilities", "/System/Library/CoreServices",
                       NSHomeDirectory() + "/Applications"]
        var index: [String: String] = [:]
        let fileManager = FileManager.default
        for folder in folders {
            guard let entries = try? fileManager.contentsOfDirectory(atPath: folder) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let path = folder + "/" + entry
                guard let bundle = Bundle(path: path), let id = bundle.bundleIdentifier else { continue }
                var names = [String(entry.dropLast(4)), fileManager.displayName(atPath: path)]
                for key in ["CFBundleDisplayName", "CFBundleName"] {
                    if let value = bundle.localizedInfoDictionary?[key] as? String { names.append(value) }
                    if let value = bundle.infoDictionary?[key] as? String { names.append(value) }
                }
                for name in names {
                    let key = name.replacingOccurrences(of: ".app", with: "").lowercased()
                    if index[key] == nil { index[key] = id }
                }
            }
        }
        return index
    }
}

// MARK: - Messages fallback

/// Sends an iMessage / SMS reply from a Messages notification.
///
/// The notification title is the conversation: a group's name, or the contact's name for
/// a one-to-one chat. The script tries the group chat first, then the participant.
///
/// Security: the script is a constant handler; names and text are passed as Apple Event
/// parameters, never spliced into source code, so they cannot inject script.
enum MessagesSender {
    private static let source = """
    on sendMessage(theConversation, theSender, theText)
        tell application "Messages"
            try
                set groupChats to (every chat whose name is theConversation)
                if (count of groupChats) > 0 then
                    send theText to item 1 of groupChats
                    return true
                end if
            end try
            set matches to {}
            try
                set matches to (every participant whose full name is theConversation)
            end try
            if (count of matches) is 0 then
                try
                    set matches to (every participant whose name is theConversation)
                end try
            end if
            if (count of matches) is 0 then
                try
                    set matches to (every participant whose handle is theConversation)
                end try
            end if
            if (count of matches) is 0 and theSender is not "" then
                try
                    set matches to (every participant whose full name is theSender)
                end try
            end if
            if (count of matches) is 0 then return false
            send theText to item 1 of matches
            return true
        end tell
    end sendMessage
    """

    static func send(_ text: String, conversation: String, sender: String) async -> Bool {
        await withCheckedContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(returning: run(text: text, conversation: conversation, sender: sender))
            }
        }
    }

    // OpenScripting four-char codes ('ascr', 'psbr', 'snam'), to avoid importing Carbon.
    private static let appleScriptSuite: AEEventClass = 0x6173_6372
    private static let subroutineEvent: AEEventID = 0x7073_6272
    private static let subroutineName: AEKeyword = 0x736E_616D

    private static func run(text: String, conversation: String, sender: String) -> Bool {
        guard let script = NSAppleScript(source: source) else { return false }
        var error: NSDictionary?
        guard script.compileAndReturnError(&error) else { return false }

        let parameters = NSAppleEventDescriptor.list()
        parameters.insert(NSAppleEventDescriptor(string: conversation), at: 1)
        parameters.insert(NSAppleEventDescriptor(string: sender), at: 2)
        parameters.insert(NSAppleEventDescriptor(string: text), at: 3)

        let target = NSAppleEventDescriptor(processIdentifier: ProcessInfo.processInfo.processIdentifier)
        let event = NSAppleEventDescriptor(eventClass: appleScriptSuite,
                                           eventID: subroutineEvent,
                                           targetDescriptor: target,
                                           returnID: AEReturnID(kAutoGenerateReturnID),
                                           transactionID: AETransactionID(kAnyTransactionID))
        event.setParam(NSAppleEventDescriptor(string: "sendmessage"), forKeyword: subroutineName)
        event.setParam(parameters, forKeyword: keyDirectObject)

        let result = script.executeAppleEvent(event, error: &error)
        if let error {
            Logger(subsystem: "io.github.islet.Islet", category: "notifications")
                .error("Messages script error \(error[NSAppleScript.errorNumber] as? Int ?? 0, privacy: .public): \(error[NSAppleScript.errorMessage] as? String ?? "", privacy: .public)")
            return false
        }
        return result.booleanValue
    }
}
