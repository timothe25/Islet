import AudioToolbox
import CoreAudio
import Foundation

/// System output volume through public CoreAudio APIs. Fully event driven:
/// property listeners fire when the volume, the mute state or the output device changes.
@MainActor
final class VolumeService: ObservableObject {
    @Published private(set) var level: Float = 0
    @Published private(set) var isMuted = false
    @Published private(set) var isAvailable = false
    @Published private(set) var deviceName = ""

    /// Volume changed from outside Islet (keyboard keys, Control Center…).
    var onExternalChange: (@MainActor (Float, Bool) -> Void)?
    /// Default output device changed (e.g. AirPods connected). Name + SF Symbol.
    var onDeviceChange: (@MainActor (String, String) -> Void)?

    private var deviceID = AudioObjectID(kAudioObjectUnknown)
    private var deviceListener: AudioObjectPropertyListenerBlock?
    private var ignoreExternalUntil = Date.distantPast

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static let volumeAddress = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeOutput)
    private static let muteAddress = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeOutput)

    init() {
        var defaultDevice = Self.address(kAudioHardwarePropertyDefaultOutputDevice)
        AudioObjectAddPropertyListenerBlock(AudioObjectID(kAudioObjectSystemObject), &defaultDevice, .main) { [weak self] _, _ in
            MainActor.assumeIsolated { self?.bindDefaultDevice(notify: true) }
        }
        bindDefaultDevice(notify: false)
    }

    // MARK: - Public API

    func setLevel(_ value: Float) {
        let clamped = min(max(value, 0), 1)
        ignoreExternalUntil = Date().addingTimeInterval(0.5)
        var address = Self.volumeAddress
        var settable: DarwinBoolean = false
        guard AudioObjectIsPropertySettable(deviceID, &address, &settable) == noErr, settable.boolValue else { return }
        var volume = Float32(clamped)
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        level = clamped
        if isMuted && clamped > 0 { setMuted(false) }
    }

    func toggleMute() { setMuted(!isMuted) }

    func setMuted(_ muted: Bool) {
        ignoreExternalUntil = Date().addingTimeInterval(0.5)
        var address = Self.muteAddress
        guard AudioObjectHasProperty(deviceID, &address) else { return }
        var value: UInt32 = muted ? 1 : 0
        AudioObjectSetPropertyData(deviceID, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        isMuted = muted
    }

    // MARK: - Device binding

    private func bindDefaultDevice(notify: Bool) {
        let newDevice = Self.defaultOutputDevice()
        guard newDevice != deviceID else { return }
        removeDeviceListeners()
        deviceID = newDevice
        guard deviceID != kAudioObjectUnknown else {
            isAvailable = false
            return
        }

        let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
            MainActor.assumeIsolated { self?.readValues(external: true) }
        }
        for var address in [Self.volumeAddress, Self.muteAddress] where AudioObjectHasProperty(deviceID, &address) {
            AudioObjectAddPropertyListenerBlock(deviceID, &address, .main, listener)
        }
        deviceListener = listener
        readValues(external: false)

        deviceName = Self.name(of: deviceID)
        if notify { onDeviceChange?(deviceName, Self.symbol(for: deviceID, name: deviceName)) }
    }

    private func removeDeviceListeners() {
        guard let listener = deviceListener, deviceID != kAudioObjectUnknown else { return }
        for var address in [Self.volumeAddress, Self.muteAddress] {
            AudioObjectRemovePropertyListenerBlock(deviceID, &address, .main, listener)
        }
        deviceListener = nil
    }

    private func readValues(external: Bool) {
        var newLevel = level
        var newMuted = isMuted

        var address = Self.volumeAddress
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        let hasVolume = AudioObjectHasProperty(deviceID, &address)
            && AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &volume) == noErr
        if hasVolume { newLevel = volume }

        address = Self.muteAddress
        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(deviceID, &address),
           AudioObjectGetPropertyData(deviceID, &address, 0, nil, &size, &mute) == noErr {
            newMuted = mute != 0
        }

        let changed = abs(newLevel - level) > 0.001 || newMuted != isMuted
        isAvailable = hasVolume
        level = newLevel
        isMuted = newMuted
        if external && changed && Date() > ignoreExternalUntil {
            onExternalChange?(newLevel, newMuted)
        }
    }

    // MARK: - CoreAudio helpers

    private static func defaultOutputDevice() -> AudioObjectID {
        var address = address(kAudioHardwarePropertyDefaultOutputDevice)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        let status = AudioObjectGetPropertyData(AudioObjectID(kAudioObjectSystemObject), &address, 0, nil, &size, &device)
        return status == noErr ? device : AudioObjectID(kAudioObjectUnknown)
    }

    static func name(of device: AudioObjectID) -> String {
        var address = address(kAudioObjectPropertyName)
        var name: Unmanaged<CFString>?
        var size = UInt32(MemoryLayout<Unmanaged<CFString>?>.size)
        guard AudioObjectGetPropertyData(device, &address, 0, nil, &size, &name) == noErr,
              let value = name?.takeRetainedValue() else { return "" }
        return value as String
    }

    static func symbol(for device: AudioObjectID, name: String) -> String {
        let lowered = name.lowercased()
        if lowered.contains("airpods max") { return "airpods.max" }
        if lowered.contains("airpods pro") { return "airpods.pro" }
        if lowered.contains("airpods") { return "airpods" }
        if lowered.contains("beats") { return "beats.headphones" }

        var address = address(kAudioDevicePropertyTransportType)
        var transport: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        switch transport {
        case kAudioDeviceTransportTypeBuiltIn: return "laptopcomputer"
        case kAudioDeviceTransportTypeBluetooth, kAudioDeviceTransportTypeBluetoothLE: return "headphones"
        case kAudioDeviceTransportTypeHDMI, kAudioDeviceTransportTypeDisplayPort: return "tv"
        case kAudioDeviceTransportTypeAirPlay: return "airplayaudio"
        default: return "hifispeaker.fill"
        }
    }
}

#if DEBUG
extension VolumeService {
    /// Used by the `--readme-shots` developer mode only.
    func debugInject(level: Float, muted: Bool = false) {
        self.level = level
        isMuted = muted
        isAvailable = true
    }
}
#endif
