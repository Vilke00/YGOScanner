import Foundation
import SwiftData

/// Dated copies of the collection in Documents/Backups (Files app → DuelVault → Backups):
/// a copy of the database (everything: cards, folders, decks, wishlist, sales), which
/// "Find lost collection" can bring back, and a Sorted CSV of the cards and decks.
/// One backup per day, the newest 14 days are kept; an empty collection is never backed up.
enum AutoBackup {
    static let enabledKey = "autoBackup"
    static let lastKey = "autoBackupAt"
    static let storeName = "DuelVault.store"
    static let csvName = "DuelVault-Sorted.csv"
    static let keep = 14

    static var folder: URL {
        URL.documentsDirectory.appendingPathComponent("Backups", isDirectory: true)
    }

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var lastBackup: Date? {
        let t = UserDefaults.standard.double(forKey: lastKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// The CSV of the newest backup.
    static var latestCSV: URL? {
        days().lazy.map { $0.appendingPathComponent(csvName) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Called when the app goes to the background: backs up at most every 6 hours.
    @MainActor
    static func runIfDue(context: ModelContext, index: CardIndex) {
        guard isEnabled, !UITestSupport.isActive else { return }
        if let last = lastBackup, Date().timeIntervalSince(last) < 6 * 3600 { return }
        _ = try? run(context: context, index: index)
    }

    /// Writes today's backup (replacing an earlier one from today). Returns its folder, or nil when
    /// there is nothing to back up.
    @MainActor @discardableResult
    static func run(context: ModelContext, index: CardIndex) throws -> URL? {
        let items = try context.fetch(FetchDescriptor<CollectionItem>())
        let decks = try context.fetch(FetchDescriptor<Deck>())
        let wishlist = try context.fetchCount(FetchDescriptor<WishlistItem>())
        guard !items.isEmpty || !decks.isEmpty || wishlist > 0 else { return nil }
        try context.save()

        let fm = FileManager.default
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        let day = folder.appendingPathComponent(df.string(from: Date()), isDirectory: true)
        try? fm.removeItem(at: day)
        try fm.createDirectory(at: day, withIntermediateDirectories: true)

        // The database file and its journal; the journal's index (-shm) is rebuilt when it is opened.
        if let store = context.container.configurations.first?.url, !store.path.hasPrefix("/dev/"),
           fm.fileExists(atPath: store.path) {
            try fm.copyItem(at: store, to: day.appendingPathComponent(storeName))
            let wal = URL(fileURLWithPath: store.path + "-wal")
            if fm.fileExists(atPath: wal.path) {
                try fm.copyItem(at: wal, to: day.appendingPathComponent(storeName + "-wal"))
            }
        }

        let source = PriceSource(rawValue: UserDefaults.standard.string(forKey: PriceSource.storageKey) ?? "") ?? .cardmarket
        let csv = SortedCSV.export(items: items, decks: decks, index: index, source: source)
        try Data(csv.utf8).write(to: day.appendingPathComponent(csvName), options: .atomic)

        for old in days().dropFirst(keep) { try? fm.removeItem(at: old) }
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
        return day
    }

    /// Backup folders, newest first.
    static func days() -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }
}
