import AppKit
import Carbon.HIToolbox

/// Shortcut that opens a quick note from any app.
enum QuickNoteShortcut: String, CaseIterable, Identifiable {
    case controlOptionN, optionCommandN, controlOptionCommandN, off
    var id: Self { self }

    var symbols: String? {
        switch self {
        case .optionCommandN: "⌥⌘N"
        case .controlOptionN: "⌃⌥N"
        case .controlOptionCommandN: "⌃⌥⌘N"
        case .off: nil
        }
    }

    var title: String { symbols ?? "Aucun" }

    fileprivate var carbonModifiers: UInt32? {
        switch self {
        case .optionCommandN: UInt32(optionKey | cmdKey)
        case .controlOptionN: UInt32(controlKey | optionKey)
        case .controlOptionCommandN: UInt32(controlKey | optionKey | cmdKey)
        case .off: nil
        }
    }

    /// For displaying the shortcut in a menu.
    var menuModifiers: NSEvent.ModifierFlags {
        switch self {
        case .optionCommandN: [.option, .command]
        case .controlOptionN: [.control, .option]
        case .controlOptionCommandN: [.control, .option, .command]
        case .off: []
        }
    }

    static var current: QuickNoteShortcut {
        UserDefaults.standard.string(forKey: Preferences.Key.quickNoteShortcut).flatMap(Self.init(rawValue:)) ?? .controlOptionN
    }
}

/// A system-wide shortcut, through the Carbon hot key API: it needs no Accessibility or
/// Input Monitoring permission (Islet never sees any other keystroke), and costs nothing
/// until the keys are pressed.
@MainActor
final class HotKeyService {
    private var hotKey: EventHotKeyRef?
    private var handler: EventHandlerRef?
    private var action: () -> Void = {}
    private(set) var registered: QuickNoteShortcut = .off

    func register(_ shortcut: QuickNoteShortcut, action: @escaping () -> Void) {
        self.action = action
        guard shortcut != registered else { return }
        unregister()
        guard let modifiers = shortcut.carbonModifiers else { return }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4953_4C54), id: 1) // "ISLT"
        let status = RegisterEventHotKey(UInt32(kVK_ANSI_N), modifiers, id, GetApplicationEventTarget(), 0, &hotKey)
        registered = status == noErr ? shortcut : .off
    }

    func unregister() {
        if let hotKey { UnregisterEventHotKey(hotKey) }
        hotKey = nil
        registered = .off
    }

    private func installHandlerIfNeeded() {
        guard handler == nil else { return }
        var spec = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let service = Unmanaged<HotKeyService>.fromOpaque(userData).takeUnretainedValue()
            // Carbon delivers hot keys on the main thread.
            MainActor.assumeIsolated { service.action() }
            return noErr
        }, 1, &spec, Unmanaged.passUnretained(self).toOpaque(), &handler)
    }
}
