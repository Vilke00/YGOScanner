import Foundation
import SwiftData

/// Import / export compatible with the CSV that the Sorted app produces:
///
///     "sep=,"
///     List Type,List Name,Collection,Format,Board,Quantity,Card Name,Set Code,Set Name,Card Number,Condition,
///     Printing,Rarity,Language,Price Bought,Date Bought,Parent List Type,Parent List Name,
///     Current Price (tcgplayer_marketsellprice),List Cover Image,Parent List Cover Image
///
/// - List Type "" = loose collection, "Folder" = folder, "Deck" = deck (Board = Main/Extra/Side Deck).
/// - Deck rows with Language / Price Bought / Date Bought are owned copies stored in the deck;
///   rows without them are placeholders (cards the deck needs but you don't have there).
enum SortedCSV {
    static let header = [
        "List Type", "List Name", "Collection", "Format", "Board", "Quantity", "Card Name", "Set Code", "Set Name",
        "Card Number", "Condition", "Printing", "Rarity", "Language", "Price Bought", "Date Bought",
        "Parent List Type", "Parent List Name", "Current Price (tcgplayer_marketsellprice)",
        "List Cover Image", "Parent List Cover Image"
    ]

    // MARK: Parsing

    struct Row {
        var listType = ""
        var listName = ""
        var format = ""
        var board = ""
        var quantity = 1
        var cardName = ""
        var setCode = ""
        var setName = ""
        var cardNumber = ""
        var condition = ""
        var printing = ""
        var rarity = ""
        var language = ""
        var priceBought: Double?
        var dateBought: Date?
        var currentPrice: Double?
        var listCoverImage = ""

        /// Owned unless it is a deck placeholder row.
        var isOwned: Bool {
            if listType.lowercased() != "deck" { return true }
            return !language.isEmpty || priceBought != nil || dateBought != nil
        }
    }

    static func parseRows(_ text: String) -> [Row] {
        var records = parseCSV(text)
        guard !records.isEmpty else { return [] }
        if let first = records.first, first.count == 1, first[0].lowercased().hasPrefix("sep=") {
            records.removeFirst()
        }
        guard let headerRow = records.first else { return [] }
        records.removeFirst()
        var col: [String: Int] = [:]
        for (i, h) in headerRow.enumerated() {
            col[h.trimmingCharacters(in: .whitespaces).lowercased()] = i
        }
        let currentPriceCol = headerRow.firstIndex { $0.lowercased().hasPrefix("current price") }

        func value(_ r: [String], _ name: String) -> String {
            guard let i = col[name.lowercased()], i < r.count else { return "" }
            return r[i].trimmingCharacters(in: .whitespacesAndNewlines)
        }

        let dateFormatter = DateFormatter()
        dateFormatter.locale = Locale(identifier: "en_US_POSIX")
        dateFormatter.dateFormat = "yyyy-MM-dd"

        var rows: [Row] = []
        for r in records {
            if r.allSatisfy({ $0.trimmingCharacters(in: .whitespaces).isEmpty }) { continue }
            var row = Row()
            row.listType = value(r, "List Type")
            row.listName = value(r, "List Name")
            row.format = value(r, "Format")
            row.board = value(r, "Board")
            row.quantity = max(1, Int(value(r, "Quantity")) ?? 1)
            row.cardName = value(r, "Card Name")
            row.setCode = value(r, "Set Code")
            row.setName = value(r, "Set Name")
            row.cardNumber = value(r, "Card Number")
            row.condition = value(r, "Condition")
            row.printing = value(r, "Printing")
            row.rarity = value(r, "Rarity")
            row.language = value(r, "Language")
            row.priceBought = Double(value(r, "Price Bought").replacingOccurrences(of: ",", with: "."))
            let date = value(r, "Date Bought")
            row.dateBought = date.isEmpty ? nil : dateFormatter.date(from: String(date.prefix(10)))
            if let c = currentPriceCol, c < r.count {
                row.currentPrice = Double(r[c].trimmingCharacters(in: .whitespaces))
            }
            row.listCoverImage = value(r, "List Cover Image")
            guard !row.cardName.isEmpty else { continue }
            rows.append(row)
        }
        return rows
    }

    /// RFC 4180 style parser: quoted fields, doubled quotes, commas and newlines inside quotes.
    static func parseCSV(_ text: String) -> [[String]] {
        var records: [[String]] = []
        var record: [String] = []
        var field = ""
        var inQuotes = false
        var chars = Array(text.unicodeScalars)
        if chars.first == "\u{FEFF}" { chars.removeFirst() }
        var i = 0
        while i < chars.count {
            let c = chars[i]
            if inQuotes {
                if c == "\"" {
                    if i + 1 < chars.count, chars[i + 1] == "\"" {
                        field.unicodeScalars.append("\"")
                        i += 1
                    } else {
                        inQuotes = false
                    }
                } else {
                    field.unicodeScalars.append(c)
                }
            } else {
                switch c {
                case "\"":
                    inQuotes = true
                case ",":
                    record.append(field)
                    field = ""
                case "\n", "\r":
                    if c == "\r", i + 1 < chars.count, chars[i + 1] == "\n" { i += 1 }
                    record.append(field)
                    records.append(record)
                    record = []
                    field = ""
                default:
                    field.unicodeScalars.append(c)
                }
            }
            i += 1
        }
        if !field.isEmpty || !record.isEmpty {
            record.append(field)
            records.append(record)
        }
        return records
    }

    // MARK: Import

    enum ImportTarget {
        /// Recreate Sorted's folders and decks.
        case keepStructure
        /// Everything (including deck cards you own) goes loose into the collection.
        case flatten
        /// Everything owned goes into one folder.
        case folder(String)
    }

    struct ImportSummary {
        var cards = 0
        var stacks = 0
        var folders = 0
        var decks = 0
        var placeholders = 0
        var unresolved: [String] = []

        var text: String {
            var s = "Imported \(cards) cards (\(stacks) stacks)"
            if folders > 0 { s += ", \(folders) folders" }
            if decks > 0 { s += ", \(decks) decks" }
            if placeholders > 0 { s += ", \(placeholders) deck cards you didn't own there" }
            s += "."
            if !unresolved.isEmpty {
                s += "\n\(unresolved.count) names were not found in the card database (kept as typed): "
                s += unresolved.prefix(5).joined(separator: ", ")
                if unresolved.count > 5 { s += "…" }
            }
            return s
        }
    }

    @MainActor
    static func importRows(_ rows: [Row], target: ImportTarget, index: CardIndex, context: ModelContext) throws -> ImportSummary {
        var summary = ImportSummary()
        let existingFolders = (try? context.fetch(FetchDescriptor<Folder>())) ?? []
        let existingDecks = (try? context.fetch(FetchDescriptor<Deck>())) ?? []
        var folders: [String: Folder] = Dictionary(existingFolders.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        var decks: [String: Deck] = [:]
        var unresolved = Set<String>()
        var entryIndex: [String: DeckEntry] = [:]
        var sortCounter = 0

        func folderNamed(_ name: String, cover: String) -> Folder {
            if let f = folders[name] { return f }
            let f = Folder(name: name)
            context.insert(f)
            f.sortedCoverImage = cover
            folders[name] = f
            summary.folders += 1
            return f
        }

        func deckNamed(_ name: String, format: String, cover: String) -> Deck {
            if let d = decks[name] { return d }
            // Re-importing the same export replaces an existing deck's list instead of duplicating it.
            if let old = existingDecks.first(where: { $0.name == name }) {
                for e in old.entries { context.delete(e) }
                old.entries = []
                decks[name] = old
                return old
            }
            let d = Deck(name: name)
            context.insert(d)
            d.format = format.isEmpty ? "ygo_advanced" : format
            d.sortedCoverImage = cover
            decks[name] = d
            summary.decks += 1
            return d
        }

        for row in rows {
            let card = index.resolve(name: row.cardName, setCode: row.cardNumber)
            if card == nil { unresolved.insert(row.cardName) }
            let cardId = card?.id ?? 0
            let name = card?.name ?? row.cardName
            let printMatch = card?.prints(matchingCode: row.cardNumber).first
            let lang = row.language.isEmpty
                ? (CardLanguage.fromSetCodeLanguage(SetCode.languagePart(row.cardNumber) ?? "EN")?.rawValue ?? "en")
                : row.language.lowercased()
            let condition = CardCondition.parse(row.condition)?.rawValue ?? (row.condition.isEmpty ? CardCondition.nearMint.rawValue : row.condition)
            let printing = row.printing.isEmpty ? Printing.firstEdition.rawValue : row.printing
            let isDeckRow = row.listType.lowercased() == "deck"
            let isWishlist = row.listType.lowercased().contains("wish")

            if isWishlist {
                let existing = (try? context.fetch(FetchDescriptor<WishlistItem>())) ?? []
                CollectionActions.addToWishlist(cardId: cardId, name: name, quantity: row.quantity, sourceDeck: "",
                                                mode: .increment, existing: existing, context: context)
                continue
            }

            var targetFolder: Folder?
            var targetDeck: Deck?
            switch target {
            case .keepStructure:
                if isDeckRow {
                    targetDeck = deckNamed(row.listName.isEmpty ? "Imported deck" : row.listName, format: row.format, cover: row.listCoverImage)
                } else if !row.listType.isEmpty {
                    targetFolder = folderNamed(row.listName.isEmpty ? row.listType : row.listName, cover: row.listCoverImage)
                }
            case .flatten:
                if isDeckRow {
                    targetDeck = deckNamed(row.listName.isEmpty ? "Imported deck" : row.listName, format: row.format, cover: row.listCoverImage)
                }
            case .folder(let fname):
                targetFolder = folderNamed(fname, cover: "")
                if isDeckRow {
                    targetDeck = deckNamed(row.listName.isEmpty ? "Imported deck" : row.listName, format: row.format, cover: row.listCoverImage)
                }
            }

            if let deck = targetDeck {
                let board = DeckBoard.parse(row.board)
                let key = deck.name + "|" + board.rawValue + "|" + NameKey.make(name)
                if let e = entryIndex[key] {
                    e.quantity += row.quantity
                } else {
                    let e = DeckEntry(cardId: cardId, cardName: name, board: board, quantity: row.quantity, sortIndex: sortCounter)
                    sortCounter += 1
                    context.insert(e)
                    e.deck = deck
                    e.preferredSetCode = row.cardNumber
                    e.preferredSetName = row.setName
                    e.preferredRarity = row.rarity
                    entryIndex[key] = e
                    if deck.coverCardId == 0 { deck.coverCardId = cardId }
                }
                if !row.isOwned {
                    summary.placeholders += row.quantity
                    continue
                }
            }

            let item = CollectionItem(
                cardId: cardId,
                cardName: name,
                setCode: row.cardNumber,
                setName: row.setName.isEmpty ? (printMatch?.setName ?? "") : row.setName,
                rarity: row.rarity,
                condition: condition,
                printing: printing,
                language: lang,
                quantity: row.quantity,
                pricePaid: row.priceBought,
                dateBought: row.dateBought
            )
            context.insert(item)
            switch target {
            case .keepStructure:
                item.deck = targetDeck
                item.folder = targetDeck == nil ? targetFolder : nil
            case .flatten:
                item.deck = nil
                item.folder = nil
            case .folder:
                item.deck = nil
                item.folder = targetFolder
            }
            if let f = item.folder, f.coverCardId == 0 { f.coverCardId = cardId }
            summary.cards += row.quantity
            summary.stacks += 1
        }
        summary.unresolved = unresolved.sorted()
        try context.save()
        return summary
    }

    // MARK: Export

    static func export(items: [CollectionItem], decks: [Deck], index: CardIndex, source: PriceSource) -> String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        var lines: [String] = ["\"sep=,\"", header.map(escape).joined(separator: ",")]

        func row(listType: String, listName: String, format: String, board: String, quantity: Int,
                 name: String, cardNumber: String, setName: String, condition: String, printing: String,
                 rarity: String, language: String, priceBought: Double?, dateBought: Date?,
                 current: Double?, cover: String) -> String {
            let fields: [String] = [
                listType, listName, "ygo", format, board, String(quantity), name,
                cardNumber.isEmpty ? "" : SetCode.prefix(cardNumber), setName, cardNumber,
                condition, printing, rarity, language,
                priceBought.map { String(format: "%.2f", $0) } ?? "",
                dateBought.map { df.string(from: $0) } ?? "",
                "", "", current.map { String(format: "%.2f", $0) } ?? "", cover, ""
            ]
            return fields.map(escape).joined(separator: ",")
        }

        func current(_ item: CollectionItem) -> Double? {
            Pricing.price(for: item, index: index, source: source)
        }

        // Loose cards first, then folders (same order as Sorted).
        let loose = items.filter { $0.folder == nil && $0.deck == nil }.sorted { $0.cardName < $1.cardName }
        for it in loose {
            lines.append(row(listType: "", listName: "", format: "", board: "", quantity: it.quantity, name: it.cardName,
                             cardNumber: it.setCode, setName: it.setName, condition: it.condition, printing: it.printing,
                             rarity: it.rarity, language: it.language, priceBought: it.pricePaid, dateBought: it.dateBought,
                             current: current(it), cover: ""))
        }
        let byFolder = Dictionary(grouping: items.filter { $0.folder != nil && $0.deck == nil }, by: { $0.folder!.uid })
        let folders = byFolder.values.compactMap { $0.first?.folder }.sorted { $0.createdAt < $1.createdAt }
        for folder in folders {
            let cover = folder.sortedCoverImage.isEmpty ? (folder.coverCardId > 0 ? String(folder.coverCardId) : "") : folder.sortedCoverImage
            for it in (byFolder[folder.uid] ?? []).sorted(by: { $0.cardName < $1.cardName }) {
                lines.append(row(listType: "Folder", listName: folder.name, format: "", board: "", quantity: it.quantity,
                                 name: it.cardName, cardNumber: it.setCode, setName: it.setName, condition: it.condition,
                                 printing: it.printing, rarity: it.rarity, language: it.language, priceBought: it.pricePaid,
                                 dateBought: it.dateBought, current: current(it), cover: cover))
            }
        }

        for deck in decks.sorted(by: { $0.createdAt < $1.createdAt }) {
            let cover = deck.sortedCoverImage.isEmpty ? (deck.coverCardId > 0 ? String(deck.coverCardId) : "") : deck.sortedCoverImage
            var stored: [String: [(item: CollectionItem, left: Int)]] = [:]
            for it in deck.storedItems { stored[it.nameKey, default: []].append((item: it, left: it.quantity)) }
            for entry in deck.sortedEntries {
                var need = entry.quantity
                var bucket = stored[entry.nameKey] ?? []
                for i in bucket.indices where need > 0 && bucket[i].left > 0 {
                    let take = min(need, bucket[i].left)
                    bucket[i].left -= take
                    need -= take
                    let it = bucket[i].item
                    lines.append(row(listType: "Deck", listName: deck.name, format: deck.format, board: entry.board, quantity: take,
                                     name: it.cardName, cardNumber: it.setCode, setName: it.setName, condition: it.condition,
                                     printing: it.printing, rarity: it.rarity, language: it.language, priceBought: it.pricePaid,
                                     dateBought: it.dateBought, current: current(it), cover: cover))
                }
                stored[entry.nameKey] = bucket
                if need > 0 {
                    let card = index.card(id: entry.cardId) ?? index.card(named: entry.cardName)
                    let price = Pricing.price(card: card, setCode: entry.preferredSetCode, rarity: entry.preferredRarity, source: source)
                    lines.append(row(listType: "Deck", listName: deck.name, format: deck.format, board: entry.board, quantity: need,
                                     name: entry.cardName, cardNumber: entry.preferredSetCode, setName: entry.preferredSetName,
                                     condition: CardCondition.nearMint.rawValue, printing: Printing.firstEdition.rawValue,
                                     rarity: entry.preferredRarity, language: "", priceBought: nil, dateBought: nil,
                                     current: price, cover: cover))
                }
            }
            // Stored copies the list doesn't use any more still belong to the deck box.
            for (_, bucket) in stored {
                for b in bucket where b.left > 0 {
                    let it = b.item
                    lines.append(row(listType: "Deck", listName: deck.name, format: deck.format, board: DeckBoard.side.rawValue,
                                     quantity: b.left, name: it.cardName, cardNumber: it.setCode, setName: it.setName,
                                     condition: it.condition, printing: it.printing, rarity: it.rarity, language: it.language,
                                     priceBought: it.pricePaid, dateBought: it.dateBought, current: current(it), cover: cover))
                }
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    /// Sorted quotes fields containing commas, quotes or apostrophes.
    static func escape(_ s: String) -> String {
        if s.contains(",") || s.contains("\"") || s.contains("'") || s.contains("\n") {
            return "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return s
    }
}
