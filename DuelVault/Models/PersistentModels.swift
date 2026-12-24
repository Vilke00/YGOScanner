import Foundation
import SwiftData

/// A physical stack of identical cards you own. `setCode == ""` means "Any print".
/// Location: loose in the collection (folder == nil && deck == nil), inside a folder, or stored in a deck.
@Model
final class CollectionItem {
    var uid: UUID = UUID()
    var cardId: Int = 0
    var cardName: String = ""
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var condition: String = CardCondition.nearMint.rawValue
    var printing: String = Printing.firstEdition.rawValue
    var language: String = "en"
    var quantity: Int = 1
    var pricePaid: Double? = nil
    /// "€" or "$": the currency the price paid was entered in. Empty for older data (treated as €).
    var paidCurrency: String = ""
    var dateBought: Date? = nil
    var dateAdded: Date = Date()
    var folder: Folder?
    var deck: Deck?

    init(
        cardId: Int,
        cardName: String,
        setCode: String = "",
        setName: String = "",
        rarity: String = "",
        condition: String = CardCondition.nearMint.rawValue,
        printing: String = Printing.firstEdition.rawValue,
        language: String = "en",
        quantity: Int = 1,
        pricePaid: Double? = nil,
        dateBought: Date? = nil
    ) {
        self.uid = UUID()
        self.cardId = cardId
        self.cardName = cardName
        self.setCode = setCode
        self.setName = setName
        self.rarity = rarity
        self.condition = condition
        self.printing = printing
        self.language = language
        self.quantity = quantity
        self.pricePaid = pricePaid
        self.dateBought = dateBought
        self.dateAdded = Date()
    }

    var isAnyPrint: Bool { setCode.isEmpty }

    var paidSymbol: String { paidCurrency.isEmpty ? PriceSource.cardmarket.currencySymbol : paidCurrency }

    /// Price paid, only when it is in the given currency (€ and $ are never mixed in profit).
    func paidPrice(in source: PriceSource) -> Double? {
        paidSymbol == source.currencySymbol ? pricePaid : nil
    }

    var nameKey: String { NameKey.make(cardName) }

    var locationName: String {
        if let deck { return deck.name }
        if let folder { return folder.name }
        return "Collection"
    }

    /// Two stacks can be merged when every attribute except quantity matches.
    func isSameStack(as other: CollectionItem) -> Bool {
        cardName == other.cardName && setCode == other.setCode && rarity == other.rarity &&
            condition == other.condition && printing == other.printing && language == other.language &&
            folder?.uid == other.folder?.uid && deck?.uid == other.deck?.uid
    }

    func duplicate(quantity: Int) -> CollectionItem {
        let copy = CollectionItem(
            cardId: cardId, cardName: cardName, setCode: setCode, setName: setName, rarity: rarity,
            condition: condition, printing: printing, language: language, quantity: quantity,
            pricePaid: pricePaid, dateBought: dateBought
        )
        copy.paidCurrency = paidCurrency
        copy.dateAdded = dateAdded
        return copy
    }
}

@Model
final class Folder {
    var uid: UUID = UUID()
    var name: String = ""
    var createdAt: Date = Date()
    var coverCardId: Int = 0
    var sortedCoverImage: String = ""
    @Relationship(deleteRule: .nullify, inverse: \CollectionItem.folder)
    var items: [CollectionItem] = []

    init(name: String) {
        self.uid = UUID()
        self.name = name
        self.createdAt = Date()
    }

    var cardCount: Int { items.reduce(0) { $0 + $1.quantity } }
}

@Model
final class Deck {
    var uid: UUID = UUID()
    var name: String = ""
    var format: String = "ygo_advanced"
    var createdAt: Date = Date()
    var updatedAt: Date = Date()
    var coverCardId: Int = 0
    var sortedCoverImage: String = ""
    @Relationship(deleteRule: .cascade, inverse: \DeckEntry.deck)
    var entries: [DeckEntry] = []
    /// Physical cards that live inside this deck box.
    @Relationship(deleteRule: .nullify, inverse: \CollectionItem.deck)
    var storedItems: [CollectionItem] = []

    init(name: String) {
        self.uid = UUID()
        self.name = name
        self.createdAt = Date()
        self.updatedAt = Date()
    }

    var cardCount: Int { entries.reduce(0) { $0 + $1.quantity } }

    func count(in board: DeckBoard) -> Int {
        entries.filter { $0.board == board.rawValue }.reduce(0) { $0 + $1.quantity }
    }

    var sortedEntries: [DeckEntry] {
        entries.sorted {
            let a = DeckBoard(rawValue: $0.board)?.sortOrder ?? 0
            let b = DeckBoard(rawValue: $1.board)?.sortOrder ?? 0
            if a != b { return a < b }
            return $0.sortIndex < $1.sortIndex
        }
    }
}

/// A requirement of a deck ("3x Ash Blossom in the Main Deck"). Ownership is computed from the
/// collection by card name, so any print counts.
@Model
final class DeckEntry {
    var uid: UUID = UUID()
    var cardId: Int = 0
    var cardName: String = ""
    var board: String = DeckBoard.main.rawValue
    var quantity: Int = 1
    var sortIndex: Int = 0
    var preferredSetCode: String = ""
    var preferredSetName: String = ""
    var preferredRarity: String = ""
    var deck: Deck?

    init(cardId: Int, cardName: String, board: DeckBoard, quantity: Int, sortIndex: Int = 0) {
        self.uid = UUID()
        self.cardId = cardId
        self.cardName = cardName
        self.board = board.rawValue
        self.quantity = quantity
        self.sortIndex = sortIndex
    }

    var nameKey: String { NameKey.make(cardName) }
    var boardValue: DeckBoard { DeckBoard(rawValue: board) ?? .main }
}

@Model
final class WishlistItem {
    var uid: UUID = UUID()
    var cardId: Int = 0
    var cardName: String = ""
    var quantity: Int = 1
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var note: String = ""
    var sourceDeck: String = ""
    var dateAdded: Date = Date()

    init(cardId: Int, cardName: String, quantity: Int = 1, sourceDeck: String = "") {
        self.uid = UUID()
        self.cardId = cardId
        self.cardName = cardName
        self.quantity = quantity
        self.sourceDeck = sourceDeck
        self.dateAdded = Date()
    }

    var nameKey: String { NameKey.make(cardName) }
}

/// A card (or several copies) you sold. Kept as history after the stack leaves the collection.
@Model
final class SaleRecord {
    var uid: UUID = UUID()
    var cardId: Int = 0
    var cardName: String = ""
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var condition: String = CardCondition.nearMint.rawValue
    var printing: String = Printing.firstEdition.rawValue
    var language: String = "en"
    var quantity: Int = 1
    /// Price per card you sold it for.
    var pricePerCard: Double = 0
    /// What you paid per card, if known.
    var paidPerCard: Double? = nil
    /// "€" or "$", the price source currency when the sale was recorded.
    var currency: String = "€"
    var buyer: String = ""
    var date: Date = Date()
    /// Folder / deck the cards came from.
    var fromLocation: String = ""

    init(item: CollectionItem, quantity: Int, pricePerCard: Double, currency: String, buyer: String, date: Date) {
        self.uid = UUID()
        self.cardId = item.cardId
        self.cardName = item.cardName
        self.setCode = item.setCode
        self.setName = item.setName
        self.rarity = item.rarity
        self.condition = item.condition
        self.printing = item.printing
        self.language = item.language
        self.quantity = quantity
        self.pricePerCard = pricePerCard
        // Profit only makes sense when the price paid is in the same currency as the sale.
        self.paidPerCard = item.paidSymbol == currency ? item.pricePaid : nil
        self.currency = currency
        self.buyer = buyer
        self.date = date
        self.fromLocation = item.locationName
    }

    /// Exact copy (same uid), used when restoring an older copy of the database.
    init(copying other: SaleRecord) {
        self.uid = other.uid
        self.cardId = other.cardId
        self.cardName = other.cardName
        self.setCode = other.setCode
        self.setName = other.setName
        self.rarity = other.rarity
        self.condition = other.condition
        self.printing = other.printing
        self.language = other.language
        self.quantity = other.quantity
        self.pricePerCard = other.pricePerCard
        self.paidPerCard = other.paidPerCard
        self.currency = other.currency
        self.buyer = other.buyer
        self.date = other.date
        self.fromLocation = other.fromLocation
    }

    var total: Double { pricePerCard * Double(quantity) }
    var profit: Double? { paidPerCard.map { (pricePerCard - $0) * Double(quantity) } }
}

/// Card names are unique in the TCG, so a normalized name is the "any print" identity of a card.
enum NameKey {
    static func make(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US"))
        return String(folded.lowercased().unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) && $0.isASCII }.map(Character.init))
    }

    /// Order-independent key without filler words, so "Empire of Endymion" (Sorted)
    /// matches "Endymion Empire" (YGOPRODeck).
    static func words(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        let filler: Set<String> = ["of", "the", "a", "an", "and"]
        let tokens = folded.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }
            .map(String.init)
            .filter { !filler.contains($0) }
        return tokens.sorted().joined(separator: " ")
    }
}
