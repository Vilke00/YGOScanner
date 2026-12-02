import Foundation
import SwiftData

/// Where the copies of one card (any print) are.
struct CardHoldings {
    var total = 0
    var loose = 0
    var folders: [String: Int] = [:]
    var decks: [UUID: Int] = [:]
    var deckNames: [UUID: String] = [:]

    var inFolders: Int { folders.values.reduce(0, +) }
    /// Copies not assigned to any deck.
    var free: Int { loose + inFolders }

    func inOtherDecks(than deckId: UUID?) -> Int {
        decks.filter { $0.key != deckId }.values.reduce(0, +)
    }

    /// Human readable locations, e.g. ["2 in Staples", "1 in Collection", "1 in deck Rock"].
    func locationLines(excludingDeck deckId: UUID? = nil) -> [String] {
        var lines: [String] = []
        if loose > 0 { lines.append("\(loose) in Collection") }
        for (name, q) in folders.sorted(by: { $0.key < $1.key }) { lines.append("\(q) in \(name)") }
        for (id, q) in decks where id != deckId {
            lines.append("\(q) in deck \(deckNames[id] ?? "?")")
        }
        return lines
    }
}

/// Owned quantities per card name, across the whole collection (prints don't matter).
struct OwnershipIndex {
    private(set) var byKey: [String: CardHoldings] = [:]

    init(items: [CollectionItem]) {
        for item in items {
            let key = item.nameKey
            var h = byKey[key] ?? CardHoldings()
            h.total += item.quantity
            if let deck = item.deck {
                h.decks[deck.uid, default: 0] += item.quantity
                h.deckNames[deck.uid] = deck.name
            } else if let folder = item.folder {
                h.folders[folder.name, default: 0] += item.quantity
            } else {
                h.loose += item.quantity
            }
            byKey[key] = h
        }
    }

    func holdings(_ key: String) -> CardHoldings { byKey[key] ?? CardHoldings() }
    func owned(_ key: String) -> Int { byKey[key]?.total ?? 0 }
}

struct EntryStatus {
    var fromDeck = 0
    var fromCollection = 0
    var fromOtherDecks = 0
    var missing = 0

    var covered: Int { fromDeck + fromCollection + fromOtherDecks }
}

struct MissingCard: Identifiable {
    let key: String
    let cardId: Int
    let name: String
    let missing: Int
    /// Print the deck list asked for (e.g. from a Sorted placeholder row), "" = any print.
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var id: String { key }
}

/// Matches a deck's requirements against the collection.
struct DeckAnalysis {
    let statuses: [UUID: EntryStatus]
    let totalNeeded: Int
    let totalCovered: Int
    let coveredFromDeck: Int
    let usesOtherDecks: Int
    let missing: [MissingCard]

    var completion: Double { totalNeeded == 0 ? 0 : Double(totalCovered) / Double(totalNeeded) }
    var missingCount: Int { missing.reduce(0) { $0 + $1.missing } }

    init(deck: Deck, ownership: OwnershipIndex) {
        var statuses: [UUID: EntryStatus] = [:]
        var needed = 0
        var covered = 0
        var fromDeckTotal = 0
        var otherTotal = 0
        var missing: [MissingCard] = []

        let grouped = Dictionary(grouping: deck.sortedEntries, by: { $0.nameKey })
        for (key, entries) in grouped {
            let h = ownership.holdings(key)
            var deckLeft = h.decks[deck.uid] ?? 0
            var freeLeft = h.free
            var otherLeft = h.inOtherDecks(than: deck.uid)
            var missingForKey = 0
            for entry in entries {
                var s = EntryStatus()
                var need = entry.quantity
                let d = min(need, deckLeft); deckLeft -= d; need -= d; s.fromDeck = d
                let f = min(need, freeLeft); freeLeft -= f; need -= f; s.fromCollection = f
                let o = min(need, otherLeft); otherLeft -= o; need -= o; s.fromOtherDecks = o
                s.missing = need
                statuses[entry.uid] = s
                needed += entry.quantity
                covered += s.covered
                fromDeckTotal += d
                otherTotal += o
                missingForKey += need
            }
            if missingForKey > 0, let first = entries.first {
                let preferred = entries.first(where: { !$0.preferredSetCode.isEmpty })
                missing.append(MissingCard(key: key, cardId: first.cardId, name: first.cardName, missing: missingForKey,
                                           setCode: preferred?.preferredSetCode ?? "",
                                           setName: preferred?.preferredSetName ?? "",
                                           rarity: preferred?.preferredRarity ?? ""))
            }
        }
        self.statuses = statuses
        self.totalNeeded = needed
        self.totalCovered = covered
        self.coveredFromDeck = fromDeckTotal
        self.usesOtherDecks = otherTotal
        self.missing = missing.sorted { $0.name < $1.name }
    }
}

/// Plain value describing a card stack to be added.
struct ItemDraft {
    var cardId: Int
    var cardName: String
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var condition: String = CardCondition.nearMint.rawValue
    var printing: String = Printing.firstEdition.rawValue
    var language: String = "en"
    var quantity: Int = 1
    var pricePaid: Double? = nil
    var dateBought: Date? = Date()
    /// Currency of `pricePaid` ("€" / "$"); empty = €.
    var paidCurrency: String = ""
}

enum CollectionActions {
    /// Adds a stack, merging with an identical stack in the same location when there is one.
    @discardableResult
    static func add(_ draft: ItemDraft, folder: Folder?, deck: Deck?, existing: [CollectionItem], context: ModelContext) -> CollectionItem {
        if let match = existing.first(where: {
            $0.cardName == draft.cardName && $0.setCode == draft.setCode && $0.rarity == draft.rarity &&
                $0.condition == draft.condition && $0.printing == draft.printing && $0.language == draft.language &&
                $0.folder?.uid == folder?.uid && $0.deck?.uid == deck?.uid
        }) {
            match.quantity += draft.quantity
            return match
        }
        let item = CollectionItem(
            cardId: draft.cardId, cardName: draft.cardName, setCode: draft.setCode, setName: draft.setName,
            rarity: draft.rarity, condition: draft.condition, printing: draft.printing, language: draft.language,
            quantity: draft.quantity, pricePaid: draft.pricePaid, dateBought: draft.dateBought
        )
        context.insert(item)
        item.paidCurrency = draft.paidCurrency
        item.folder = folder
        item.deck = deck
        return item
    }

    static func move(_ items: [CollectionItem], toFolder folder: Folder?, toDeck deck: Deck?) {
        for item in items {
            item.folder = deck == nil ? folder : nil
            item.deck = deck
        }
    }

    /// Moves the copies a deck needs from the collection (any print) into the deck.
    /// Loose cards are taken first, then folders, then (optionally) other decks.
    @discardableResult
    static func pull(into deck: Deck, allItems: [CollectionItem], includeOtherDecks: Bool, context: ModelContext) -> Int {
        var neededByKey: [String: Int] = [:]
        for e in deck.entries { neededByKey[e.nameKey, default: 0] += e.quantity }
        let itemsByKey = Dictionary(grouping: allItems, by: { $0.nameKey })
        var moved = 0

        for (key, needed) in neededByKey {
            let candidates = itemsByKey[key] ?? []
            let alreadyIn = candidates.filter { $0.deck?.uid == deck.uid }.reduce(0) { $0 + $1.quantity }
            var need = needed - alreadyIn
            if need <= 0 { continue }
            let loose = candidates.filter { $0.deck == nil && $0.folder == nil }
            let inFolders = candidates.filter { $0.deck == nil && $0.folder != nil }
            let others = includeOtherDecks ? candidates.filter { $0.deck != nil && $0.deck?.uid != deck.uid } : []
            for item in loose + inFolders + others {
                if need <= 0 { break }
                let take = min(need, item.quantity)
                if take == item.quantity {
                    item.folder = nil
                    item.deck = deck
                } else {
                    item.quantity -= take
                    let copy = item.duplicate(quantity: take)
                    context.insert(copy)
                    copy.deck = deck
                }
                need -= take
                moved += take
            }
        }
        deck.updatedAt = Date()
        return moved
    }

    /// Puts every physical card stored in the deck back into the collection.
    static func release(_ deck: Deck, to folder: Folder? = nil) {
        for item in deck.storedItems {
            item.deck = nil
            item.folder = folder
        }
    }

    enum WishlistMode { case atLeast, increment }

    @discardableResult
    static func addToWishlist(cardId: Int, name: String, quantity: Int, sourceDeck: String = "",
                              setCode: String = "", setName: String = "", rarity: String = "",
                              mode: WishlistMode, existing: [WishlistItem], context: ModelContext) -> WishlistItem {
        let key = NameKey.make(name)
        if let w = existing.first(where: { $0.nameKey == key && !$0.isDeleted }) {
            if w.setCode.isEmpty, !setCode.isEmpty {
                w.setCode = setCode
                w.setName = setName
                w.rarity = rarity
            }
            switch mode {
            case .atLeast: w.quantity = max(w.quantity, quantity)
            case .increment: w.quantity += quantity
            }
            if !sourceDeck.isEmpty, !w.sourceDeck.contains(sourceDeck) {
                w.sourceDeck = w.sourceDeck.isEmpty ? sourceDeck : w.sourceDeck + ", " + sourceDeck
            }
            if w.cardId == 0 { w.cardId = cardId }
            return w
        }
        let w = WishlistItem(cardId: cardId, cardName: name, quantity: quantity, sourceDeck: sourceDeck)
        w.setCode = setCode
        w.setName = setName
        w.rarity = rarity
        context.insert(w)
        return w
    }

    @discardableResult
    static func addMissingToWishlist(_ analysis: DeckAnalysis, deckName: String, existing: [WishlistItem], context: ModelContext) -> Int {
        var count = 0
        for m in analysis.missing {
            addToWishlist(cardId: m.cardId, name: m.name, quantity: m.missing, sourceDeck: deckName,
                          setCode: m.setCode, setName: m.setName, rarity: m.rarity,
                          mode: .atLeast, existing: existing, context: context)
            count += m.missing
        }
        return count
    }

    /// Re-links items saved before the card database was available.
    static func relink(items: [CollectionItem], entries: [DeckEntry], wishlist: [WishlistItem], index: CardIndex) {
        guard !index.isEmpty else { return }
        for item in items where item.cardId == 0 || index.card(id: item.cardId) == nil {
            if let c = index.resolve(name: item.cardName, setCode: item.setCode) {
                item.cardId = c.id
                if item.cardName != c.name { item.cardName = c.name }
            }
        }
        for e in entries where e.cardId == 0 {
            if let c = index.resolve(name: e.cardName, setCode: e.preferredSetCode) {
                e.cardId = c.id
                e.cardName = c.name
            }
        }
        for w in wishlist where w.cardId == 0 {
            if let c = index.card(named: w.cardName) { w.cardId = c.id }
        }
    }
}
