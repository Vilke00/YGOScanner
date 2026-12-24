import Foundation
import SwiftData
import CryptoKit
import UIKit

/// Backups of the collection, made every time you leave the app (when something changed since the
/// last one). Each backup is a folder named after its time and card count, e.g.
/// "2026-12-24 14-03-22 (468 cards)", holding a copy of the database (everything: cards, folders,
/// decks, wishlist, sales), which "Find lost collection" can bring back, and a Sorted CSV.
///
/// They are written to the app's Documents/Backups and, inside LiveContainer, also to
/// "DuelVault Backups" in LiveContainer's own folder: outside this app's data folder, so they
/// survive when LiveContainer starts the app in a new, empty one.
/// The newest `keep` backups are kept, plus always the one with the most cards.
/// An empty collection is never backed up.
enum AutoBackup {
    static let enabledKey = "autoBackup"
    static let lastKey = "autoBackupAt"
    static let keepKey = "autoBackupKeep"
    static let fingerprintKey = "autoBackupFingerprint"
    static let storeName = "DuelVault.store"
    static let csvName = "DuelVault-Sorted.csv"
    static let keepChoices = [10, 20, 30, 50]
    static let defaultKeep = 20

    static var isEnabled: Bool {
        UserDefaults.standard.object(forKey: enabledKey) as? Bool ?? true
    }

    static var keep: Int {
        let value = UserDefaults.standard.integer(forKey: keepKey)
        return value > 0 ? value : defaultKeep
    }

    static var lastBackup: Date? {
        let t = UserDefaults.standard.double(forKey: lastKey)
        return t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// The app's own Documents/Backups (Files → On My iPhone → DuelVault when installed normally).
    static var folder: URL {
        URL.documentsDirectory.appendingPathComponent("Backups", isDirectory: true)
    }

    /// Inside LiveContainer: "DuelVault Backups" next to LiveContainer's Data and Applications folders.
    static var outsideFolder: URL? {
        let home = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        guard let r = home.range(of: "/Data/Application/", options: .backwards) else { return nil }
        let root = URL(fileURLWithPath: String(home[..<r.lowerBound]), isDirectory: true)
        let fm = FileManager.default
        let looksLikeLiveContainer = fm.fileExists(atPath: root.appendingPathComponent("Applications").path)
            || ["Documents", "LiveContainer"].contains(root.lastPathComponent)
        guard looksLikeLiveContainer, fm.isWritableFile(atPath: root.path) else { return nil }
        return root.appendingPathComponent("DuelVault Backups", isDirectory: true)
    }

    static var locations: [URL] { [folder] + (outsideFolder.map { [$0] } ?? []) }

    /// The CSV of the newest backup.
    static var latestCSV: URL? {
        locations.flatMap { backups(in: $0) }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
            .lazy.map { $0.appendingPathComponent(csvName) }
            .first { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// Called when the app goes to the background. Asks iOS for a little extra time so the backup
    /// finishes even if the app is closed right after.
    @MainActor
    static func runOnLeave(context: ModelContext, index: CardIndex) {
        guard isEnabled, !UITestSupport.isActive else { return }
        // The backup runs right here on the main thread and takes well under a second, so the task
        // always ends before iOS's time is up.
        let app = UIApplication.shared
        let task = app.beginBackgroundTask(withName: "DuelVault backup", expirationHandler: nil)
        _ = try? run(context: context, index: index, force: false)
        if task != .invalid { app.endBackgroundTask(task) }
    }

    /// Writes a new backup. Without `force` nothing is written when the collection is unchanged since
    /// the last backup. Returns the new backup folder, or nil when nothing was written.
    @MainActor @discardableResult
    static func run(context: ModelContext, index: CardIndex, force: Bool) throws -> URL? {
        let items = try context.fetch(FetchDescriptor<CollectionItem>())
        let decks = try context.fetch(FetchDescriptor<Deck>())
        let folders = try context.fetch(FetchDescriptor<Folder>())
        let wishlist = try context.fetch(FetchDescriptor<WishlistItem>())
        let sales = try context.fetchCount(FetchDescriptor<SaleRecord>())
        guard !items.isEmpty || !decks.isEmpty || !wishlist.isEmpty else { return nil }
        let stamp = fingerprint(items: items, decks: decks, folders: folders, wishlist: wishlist, sales: sales)
        if !force && stamp == UserDefaults.standard.string(forKey: fingerprintKey) { return nil }
        try context.save()

        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd HH-mm-ss"
        let cards = items.reduce(0) { $0 + $1.quantity }
        let name = "\(df.string(from: Date())) (\(cards) \(cards == 1 ? "card" : "cards"))"
        let source = PriceSource(rawValue: UserDefaults.standard.string(forKey: PriceSource.storageKey) ?? "") ?? .cardmarket
        let csv = Data(SortedCSV.export(items: items, decks: decks, index: index, source: source).utf8)
        let store = context.container.configurations.first?.url

        var written: URL?
        var firstError: Error?
        for base in locations {
            let dir = base.appendingPathComponent(name, isDirectory: true)
            do {
                try write(to: dir, csv: csv, store: store)
                prune(base)
                if written == nil { written = dir }
            } catch {
                if firstError == nil { firstError = error }
            }
        }
        if written == nil, let firstError { throw firstError }
        UserDefaults.standard.set(stamp, forKey: fingerprintKey)
        UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: lastKey)
        return written
    }

    private static func write(to dir: URL, csv: Data, store: URL?) throws {
        let fm = FileManager.default
        try? fm.removeItem(at: dir)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        // The database file and its journal; the journal's index (-shm) is rebuilt when it is opened.
        if let store, !store.path.hasPrefix("/dev/"), fm.fileExists(atPath: store.path) {
            try fm.copyItem(at: store, to: dir.appendingPathComponent(storeName))
            let wal = URL(fileURLWithPath: store.path + "-wal")
            if fm.fileExists(atPath: wal.path) {
                try fm.copyItem(at: wal, to: dir.appendingPathComponent(storeName + "-wal"))
            }
        }
        try csv.write(to: dir.appendingPathComponent(csvName), options: .atomic)
    }

    /// Keeps the newest `keep` backups and the one with the most cards.
    private static func prune(_ base: URL) {
        let all = backups(in: base)
        guard all.count > keep else { return }
        let biggest = all.max { cardCount($0) < cardCount($1) }
        for old in all.dropFirst(keep) where old != biggest {
            try? FileManager.default.removeItem(at: old)
        }
    }

    /// Backup folders in one location, newest first (the names start with the date and time).
    static func backups(in base: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: base, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    /// The card count in a backup folder's name ("… (468 cards)"), 0 if it has none.
    static func cardCount(_ dir: URL) -> Int {
        let name = dir.lastPathComponent
        guard let open = name.lastIndex(of: "(") else { return 0 }
        let digits = name[name.index(after: open)...].prefix { $0.isNumber }
        return Int(digits) ?? 0
    }

    /// Changes whenever anything you keep changes (not when prices change).
    private static func fingerprint(items: [CollectionItem], decks: [Deck], folders: [Folder],
                                    wishlist: [WishlistItem], sales: Int) -> String {
        var lines: [String] = []
        for i in items {
            lines.append(["I", i.uid.uuidString, i.cardName, i.setCode, i.rarity, i.condition, i.printing, i.language,
                          "\(i.quantity)", "\(i.pricePaid ?? -1)", i.paidCurrency,
                          "\(i.dateBought?.timeIntervalSince1970 ?? 0)",
                          i.folder?.uid.uuidString ?? "", i.deck?.uid.uuidString ?? ""].joined(separator: "|"))
        }
        for f in folders {
            lines.append(["F", f.uid.uuidString, f.name, "\(f.coverCardId)"].joined(separator: "|"))
        }
        for d in decks {
            lines.append(["D", d.uid.uuidString, d.name, "\(d.coverCardId)"].joined(separator: "|"))
            for e in d.entries {
                lines.append(["E", d.uid.uuidString, e.uid.uuidString, e.cardName, e.board, "\(e.quantity)",
                              "\(e.sortIndex)", e.preferredSetCode].joined(separator: "|"))
            }
        }
        for w in wishlist {
            lines.append(["W", w.uid.uuidString, w.cardName, "\(w.quantity)", w.setCode, w.rarity, w.note].joined(separator: "|"))
        }
        lines.sort()
        lines.append("S|\(sales)")
        return SHA256.hash(data: Data(lines.joined(separator: "\n").utf8)).map { String(format: "%02x", $0) }.joined()
    }
}
