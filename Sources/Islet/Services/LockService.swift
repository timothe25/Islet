import Foundation

/// Observes the screen lock state through the system's public distributed notifications.
@MainActor
final class LockService: ObservableObject {
    @Published private(set) var isLocked = false

    private var observers: [NSObjectProtocol] = []

    init() {
        let center = DistributedNotificationCenter.default()
        let pairs: [(String, Bool)] = [("com.apple.screenIsLocked", true), ("com.apple.screenIsUnlocked", false)]
        for (name, locked) in pairs {
            let token = center.addObserver(forName: Notification.Name(name), object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated { self?.isLocked = locked }
            }
            observers.append(token)
        }
    }
}
