import AppKit

/// Makes a window visible above the lock screen.
///
/// macOS offers no public API for this, so we use the private SkyLight framework
/// (the same technique used by yabai, Alcove, boring.notch…): we create a window-server
/// space with a very high absolute level and move our window into it.
/// Symbols are resolved at runtime with `dlsym`; if Apple removes or renames them,
/// this silently returns `false` and the app keeps working normally.
/// It can be disabled in Settings ("Afficher sur l'écran verrouillé").
enum SkyLight {
    private typealias MainConnectionID = @convention(c) () -> Int32
    private typealias SpaceCreate = @convention(c) (Int32, Int32, Int32) -> UInt64
    private typealias SpaceSetAbsoluteLevel = @convention(c) (Int32, UInt64, Int32) -> Int32
    private typealias ShowSpaces = @convention(c) (Int32, CFArray) -> Int32
    private typealias SpaceAddWindowsAndRemoveFromSpaces = @convention(c) (Int32, UInt64, CFArray, Int32) -> Int32

    private static let frameworkPath = "/System/Library/PrivateFrameworks/SkyLight.framework/Versions/A/SkyLight"
    private static let lockScreenLevel: Int32 = 400

    @MainActor private static var spaceID: UInt64?

    @MainActor
    static func moveToLockScreenSpace(_ window: NSWindow) -> Bool {
        guard let handle = dlopen(frameworkPath, RTLD_NOW) else { return false }

        func symbol<T>(_ name: String, _ type: T.Type) -> T? {
            guard let pointer = dlsym(handle, name) else { return nil }
            return unsafeBitCast(pointer, to: type)
        }

        guard
            let mainConnection = symbol("SLSMainConnectionID", MainConnectionID.self),
            let spaceCreate = symbol("SLSSpaceCreate", SpaceCreate.self),
            let setLevel = symbol("SLSSpaceSetAbsoluteLevel", SpaceSetAbsoluteLevel.self),
            let showSpaces = symbol("SLSShowSpaces", ShowSpaces.self),
            let addWindows = symbol("SLSSpaceAddWindowsAndRemoveFromSpaces", SpaceAddWindowsAndRemoveFromSpaces.self)
        else { return false }

        let connection = mainConnection()
        let space: UInt64
        if let existing = spaceID {
            space = existing
        } else {
            space = spaceCreate(connection, 1, 0)
            guard space != 0 else { return false }
            _ = setLevel(connection, space, lockScreenLevel)
            _ = showSpaces(connection, [NSNumber(value: space)] as CFArray)
            spaceID = space
        }

        let windows = [NSNumber(value: window.windowNumber)] as CFArray
        return addWindows(connection, space, windows, 7) == 0
    }
}
