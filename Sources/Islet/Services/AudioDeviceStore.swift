import AudioToolbox
import CoreAudio
import Foundation

/// Audio devices (outputs and inputs), the default ones, and the microphone level, through
/// public CoreAudio APIs. Event driven: listeners fire when devices appear or disappear,
/// when the default device changes, or when the input level changes.
@MainActor
final class AudioDeviceStore: ObservableObject {
    struct Device: Identifiable, Equatable {
        let id: AudioObjectID
        let name: String
        let symbol: String
    }

    @Published private(set) var outputs: [Device] = []
    @Published private(set) var inputs: [Device] = []
    @Published private(set) var defaultOutput = AudioObjectID(kAudioObjectUnknown)
    @Published private(set) var defaultInput = AudioObjectID(kAudioObjectUnknown)
    @Published private(set) var inputLevel: Float = 0
    @Published private(set) var inputMuted = false
    @Published private(set) var inputAdjustable = false

    private let system = AudioObjectID(kAudioObjectSystemObject)
    private var inputListener: AudioObjectPropertyListenerBlock?
    private var boundInput = AudioObjectID(kAudioObjectUnknown)

    private static func address(_ selector: AudioObjectPropertySelector,
                                _ scope: AudioObjectPropertyScope = kAudioObjectPropertyScopeGlobal) -> AudioObjectPropertyAddress {
        AudioObjectPropertyAddress(mSelector: selector, mScope: scope, mElement: kAudioObjectPropertyElementMain)
    }

    private static let inputVolume = address(kAudioHardwareServiceDeviceProperty_VirtualMainVolume, kAudioDevicePropertyScopeInput)
    private static let inputMute = address(kAudioDevicePropertyMute, kAudioDevicePropertyScopeInput)

    init() {
        for selector in [kAudioHardwarePropertyDevices, kAudioHardwarePropertyDefaultOutputDevice,
                         kAudioHardwarePropertyDefaultInputDevice] {
            var address = Self.address(selector)
            AudioObjectAddPropertyListenerBlock(system, &address, .main) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.refresh() }
            }
        }
        refresh()
    }

    // MARK: - Public API

    func setDefaultOutput(_ device: AudioObjectID) {
        setDefault(device, selector: kAudioHardwarePropertyDefaultOutputDevice)
        // System sounds follow the main output, as when chosen in Control Center.
        setDefault(device, selector: kAudioHardwarePropertyDefaultSystemOutputDevice)
    }

    func setDefaultInput(_ device: AudioObjectID) {
        setDefault(device, selector: kAudioHardwarePropertyDefaultInputDevice)
    }

    func setInputLevel(_ value: Float) {
        var address = Self.inputVolume
        var volume = Float32(min(max(value, 0), 1))
        guard AudioObjectHasProperty(defaultInput, &address) else { return }
        AudioObjectSetPropertyData(defaultInput, &address, 0, nil, UInt32(MemoryLayout<Float32>.size), &volume)
        inputLevel = volume
        if inputMuted && volume > 0 { toggleInputMute() }
    }

    func toggleInputMute() {
        var address = Self.inputMute
        guard AudioObjectHasProperty(defaultInput, &address) else { return }
        var value: UInt32 = inputMuted ? 0 : 1
        AudioObjectSetPropertyData(defaultInput, &address, 0, nil, UInt32(MemoryLayout<UInt32>.size), &value)
        inputMuted = value != 0
    }

    // MARK: - Reading

    private func refresh() {
        let all = deviceIDs()
        outputs = all.filter { hasStreams($0, scope: kAudioDevicePropertyScopeOutput) && !isHidden($0) }.map(makeDevice)
        inputs = all.filter { hasStreams($0, scope: kAudioDevicePropertyScopeInput) && !isHidden($0) }
            .map { device in
                let base = makeDevice(device)
                // Microphones: the device's own glyph for headsets, a mic otherwise.
                let symbol = base.symbol.hasPrefix("airpods") || base.symbol.contains("headphones") ? base.symbol : "mic.fill"
                return Device(id: base.id, name: base.name, symbol: symbol)
            }
        defaultOutput = defaultDevice(kAudioHardwarePropertyDefaultOutputDevice)
        defaultInput = defaultDevice(kAudioHardwarePropertyDefaultInputDevice)
        bindInput()
    }

    private func bindInput() {
        if boundInput != defaultInput, let listener = inputListener, boundInput != kAudioObjectUnknown {
            for var address in [Self.inputVolume, Self.inputMute] {
                AudioObjectRemovePropertyListenerBlock(boundInput, &address, .main, listener)
            }
            inputListener = nil
        }
        if inputListener == nil, defaultInput != kAudioObjectUnknown {
            let listener: AudioObjectPropertyListenerBlock = { [weak self] _, _ in
                MainActor.assumeIsolated { self?.readInput() }
            }
            for var address in [Self.inputVolume, Self.inputMute] where AudioObjectHasProperty(defaultInput, &address) {
                AudioObjectAddPropertyListenerBlock(defaultInput, &address, .main, listener)
            }
            inputListener = listener
            boundInput = defaultInput
        }
        readInput()
    }

    private func readInput() {
        var address = Self.inputVolume
        var volume = Float32(0)
        var size = UInt32(MemoryLayout<Float32>.size)
        var settable: DarwinBoolean = false
        inputAdjustable = AudioObjectHasProperty(defaultInput, &address)
            && AudioObjectIsPropertySettable(defaultInput, &address, &settable) == noErr && settable.boolValue
        if AudioObjectGetPropertyData(defaultInput, &address, 0, nil, &size, &volume) == noErr { inputLevel = volume }

        address = Self.inputMute
        var mute: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectHasProperty(defaultInput, &address),
           AudioObjectGetPropertyData(defaultInput, &address, 0, nil, &size, &mute) == noErr {
            inputMuted = mute != 0
        } else {
            inputMuted = false
        }
    }

    private func makeDevice(_ id: AudioObjectID) -> Device {
        let name = VolumeService.name(of: id)
        return Device(id: id, name: name.isEmpty ? "Appareil audio" : name, symbol: VolumeService.symbol(for: id, name: name))
    }

    private func deviceIDs() -> [AudioObjectID] {
        var address = Self.address(kAudioHardwarePropertyDevices)
        var size: UInt32 = 0
        guard AudioObjectGetPropertyDataSize(system, &address, 0, nil, &size) == noErr, size > 0 else { return [] }
        var ids = [AudioObjectID](repeating: 0, count: Int(size) / MemoryLayout<AudioObjectID>.size)
        guard AudioObjectGetPropertyData(system, &address, 0, nil, &size, &ids) == noErr else { return [] }
        return ids
    }

    private func hasStreams(_ device: AudioObjectID, scope: AudioObjectPropertyScope) -> Bool {
        var address = Self.address(kAudioDevicePropertyStreams, scope)
        var size: UInt32 = 0
        return AudioObjectGetPropertyDataSize(device, &address, 0, nil, &size) == noErr && size > 0
    }

    /// Aggregate / private helper devices created by other apps shouldn't be offered.
    private func isHidden(_ device: AudioObjectID) -> Bool {
        var address = Self.address(kAudioDevicePropertyIsHidden)
        var hidden: UInt32 = 0
        var size = UInt32(MemoryLayout<UInt32>.size)
        if AudioObjectGetPropertyData(device, &address, 0, nil, &size, &hidden) == noErr, hidden != 0 { return true }
        address = Self.address(kAudioDevicePropertyTransportType)
        var transport: UInt32 = 0
        size = UInt32(MemoryLayout<UInt32>.size)
        AudioObjectGetPropertyData(device, &address, 0, nil, &size, &transport)
        return transport == kAudioDeviceTransportTypeAggregate && VolumeService.name(of: device).hasPrefix("CADefault")
    }

    private func defaultDevice(_ selector: AudioObjectPropertySelector) -> AudioObjectID {
        var address = Self.address(selector)
        var device = AudioObjectID(kAudioObjectUnknown)
        var size = UInt32(MemoryLayout<AudioObjectID>.size)
        AudioObjectGetPropertyData(system, &address, 0, nil, &size, &device)
        return device
    }

    private func setDefault(_ device: AudioObjectID, selector: AudioObjectPropertySelector) {
        var address = Self.address(selector)
        var value = device
        AudioObjectSetPropertyData(system, &address, 0, nil, UInt32(MemoryLayout<AudioObjectID>.size), &value)
    }
}
