import AppKit
import EventKit

/// Calendar events via EventKit. Access is only requested when the user taps
/// "Autoriser" in the island — never automatically at launch.
@MainActor
final class CalendarService: ObservableObject {
    struct Event: Identifiable, Equatable {
        let id: String
        let title: String
        let start: Date
        let end: Date
        let isAllDay: Bool
        let color: NSColor
        let location: String?

        func isOngoing(at date: Date = Date()) -> Bool { !isAllDay && start <= date && date < end }
    }

    enum Access { case notDetermined, granted, denied }

    @Published private(set) var access: Access
    @Published private(set) var selectedDay: Date
    @Published private(set) var events: [Event] = []

    /// An event starts in a few minutes.
    var onUpcoming: (@MainActor (Event) -> Void)?

    private let store = EKEventStore()
    private var alertTimer: Timer?
    private var alerted = Set<String>()
    private var observers: [NSObjectProtocol] = []
    private static let alertLeadTime: TimeInterval = 5 * 60

    init() {
        access = Self.currentAccess()
        selectedDay = Calendar.current.startOfDay(for: Date())

        observers.append(NotificationCenter.default.addObserver(forName: .EKEventStoreChanged, object: store, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.reload() }
        })
        observers.append(NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.selectedDay = Calendar.current.startOfDay(for: Date())
                self.reload()
            }
        })
        reload()
    }

    static func currentAccess() -> Access {
        switch EKEventStore.authorizationStatus(for: .event) {
        case .fullAccess: .granted
        case .notDetermined: .notDetermined
        default: .denied
        }
    }

    // MARK: - Public API

    var weekDays: [Date] {
        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let start = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: $0, to: start) }
    }

    func select(_ day: Date) {
        selectedDay = Calendar.current.startOfDay(for: day)
        reload()
    }

    func requestAccess() {
        NSApp.activate()
        Task {
            let granted = (try? await store.requestFullAccessToEvents()) ?? false
            access = granted ? .granted : Self.currentAccess()
            reload()
        }
    }

    func openPrivacySettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Calendars") else { return }
        NSWorkspace.shared.open(url)
    }

    func openCalendarApp() {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.apple.iCal") else { return }
        NSWorkspace.shared.openApplication(at: url, configuration: NSWorkspace.OpenConfiguration())
    }

    func reload() {
        guard access == .granted else {
            events = []
            return
        }
        let calendar = Calendar.current
        guard let end = calendar.date(byAdding: .day, value: 1, to: selectedDay) else { return }
        let predicate = store.predicateForEvents(withStart: selectedDay, end: end, calendars: nil)
        events = store.events(matching: predicate)
            .sorted { lhs, rhs in
                if lhs.isAllDay != rhs.isAllDay { return lhs.isAllDay }
                return lhs.startDate < rhs.startDate
            }
            .map(Self.makeEvent)
        scheduleAlert()
    }

    // MARK: - Upcoming event alert

    /// One-shot timer aimed at the next event start (minus the lead time): no polling.
    private func scheduleAlert() {
        alertTimer?.invalidate()
        alertTimer = nil
        guard access == .granted else { return }

        let now = Date()
        let predicate = store.predicateForEvents(withStart: now, end: now.addingTimeInterval(24 * 3600), calendars: nil)
        let next = store.events(matching: predicate)
            .filter { !$0.isAllDay && $0.startDate > now }
            .map(Self.makeEvent)
            .filter { !alerted.contains($0.id) }
            .min { $0.start < $1.start }
        guard let next else { return }

        let fireDate = max(next.start.addingTimeInterval(-Self.alertLeadTime), now.addingTimeInterval(1))
        let timer = Timer(fire: fireDate, interval: 0, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self else { return }
                self.alerted.insert(next.id)
                if Preferences.bool(Preferences.Key.showCalendarAlerts) { self.onUpcoming?(next) }
                self.scheduleAlert()
            }
        }
        timer.tolerance = 5
        RunLoop.main.add(timer, forMode: .common)
        alertTimer = timer
    }

    private static func makeEvent(_ event: EKEvent) -> Event {
        Event(
            id: "\(event.calendarItemIdentifier)-\(event.startDate.timeIntervalSince1970)",
            title: event.title?.isEmpty == false ? event.title : "Sans titre",
            start: event.startDate,
            end: event.endDate,
            isAllDay: event.isAllDay,
            color: event.calendar.map { NSColor(cgColor: $0.cgColor) ?? .systemBlue } ?? .systemBlue,
            location: event.location
        )
    }
}

#if DEBUG
extension CalendarService {
    /// Used by the `--snapshot` / `--readme-shots` developer modes only.
    func debugInject(_ sample: [Event]) {
        access = .granted
        events = sample
    }
}
#endif
