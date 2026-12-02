import Foundation

/// Price lookups. Cardmarket (EUR) prices from YGOPRODeck are per card (cheapest/trend across prints);
/// TCGplayer (USD) prices are per print when the set code is known, otherwise per card.
enum Pricing {
    static func price(card: CardInfo?, setCode: String, rarity: String, source: PriceSource) -> Double? {
        guard let card else { return nil }
        switch source {
        case .cardmarket:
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
        price(card: cardFor(item: item, index: index), setCode: item.setCode, rarity: item.rarity, source: source)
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

    static func paid(of items: [CollectionItem]) -> Double {
        items.reduce(0) { $0 + ($1.pricePaid ?? 0) * Double($1.quantity) }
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
