import Foundation

/// User preferences, stored in UserDefaults.
enum Preferences {
    enum Key {
        static let showMedia = "showMediaActivity"
        static let showTrackPeek = "showTrackPeek"
        static let notifications = "notificationsEnabled"
        static let showNotificationPeek = "showNotificationPeek"
        static let showVolumeHUD = "showVolumeHUD"
        static let showBattery = "showBatteryActivity"
        static let showAudioDevice = "showAudioDeviceActivity"
        static let showCalendarAlerts = "showCalendarAlerts"
        static let showOnLockScreen = "showOnLockScreen"
        static let openOnHover = "openOnHover"
        static let hapticFeedback = "hapticFeedback"
        static let showOnScreensWithoutNotch = "showOnScreensWithoutNotch"
        static let swipeGestures = "swipeGestures"
        static let autoCheckUpdates = "autoCheckUpdates"
        static let lastAnnouncedUpdate = "lastAnnouncedUpdate"

        // Appearance
        static let appearance = "appearance"
        static let material = "islandMaterial"
        static let islandSize = "islandSize"
        static let animationSpeed = "animationSpeed"
        static let accent = "accentColor"
        static let islandShadow = "islandShadow"
        static let glowBorder = "glowBorder"
        static let showNotificationsTab = "showNotificationsTab"
        static let showTimerTab = "showTimerTab"
        static let showShelfTab = "showShelfTab"
        static let showCaptureTab = "showCaptureTab"
        static let showNotesTab = "showNotesTab"

        // Notes
        static let quickNoteShortcut = "quickNoteShortcut"

        // Screen capture
        static let captureDelay = "captureDelay"
        static let captureToClipboard = "captureToClipboard"
        static let captureCursor = "captureCursor"
        static let captureClicks = "captureClicks"
        static let captureMicrophone = "captureMicrophone"
    }

    static func registerDefaults() {
        UserDefaults.standard.register(defaults: [
            Key.showMedia: true,
            Key.showTrackPeek: true,
            Key.notifications: true,
            Key.showNotificationPeek: true,
            Key.showVolumeHUD: true,
            Key.showBattery: true,
            Key.showAudioDevice: true,
            Key.showCalendarAlerts: true,
            Key.showOnLockScreen: true,
            Key.openOnHover: false,
            Key.hapticFeedback: true,
            Key.showOnScreensWithoutNotch: true,
            Key.swipeGestures: true,
            Key.autoCheckUpdates: true,
            Key.appearance: ThemeAppearance.dark.rawValue,
            Key.material: IslandMaterial.solid.rawValue,
            Key.islandSize: IslandSize.standard.rawValue,
            Key.animationSpeed: AnimationSpeed.standard.rawValue,
            Key.accent: AccentChoice.artwork.rawValue,
            Key.islandShadow: true,
            Key.glowBorder: false,
            Key.showNotificationsTab: true,
            Key.showTimerTab: true,
            Key.showShelfTab: true,
            Key.showCaptureTab: true,
            Key.showNotesTab: true,
            Key.quickNoteShortcut: QuickNoteShortcut.controlOptionN.rawValue,
            Key.captureDelay: 0,
            Key.captureToClipboard: false,
            Key.captureCursor: false,
            Key.captureClicks: false,
            Key.captureMicrophone: false,
        ])
    }

    static func bool(_ key: String) -> Bool {
        UserDefaults.standard.bool(forKey: key)
    }
}
