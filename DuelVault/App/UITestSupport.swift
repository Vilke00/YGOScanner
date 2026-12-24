import SwiftUI
import SwiftData
import UIKit

/// Hooks used only by the automated UI tests (launch argument `-uitest`).
/// The app then keeps its data in memory and can import a Sorted CSV handed over by the test.
enum UITestSupport {
    static let isActive = ProcessInfo.processInfo.arguments.contains("-uitest")

    @MainActor private static var didSeed = false

    static func prepareLaunch() {
        guard isActive else { return }
        if let id = Bundle.main.bundleIdentifier {
            UserDefaults.standard.removePersistentDomain(forName: id)
        }
        MainActor.assumeIsolated {
            UIView.setAnimationsEnabled(false)
            plantOldDatabase()
        }
    }

    /// Stand-in for LiveContainer's Data/Application folder when `UITEST_RECOVERY=1`: holds one other
    /// data folder with an older database, for "Find lost collection".
    static var recoveryRoot: URL? {
        guard isActive, ProcessInfo.processInfo.environment["UITEST_RECOVERY"] == "1" else { return nil }
        return FileManager.default.temporaryDirectory.appendingPathComponent("uitest-lc/Data/Application", isDirectory: true)
    }

    @MainActor private static func plantOldDatabase() {
        guard let root = recoveryRoot else { return }
        let fm = FileManager.default
        try? fm.removeItem(at: root)
        let support = root.appendingPathComponent("0A1B2C3D-OLD/Library/Application Support", isDirectory: true)
        do {
            try fm.createDirectory(at: support, withIntermediateDirectories: true)
            let container = try DataRecovery.openContainer(at: support.appendingPathComponent("default.store"))
            let context = ModelContext(container)
            let binder = Folder(name: "Old Binder")
            context.insert(binder)
            let pot = CollectionItem(cardId: 55144522, cardName: "Pot of Greed", setCode: "LOB-EN119",
                                     setName: "Legend of Blue Eyes White Dragon", rarity: "Rare", quantity: 3)
            context.insert(pot)
            pot.folder = binder
            context.insert(CollectionItem(cardId: 5318639, cardName: "Mystical Space Typhoon"))
            let deck = Deck(name: "Old Deck")
            context.insert(deck)
            let entry = DeckEntry(cardId: 55144522, cardName: "Pot of Greed", board: .main, quantity: 1)
            context.insert(entry)
            entry.deck = deck
            context.insert(WishlistItem(cardId: 12580477, cardName: "Raigeki"))
            try context.save()
        } catch {
            print("[uitest] couldn't plant the old database: \(error)")
        }
    }

    /// Imports the CSV from `UITEST_SEED_CSV` once the card database is ready.
    @MainActor static func seedIfNeeded(index: CardIndex, context: ModelContext) {
        guard isActive, !didSeed, !index.isEmpty,
              let csv = ProcessInfo.processInfo.environment["UITEST_SEED_CSV"], !csv.isEmpty else { return }
        didSeed = true
        let rows = SortedCSV.parseRows(csv)
        _ = try? SortedCSV.importRows(rows, target: .keepStructure, index: index, context: context)
    }
}
