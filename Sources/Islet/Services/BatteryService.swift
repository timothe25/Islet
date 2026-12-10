import Foundation
import IOKit.ps

/// Battery state from IOKit power-source notifications (event driven, no polling).
@MainActor
final class BatteryService: ObservableObject {
    enum Event { case pluggedIn, lowBattery }

    @Published private(set) var hasBattery = false
    @Published private(set) var level = 100
    @Published private(set) var isCharging = false
    @Published private(set) var isPluggedIn = false

    var onEvent: (@MainActor (Event) -> Void)?

    private var runLoopSource: CFRunLoopSource?
    private var warnedLow = false
    private static let lowThreshold = 20

    init() {
        read(notify: false)
        let context = Unmanaged.passUnretained(self).toOpaque()
        let callback: IOPowerSourceCallbackType = { context in
            guard let context else { return }
            let service = Unmanaged<BatteryService>.fromOpaque(context).takeUnretainedValue()
            MainActor.assumeIsolated { service.read(notify: true) }
        }
        if let source = IOPSNotificationCreateRunLoopSource(callback, context)?.takeRetainedValue() {
            CFRunLoopAddSource(CFRunLoopGetMain(), source, .defaultMode)
            runLoopSource = source
        }
    }

    private func read(notify: Bool) {
        guard let info = IOPSCopyPowerSourcesInfo()?.takeRetainedValue(),
              let list = IOPSCopyPowerSourcesList(info)?.takeRetainedValue() as? [CFTypeRef] else { return }

        for source in list {
            guard let description = IOPSGetPowerSourceDescription(info, source)?.takeUnretainedValue() as? [String: Any],
                  description[kIOPSTypeKey] as? String == kIOPSInternalBatteryType else { continue }

            let current = description[kIOPSCurrentCapacityKey] as? Int ?? 0
            let max = description[kIOPSMaxCapacityKey] as? Int ?? 100
            let newLevel = max > 0 ? Int((Double(current) / Double(max) * 100).rounded()) : current
            let pluggedIn = description[kIOPSPowerSourceStateKey] as? String == kIOPSACPowerValue
            let charging = description[kIOPSIsChargingKey] as? Bool ?? false

            let wasPluggedIn = isPluggedIn
            hasBattery = true
            level = newLevel
            isPluggedIn = pluggedIn
            isCharging = charging

            guard notify else { return }
            if pluggedIn && !wasPluggedIn {
                onEvent?(.pluggedIn)
            }
            if !pluggedIn && newLevel <= Self.lowThreshold && !warnedLow {
                warnedLow = true
                onEvent?(.lowBattery)
            }
            if pluggedIn || newLevel > Self.lowThreshold + 5 { warnedLow = false }
            return
        }
        hasBattery = false
    }
}

#if DEBUG
extension BatteryService {
    /// Used by the `--readme-shots` developer mode only.
    func debugInject(level: Int, charging: Bool = false) {
        hasBattery = true
        self.level = level
        isCharging = charging
        isPluggedIn = charging
    }
}
#endif
