import Foundation

/// Price lookups.
/// - Cardmarket (EUR): Cardmarket's Price Trend for the exact print (set code + rarity) from Cardmarket's
///   price guide; Any print = the cheapest print. Before that is downloaded: YGOPRODeck's per-card price.
/// - TCGplayer (USD): per print when the set code is known, otherwise per card (YGOPRODeck).
enum Pricing {
    static func price(card: CardInfo?, setCode: String, rarity: String, source: PriceSource, index: CardIndex? = nil) -> Double? {
        guard let card else { return nil }
        switch source {
        case .cardmarket:
            if let guide = (index ?? SharedCardIndex.current).cardmarket {
                let key = NameKey.make(card.name)
                if let p = guide.price(nameKey: key, setCode: setCode, rarity: rarity) ?? guide.byCard[key] { return p }
            }
            return card.cardmarketPrice ?? card.tcgplayerPrice
        case .tcgplayer:
            if !setCode.isEmpty {
                let matching = card.prints(matchingCode: setCode)
                if !rarity.isEmpty, let p = matching.first(where: { $0.rarity == rarity })?.price { return p }
                if let p = matching.compactMap({ $0.price }).min() { return p }
            }
            return card.tcgplayerPrice ?? card.prints.compactMap { $0.price }.min()
        }
    }

    static func price(for item: CollectionItem, index: CardIndex, source: PriceSource) -> Double? {
        price(card: cardFor(item: item, index: index), setCode: item.setCode, rarity: item.rarity, source: source, index: index)
    }

    static func cardFor(item: CollectionItem, index: CardIndex) -> CardInfo? {
        if item.cardId > 0, let c = index.card(id: item.cardId) { return c }
        return index.card(named: item.cardName)
    }

    static func value(of items: [CollectionItem], index: CardIndex, source: PriceSource) -> Double {
        items.reduce(0) { sum, item in
            sum + (price(for: item, index: index, source: source) ?? 0) * Double(item.quantity)
        }
    }

    /// Current value vs. price paid, over the items whose price paid is known and in the selected
    /// currency. Nil when there is nothing to compare.
    static func profitBase(of items: [CollectionItem], index: CardIndex, source: PriceSource) -> (value: Double, paid: Double)? {
        var value = 0.0
        var paid = 0.0
        for item in items {
            guard let p = item.paidPrice(in: source) else { continue }
            paid += p * Double(item.quantity)
            value += (price(for: item, index: index, source: source) ?? 0) * Double(item.quantity)
        }
        return paid > 0 ? (value, paid) : nil
    }
}

enum Money {
    static func format(_ value: Double?, _ source: PriceSource) -> String {
        guard let value else { return "–" }
        let number: String
        if value >= 1000 {
            number = String(format: "%.0f", value)
        } else {
            number = String(format: "%.2f", value)
        }
        switch source {
        case .cardmarket: return number + "€"
        case .tcgplayer: return "$" + number
        }
    }

    static func compact(_ value: Double, _ source: PriceSource) -> String {
        if value >= 1000 {
            let k = String(format: "%.2fk", value / 1000)
            return source == .cardmarket ? k + "€" : "$" + k
        }
        return format(value, source)
    }

    static func delta(current: Double, paid: Double, _ source: PriceSource) -> String {
        let diff = current - paid
        let sign = diff >= 0 ? "+" : "-"
        let pct = paid > 0 ? String(format: " (%@%.0f%%)", sign, abs(diff) / paid * 100) : ""
        return sign + format(abs(diff), source) + pct
    }
}
