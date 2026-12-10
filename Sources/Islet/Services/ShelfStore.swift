import AppKit

/// Temporary file shelf ("Étagère"). Items live in memory only: nothing is copied,
/// persisted or uploaded, and the shelf is empty again after Islet quits.
@MainActor
final class ShelfStore: ObservableObject {
    struct Item: Identifiable, Equatable {
        let id = UUID()
        let url: URL
        let name: String
        let icon: NSImage
    }

    @Published private(set) var items: [Item] = []

    private static let maxItems = 40

    @discardableResult
    func add(_ urls: [URL]) -> Bool {
        var added = false
        for url in urls where url.isFileURL {
            let standardized = url.standardizedFileURL
            guard !items.contains(where: { $0.url == standardized }),
                  FileManager.default.fileExists(atPath: standardized.path) else { continue }
            let icon = NSWorkspace.shared.icon(forFile: standardized.path)
            items.append(Item(url: standardized, name: standardized.lastPathComponent, icon: icon))
            added = true
        }
        if items.count > Self.maxItems { items.removeFirst(items.count - Self.maxItems) }
        return added
    }

    func remove(_ item: Item) {
        items.removeAll { $0.id == item.id }
    }

    func clear() {
        items.removeAll()
    }

    func open(_ item: Item) {
        NSWorkspace.shared.open(item.url)
    }

    func reveal(_ item: Item) {
        NSWorkspace.shared.activateFileViewerSelecting([item.url])
    }

    func airDrop(_ items: [Item]) {
        guard !items.isEmpty, let service = NSSharingService(named: .sendViaAirDrop) else { return }
        let urls = items.map(\.url)
        if service.canPerform(withItems: urls) {
            NSApp.activate()
            service.perform(withItems: urls)
        }
    }
}
