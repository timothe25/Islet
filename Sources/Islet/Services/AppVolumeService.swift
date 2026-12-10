import AppKit

/// Per-app volume for the music players (their own "sound volume" setting) and the system
/// alert volume. macOS has no public per-app mixer, so only apps that expose their volume
/// through scripting are listed.
///
/// Security: same rules as everywhere else, constant scripts; the only dynamic value is a
/// clamped integer. Values are read when the panel opens, never polled.
@MainActor
final class AppVolumeService: ObservableObject {
    struct AppVolume: Identifiable, Equatable {
        let id: String
        let name: String
        var level: Double
        var muted: Bool
    }

    @Published private(set) var apps: [AppVolume] = []
    @Published private(set) var alertVolume: Double = 0.5

    private let runner = AppleScriptRunner()
    /// Volume to restore when un-muting, per app.
    private var restoreLevels: [String: Double] = [:]
    /// Latest value waiting to be sent, per target: slider drags send one value per beat.
    private var pending: [String: DispatchWorkItem] = [:]

    func refresh() {
        let running = NowPlayingService.Player.allCases.filter(\.isRunning)
        apps.removeAll { app in !running.contains { $0.rawValue == app.id } }
        for player in running {
            runner.run(player.script("return sound volume")) { [weak self] result in
                guard let self, let value = result?.int32Value else { return }
                let level = Double(value) / 100
                let muted = level == 0 && self.restoreLevels[player.rawValue] != nil
                let entry = AppVolume(id: player.rawValue, name: player.displayName, level: level, muted: muted)
                if let index = self.apps.firstIndex(where: { $0.id == player.rawValue }) {
                    self.apps[index] = entry
                } else {
                    self.apps.append(entry)
                }
            }
        }
        runner.run("return alert volume of (get volume settings)") { [weak self] result in
            guard let value = result?.int32Value else { return }
            self?.alertVolume = Double(value) / 100
        }
    }

    func setLevel(_ level: Double, for id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }),
              let player = NowPlayingService.Player(rawValue: id) else { return }
        apps[index].level = level
        apps[index].muted = false
        restoreLevels[id] = nil
        send(key: id, script: player.script("set sound volume to \(Self.percent(level))"))
    }

    func toggleMute(_ id: String) {
        guard let index = apps.firstIndex(where: { $0.id == id }),
              let player = NowPlayingService.Player(rawValue: id) else { return }
        if apps[index].muted {
            let level = restoreLevels.removeValue(forKey: id) ?? 0.5
            apps[index].level = level
            apps[index].muted = false
            send(key: id, script: player.script("set sound volume to \(Self.percent(level))"))
        } else {
            restoreLevels[id] = apps[index].level
            apps[index].muted = true
            send(key: id, script: player.script("set sound volume to 0"))
        }
    }

    func setAlertVolume(_ level: Double) {
        alertVolume = level
        send(key: "alert", script: "set volume alert volume \(Self.percent(level))")
    }

    /// Plays the alert sound at the current alert volume (feedback after a change).
    func previewAlert() {
        NSSound.beep()
    }

    private func send(key: String, script: String) {
        pending[key]?.cancel()
        let work = DispatchWorkItem { [weak self] in
            MainActor.assumeIsolated { self?.runner.run(script, cacheable: false) }
        }
        pending[key] = work
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: work)
    }

    private static func percent(_ level: Double) -> Int {
        Int((min(max(level, 0), 1) * 100).rounded())
    }
}

#if DEBUG
extension AppVolumeService {
    func debugInject(_ sample: [AppVolume], alert: Double) {
        apps = sample
        alertVolume = alert
    }
}
#endif
