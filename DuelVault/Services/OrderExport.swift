import Foundation

/// One line of a shopping / order list (from the wishlist or a deck's missing cards).
struct OrderLine {
    var quantity: Int
    var name: String
    var setCode: String = ""
    var setName: String = ""
    var rarity: String = ""
    var note: String = ""
    var forDeck: String = ""
    var pricePerCard: Double? = nil
}

/// Text and CSV lists you can send to someone who orders the cards for you.
enum OrderExport {
    static func lines(from wishlist: [WishlistItem], index: CardIndex, source: PriceSource) -> [OrderLine] {
        wishlist.map { w in
            let card = index.card(id: w.cardId) ?? index.card(named: w.cardName)
            var setName = w.setName
            if setName.isEmpty, !w.setCode.isEmpty {
                setName = card?.prints(matchingCode: w.setCode).first?.setName ?? ""
            }
            return OrderLine(quantity: w.quantity, name: w.cardName, setCode: w.setCode, setName: setName,
                             rarity: w.rarity, note: w.note, forDeck: w.sourceDeck,
                             pricePerCard: Pricing.price(card: card, setCode: w.setCode, rarity: w.rarity, source: source))
        }
        .sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
    }

    static func lines(from missing: [MissingCard], deckName: String, index: CardIndex, source: PriceSource) -> [OrderLine] {
        missing.map { m in
            let card = index.card(id: m.cardId) ?? index.card(named: m.name)
            return OrderLine(quantity: m.missing, name: m.name, setCode: m.setCode, setName: m.setName,
                             rarity: m.rarity, forDeck: deckName,
                             pricePerCard: Pricing.price(card: card, setCode: m.setCode, rarity: m.rarity, source: source))
        }
    }

    /// Readable list for a message, e.g.
    ///
    ///     2× Ash Blossom & Joyous Spring
    ///        MP23-EN001 · 25th Anniversary Tin (Prismatic Secret Rare) · ~3.20€ each
    static func text(_ lines: [OrderLine], title: String, source: PriceSource) -> String {
        let df = DateFormatter()
        df.dateStyle = .medium
        var out = ["\(title) – \(df.string(from: Date()))", ""]
        for l in lines {
            out.append("\(l.quantity)× \(l.name)")
            var details: [String] = []
            if l.setCode.isEmpty {
                details.append("any print")
            } else {
                var print = l.setCode
                if !l.setName.isEmpty { print += " · \(l.setName)" }
                if !l.rarity.isEmpty { print += " (\(l.rarity))" }
                details.append(print)
            }
            if let p = l.pricePerCard { details.append("~\(Money.format(p, source)) each") }
            out.append("   " + details.joined(separator: " · "))
            if !l.note.isEmpty { out.append("   Note: \(l.note)") }
        }
        let count = lines.reduce(0) { $0 + $1.quantity }
        let total = lines.reduce(0.0) { $0 + ($1.pricePerCard ?? 0) * Double($1.quantity) }
        out.append("")
        out.append("Total: \(pluralize(count, "card")) · ~\(Money.format(total, source)) (\(source.label))")
        return out.joined(separator: "\n")
    }

    /// "2 Card Name" per line: pastes into Cardmarket Wants and TCGplayer Mass Entry.
    static func namesOnly(_ lines: [OrderLine]) -> String {
        lines.map { "\($0.quantity) \($0.name)" }.joined(separator: "\n")
    }

    static func csv(_ lines: [OrderLine], source: PriceSource) -> String {
        var rows = [["Quantity", "Card Name", "Set Code", "Set Name", "Rarity", "Price Each (\(source.currencyCode))", "Note", "For Deck"]
            .map(SortedCSV.escape).joined(separator: ",")]
        for l in lines {
            rows.append([
                String(l.quantity), l.name, l.setCode, l.setName, l.rarity,
                l.pricePerCard.map { String(format: "%.2f", $0) } ?? "", l.note, l.forDeck
            ].map(SortedCSV.escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
