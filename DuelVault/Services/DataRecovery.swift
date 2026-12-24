import Foundation
import SwiftData

/// Set when SwiftData couldn't open the saved database at launch, so the app doesn't silently look empty.
enum StoreHealth {
    static var openError: String?
}

/// Finds older copies of the app's database on the phone and copies one back into the app.
///
/// LiveContainer keeps a data folder per app container (…/Data/Application/<UUID>). After a reinstall
/// or a container reset the app can start in a new, empty folder while the old one is still on the
/// phone; apps inside LiveContainer aren't sandboxed, so the old folder can be read from here.
/// Automatic backups (Documents/Backups) are found the same way.
/// The files that are found are never changed: they are copied to a temporary folder and read from there.
enum DataRecovery {
    struct Found: Identifiable, Sendable {
        enum Kind: Sendable { case otherFolder, currentFolder, backup }

        var id: String { source.path }
        /// The database file that was found (only read).
        let source: URL
        /// Temporary copy that is opened and restored from.
        let copy: URL
        let kind: Kind
        let modified: Date?
        var cards = 0
        var stacks = 0
        var folders = 0
        var decks = 0
        var wishlist = 0
        var sales = 0
        /// Folder and deck names, to recognize the collection.
        var names: [String] = []
        var error: String?

        var isEmpty: Bool { stacks == 0 && decks == 0 && wishlist == 0 && sales == 0 }

        /// Path from the data folder on, e.g. "Data/Application/1A2B…/Library/Application Support/default.store".
        var shortPath: String {
            let parts = source.pathComponents
            if let i = parts.lastIndex(of: "Data"), i + 1 < parts.count {
                return parts[i...].joined(separator: "/")
            }
            return parts.suffix(4).joined(separator: "/")
        }
    }

    static let modelTypes: [any PersistentModel.Type] = [
        CollectionItem.self, Folder.self, Deck.self, DeckEntry.self, WishlistItem.self, SaleRecord.self
    ]

    private static var scratch: URL {
        FileManager.default.temporaryDirectory.appendingPathComponent("recovery", isDirectory: true)
    }

    // MARK: - Finding copies

    /// Looks through this app's data folder, its sibling data folders (LiveContainer) and their backups.
    /// Copies that hold the same as the app shows now (`currentStacks` / `currentCards`) are left out.
    static func scan(currentStore: URL?, currentStacks: Int, currentCards: Int) async -> [Found] {
        await Task.detached(priority: .userInitiated) {
            try? FileManager.default.removeItem(at: DataRecovery.scratch)
            let current = currentStore.map { $0.resolvingSymlinksInPath().path }
            var results: [Found] = []
            var seen = Set<String>()
            for folder in DataRecovery.dataFolders() {
                for (store, kind) in DataRecovery.stores(in: folder) {
                    let path = store.resolvingSymlinksInPath().path
                    guard seen.insert(path).inserted else { continue }
                    let isCurrent = path == current
                    guard var found = DataRecovery.inspect(store, kind: isCurrent ? .currentFolder : kind) else { continue }
                    if found.error == nil {
                        if found.isEmpty { continue }
                        let sameAsNow = found.stacks == currentStacks && found.cards == currentCards
                        if sameAsNow && found.kind != .otherFolder { continue }
                        if results.contains(where: { $0.sameContents(as: found) }) { continue }
                    }
                    found.names = Array(found.names.prefix(12))
                    results.append(found)
                }
            }
            // Backups kept outside the app's data folder (LiveContainer's "DuelVault Backups").
            if let outside = AutoBackup.outsideFolder {
                for store in DataRecovery.backupStores(in: outside) {
                    let path = store.resolvingSymlinksInPath().path
                    guard seen.insert(path).inserted,
                          let found = DataRecovery.inspect(store, kind: .backup) else { continue }
                    if found.error == nil {
                        if found.isEmpty { continue }
                        if found.stacks == currentStacks && found.cards == currentCards { continue }
                        if results.contains(where: { $0.sameContents(as: found) }) { continue }
                    }
                    results.append(found)
                }
            }
            // Anywhere else in LiveContainer's folders (a different layout, a moved container…).
            for store in DataRecovery.deepStores() {
                let path = store.resolvingSymlinksInPath().path
                guard seen.insert(path).inserted, path != current,
                      let found = DataRecovery.inspect(store, kind: .otherFolder) else { continue }
                if found.error != nil {
                    // Other apps' databases can't be opened with DuelVault's model; only report ours.
                    let marker = store.deletingLastPathComponent().appendingPathComponent("cards-v1.json")
                    guard FileManager.default.fileExists(atPath: marker.path) else { continue }
                } else if found.isEmpty || results.contains(where: { $0.sameContents(as: found) }) {
                    continue
                }
                results.append(found)
            }
            // Biggest collections first, then the newest.
            return results.sorted {
                if $0.cards != $1.cards { return $0.cards > $1.cards }
                return ($0.modified ?? .distantPast) > ($1.modified ?? .distantPast)
            }
        }.value
    }

    /// Data folders to look at: this app's own, then the ones next to it.
    private static func dataFolders() -> [URL] {
        let fm = FileManager.default
        var folders: [URL] = []
        if let root = UITestSupport.recoveryRoot {
            folders = subfolders(of: root)
        } else {
            let home = URL(fileURLWithPath: NSHomeDirectory(), isDirectory: true)
            folders.append(home)
            for root in searchRoots(home: home) {
                folders.append(contentsOf: subfolders(of: root))
            }
        }
        var seen = Set<String>()
        return folders.filter { url in
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir), isDir.boolValue else { return false }
            return seen.insert(url.resolvingSymlinksInPath().path).inserted
        }
    }

    /// Folders that hold app data folders side by side (LiveContainer: …/Data/Application).
    /// A normal App Store / sideloaded app can't list these, which just finds nothing.
    private static func searchRoots(home: URL) -> [URL] {
        var roots = [home.deletingLastPathComponent()]
        // LiveContainer keeps apps in …/Applications/X.app and their data in …/Data/Application/<UUID>.
        let container = Bundle.main.bundleURL.deletingLastPathComponent().deletingLastPathComponent()
        roots.append(container.appendingPathComponent("Data/Application", isDirectory: true))
        for value in ProcessInfo.processInfo.environment.values {
            guard value.hasPrefix("/"), let r = value.range(of: "/Data/Application/", options: .backwards) else { continue }
            roots.append(URL(fileURLWithPath: String(value[..<r.upperBound]), isDirectory: true))
        }
        return roots
    }

    private static func subfolders(of root: URL) -> [URL] {
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: root, includingPropertiesForKeys: [.isDirectoryKey], options: [.skipsHiddenFiles])) ?? []
        return urls.filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true }
    }

    /// The database of a data folder and its three newest automatic backups.
    private static func stores(in folder: URL) -> [(URL, Found.Kind)] {
        let fm = FileManager.default
        var out: [(URL, Found.Kind)] = []
        let main = folder.appendingPathComponent("Library/Application Support/default.store")
        if fm.fileExists(atPath: main.path) { out.append((main, .otherFolder)) }
        for store in backupStores(in: folder.appendingPathComponent("Documents/Backups", isDirectory: true)) {
            out.append((store, .backup))
        }
        return out
    }

    /// The newest five backups of one backup folder, and the one with the most cards.
    private static func backupStores(in base: URL) -> [URL] {
        let all = AutoBackup.backups(in: base)
        var picked = Array(all.prefix(5))
        if let biggest = all.max(by: { AutoBackup.cardCount($0) < AutoBackup.cardCount($1) }),
           !picked.contains(biggest) {
            picked.append(biggest)
        }
        return picked.map { $0.appendingPathComponent(AutoBackup.storeName) }
            .filter { FileManager.default.fileExists(atPath: $0.path) }
    }

    /// `.store` files anywhere under LiveContainer's top folder (the one holding Data/Application).
    private static func deepStores() -> [URL] {
        guard UITestSupport.recoveryRoot == nil else { return [] }
        let path = URL(fileURLWithPath: NSHomeDirectory()).resolvingSymlinksInPath().path
        guard let r = path.range(of: "/Data/Application/", options: .backwards) else { return [] }
        let root = URL(fileURLWithPath: String(path[..<r.lowerBound]), isDirectory: true)
        guard root.pathComponents.count > 4,
              let walker = FileManager.default.enumerator(
                at: root, includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsHiddenFiles, .skipsPackageDescendants], errorHandler: { _, _ in true }) else { return [] }
        // Backup folders are read on their own (newest ones and the biggest).
        let skip: Set<String> = ["card-images", "print-images", "Caches", "tmp", "Inbox", "Backups", "DuelVault Backups"]
        var out: [URL] = []
        var visited = 0
        for case let url as URL in walker {
            visited += 1
            if visited > 60_000 { break }
            let name = url.lastPathComponent
            if skip.contains(name) || walker.level > 9 {
                walker.skipDescendants()
                continue
            }
            if name.hasSuffix(".store") { out.append(url) }
        }
        return out
    }

    /// Where this app keeps its database right now, and whether the file is there.
    static func describeStore(_ url: URL?) -> String {
        guard let url else { return "unknown" }
        if url.path.hasPrefix("/dev/") { return "in memory (test mode)" }
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path) else { return "missing: " + url.path }
        let size = ((try? fm.attributesOfItem(atPath: url.path))?[.size] as? NSNumber)?.int64Value ?? 0
        let wal = ((try? fm.attributesOfItem(atPath: url.path + "-wal"))?[.size] as? NSNumber)?.int64Value ?? 0
        let total = ByteCountFormatter.string(fromByteCount: size + wal, countStyle: .file)
        return "\(total) · " + url.path
    }

    // MARK: - Image cache

    /// A print the collection grid showed at some point, read from the image cache
    /// (print-images/lookups.json). Tells which prints you owned, not how many or where.
    struct CachedPrint: Hashable, Sendable {
        let cardName: String
        let setCode: String
        let rarity: String
        let printing: String
        let language: String

        var key: String { DataRecovery.printKey(cardName, setCode, rarity, printing, language) }
    }

    static func printKey(_ name: String, _ setCode: String, _ rarity: String, _ printing: String, _ language: String) -> String {
        [NameKey.make(name), SetCode.key(setCode) ?? setCode.uppercased(), rarity.lowercased(),
         printing.lowercased(), language.lowercased()].joined(separator: "|")
    }

    static func cachedPrints() async -> [CachedPrint] {
        await Task.detached(priority: .userInitiated) {
            var out: [String: CachedPrint] = [:]
            for folder in DataRecovery.dataFolders() {
                let file = folder.appendingPathComponent("Library/Application Support/print-images/lookups.json")
                guard let data = try? Data(contentsOf: file),
                      let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { continue }
                for raw in object.keys {
                    var parts = raw.components(separatedBy: "|")
                    guard parts.count >= 5 else { continue }
                    let tail = Array(parts.suffix(4))
                    parts.removeLast(4)
                    let p = CachedPrint(cardName: parts.joined(separator: "|"), setCode: tail[0], rarity: tail[1],
                                        printing: tail[2], language: tail[3])
                    guard !p.cardName.isEmpty, !p.setCode.isEmpty else { continue }
                    out[p.key] = p
                }
            }
            return out.values.sorted { $0.cardName < $1.cardName }
        }.value
    }

    /// Adds one copy of each print to a new folder.
    @MainActor
    static func addCachedPrints(_ prints: [CachedPrint], index: CardIndex, into context: ModelContext) throws -> String {
        let folder = Folder(name: "Recovered from image cache")
        context.insert(folder)
        for p in prints {
            let card = index.resolve(name: p.cardName, setCode: p.setCode)
            let code = SetCode.key(p.setCode)
            let setName = card?.prints.first { SetCode.key($0.setCode) == code }?.setName ?? ""
            let item = CollectionItem(cardId: card?.id ?? 0, cardName: card?.name ?? p.cardName, setCode: p.setCode,
                                      setName: setName, rarity: p.rarity, printing: p.printing,
                                      language: p.language, quantity: 1)
            context.insert(item)
            item.folder = folder
        }
        try context.save()
        return "Added \(pluralize(prints.count, "card")) (one of each print) to the folder “Recovered from image cache”. Check the quantities and move them where they belong."
    }

    /// Copies a database (with its -wal journal) to a temporary folder and counts what is in it.
    private static func inspect(_ store: URL, kind: Found.Kind) -> Found? {
        let fm = FileManager.default
        let dir = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let copy = dir.appendingPathComponent("default.store")
        let wal = URL(fileURLWithPath: store.path + "-wal")
        let dates = [store, wal].compactMap {
            (try? fm.attributesOfItem(atPath: $0.path))?[.modificationDate] as? Date
        }
        var found = Found(source: store, copy: copy, kind: kind, modified: dates.max())
        do {
            try fm.createDirectory(at: dir, withIntermediateDirectories: true)
            try fm.copyItem(at: store, to: copy)
            if fm.fileExists(atPath: wal.path) {
                try fm.copyItem(at: wal, to: URL(fileURLWithPath: copy.path + "-wal"))
            }
            let container = try openContainer(at: copy)
            let context = ModelContext(container)
            let items = try context.fetch(FetchDescriptor<CollectionItem>())
            let folders = try context.fetch(FetchDescriptor<Folder>(sortBy: [SortDescriptor(\Folder.name)]))
            let decks = try context.fetch(FetchDescriptor<Deck>(sortBy: [SortDescriptor(\Deck.name)]))
            found.stacks = items.count
            found.cards = items.reduce(0) { $0 + $1.quantity }
            found.folders = folders.count
            found.decks = decks.count
            found.wishlist = try context.fetchCount(FetchDescriptor<WishlistItem>())
            found.sales = try context.fetchCount(FetchDescriptor<SaleRecord>())
            found.names = folders.map(\.name) + decks.map(\.name)
        } catch {
            found.error = error.localizedDescription
        }
        return found
    }

    static func openContainer(at url: URL) throws -> ModelContainer {
        let schema = Schema(modelTypes)
        let config = ModelConfiguration("Recovery-\(UUID().uuidString.prefix(8))", schema: schema, url: url,
                                        allowsSave: true, cloudKitDatabase: .none)
        return try ModelContainer(for: schema, configurations: config)
    }

    // MARK: - Restoring

    /// Copies everything from a found database into the app.
    /// `replace`: delete what the app has now first. Otherwise merge: things that are already here
    /// (same id, e.g. from restoring twice) are skipped, so nothing is added twice.
    @MainActor
    static func restore(_ found: Found, replace: Bool, into context: ModelContext) throws -> String {
        let container = try openContainer(at: found.copy)
        let source = ModelContext(container)
        let srcFolders = try source.fetch(FetchDescriptor<Folder>())
        let srcDecks = try source.fetch(FetchDescriptor<Deck>())
        let srcItems = try source.fetch(FetchDescriptor<CollectionItem>())
        let srcWishlist = try source.fetch(FetchDescriptor<WishlistItem>())
        let srcSales = try source.fetch(FetchDescriptor<SaleRecord>())

        if replace {
            for i in try context.fetch(FetchDescriptor<CollectionItem>()) { context.delete(i) }
            for d in try context.fetch(FetchDescriptor<Deck>()) { context.delete(d) }
            for f in try context.fetch(FetchDescriptor<Folder>()) { context.delete(f) }
            for w in try context.fetch(FetchDescriptor<WishlistItem>()) { context.delete(w) }
            for s in try context.fetch(FetchDescriptor<SaleRecord>()) { context.delete(s) }
            try context.save()
        }

        func byUID<T>(_ list: [T], _ uid: (T) -> UUID) -> [UUID: T] {
            Dictionary(list.map { (uid($0), $0) }, uniquingKeysWith: { a, _ in a })
        }
        let haveFolders = byUID(try context.fetch(FetchDescriptor<Folder>()), \.uid)
        let haveDecks = byUID(try context.fetch(FetchDescriptor<Deck>()), \.uid)
        let haveItems = Set(try context.fetch(FetchDescriptor<CollectionItem>()).map(\.uid))
        let haveWishlist = Set(try context.fetch(FetchDescriptor<WishlistItem>()).map(\.uid))
        let haveSales = Set(try context.fetch(FetchDescriptor<SaleRecord>()).map(\.uid))

        var folderMap: [UUID: Folder] = [:]
        var newFolders = 0
        for f in srcFolders {
            if let existing = haveFolders[f.uid] {
                folderMap[f.uid] = existing
                continue
            }
            let n = Folder(name: f.name)
            n.uid = f.uid
            n.createdAt = f.createdAt
            n.coverCardId = f.coverCardId
            n.sortedCoverImage = f.sortedCoverImage
            context.insert(n)
            folderMap[f.uid] = n
            newFolders += 1
        }

        var deckMap: [UUID: Deck] = [:]
        var newDecks = 0
        for d in srcDecks {
            if let existing = haveDecks[d.uid] {
                deckMap[d.uid] = existing
                continue
            }
            let n = Deck(name: d.name)
            n.uid = d.uid
            n.format = d.format
            n.createdAt = d.createdAt
            n.updatedAt = d.updatedAt
            n.coverCardId = d.coverCardId
            n.sortedCoverImage = d.sortedCoverImage
            context.insert(n)
            for e in d.entries {
                let ne = DeckEntry(cardId: e.cardId, cardName: e.cardName, board: e.boardValue,
                                   quantity: e.quantity, sortIndex: e.sortIndex)
                ne.uid = e.uid
                ne.board = e.board
                ne.preferredSetCode = e.preferredSetCode
                ne.preferredSetName = e.preferredSetName
                ne.preferredRarity = e.preferredRarity
                context.insert(ne)
                ne.deck = n
            }
            deckMap[d.uid] = n
            newDecks += 1
        }

        var newCards = 0
        for i in srcItems where !haveItems.contains(i.uid) {
            let n = CollectionItem(cardId: i.cardId, cardName: i.cardName, setCode: i.setCode, setName: i.setName,
                                   rarity: i.rarity, condition: i.condition, printing: i.printing,
                                   language: i.language, quantity: i.quantity, pricePaid: i.pricePaid,
                                   dateBought: i.dateBought)
            n.uid = i.uid
            n.paidCurrency = i.paidCurrency
            n.dateAdded = i.dateAdded
            context.insert(n)
            if let f = i.folder { n.folder = folderMap[f.uid] }
            if let d = i.deck { n.deck = deckMap[d.uid] }
            newCards += i.quantity
        }

        var newWishlist = 0
        for w in srcWishlist where !haveWishlist.contains(w.uid) {
            let n = WishlistItem(cardId: w.cardId, cardName: w.cardName, quantity: w.quantity, sourceDeck: w.sourceDeck)
            n.uid = w.uid
            n.setCode = w.setCode
            n.setName = w.setName
            n.rarity = w.rarity
            n.note = w.note
            n.dateAdded = w.dateAdded
            context.insert(n)
            newWishlist += 1
        }

        var newSales = 0
        for s in srcSales where !haveSales.contains(s.uid) {
            context.insert(SaleRecord(copying: s))
            newSales += 1
        }

        try context.save()

        var parts = [pluralize(newCards, "card")]
        if newFolders > 0 { parts.append(pluralize(newFolders, "folder")) }
        if newDecks > 0 { parts.append(pluralize(newDecks, "deck")) }
        if newWishlist > 0 { parts.append("\(newWishlist) on the wishlist") }
        if newSales > 0 { parts.append(pluralize(newSales, "sale")) }
        if newCards == 0 && newFolders == 0 && newDecks == 0 && newWishlist == 0 && newSales == 0 {
            return "Nothing new: everything in this copy is already in the app."
        }
        return "Restored " + parts.joined(separator: ", ") + "."
    }
}

private extension DataRecovery.Found {
    func sameContents(as other: DataRecovery.Found) -> Bool {
        cards == other.cards && stacks == other.stacks && folders == other.folders && decks == other.decks
            && wishlist == other.wishlist && sales == other.sales
    }
}
