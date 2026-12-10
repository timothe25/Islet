import Foundation

/// Runs AppleScript off the main thread, on a single serial queue.
///
/// Security: only constant scripts written in this codebase are executed. The only
/// dynamic value ever interpolated is a number (seek position), formatted with a
/// POSIX locale — no user- or network-provided string ever reaches a script.
final class AppleScriptRunner: @unchecked Sendable {
    private let queue = DispatchQueue(label: "app.islet.applescript", qos: .userInitiated)
    /// Compiled scripts, only touched from `queue`.
    private var cache: [String: NSAppleScript] = [:]

    func run(_ source: String,
             cacheable: Bool = true,
             completion: (@MainActor (NSAppleEventDescriptor?) -> Void)? = nil) {
        queue.async { [self] in
            let output = execute(source, cacheable: cacheable)
            guard let completion else { return }
            DispatchQueue.main.async {
                MainActor.assumeIsolated { completion(output) }
            }
        }
    }

    private func execute(_ source: String, cacheable: Bool) -> NSAppleEventDescriptor? {
        let script: NSAppleScript
        if let cached = cache[source] {
            script = cached
        } else {
            guard let compiled = NSAppleScript(source: source) else { return nil }
            var compileError: NSDictionary?
            guard compiled.compileAndReturnError(&compileError) else { return nil }
            if cacheable { cache[source] = compiled }
            script = compiled
        }
        var error: NSDictionary?
        let result = script.executeAndReturnError(&error)
        return error == nil ? result : nil
    }
}
