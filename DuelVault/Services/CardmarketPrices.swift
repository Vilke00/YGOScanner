import Foundation

/// Cardmarket "Price Trend" per print, from Cardmarket's public price guide.
///
/// Cardmarket publishes two files for Yu-Gi-Oh! (game 3): every single product (one per print, with
/// its expansion id) and the price guide (low / trend / averages per product). Products have no set code
/// or rarity, so expansions are matched to YGOPRODeck sets by the cards they contain, and when a card
/// has several rarities in one set, products and rarities are paired by price order.
struct CardmarketGuide: Codable, Sendable {
    /// When Cardmarket generated the price guide.
    var createdAt: Date
    /// "namekey|SETKEY|rarity" → trend (€). SETKEY is the language independent code ("MP22-257").
    var byPrint: [String: Double]
    /// "namekey|SETKEY" → cheapest rarity of that code (rarity unknown).
    var byCode: [String: Double]
    /// namekey → cheapest print (Any print).
    var byCard: [String: Double]

    static func codeKey(_ nameKey: String, _ setCode: String) -> String {
        nameKey + "|" + (SetCode.key(setCode) ?? setCode.uppercased())
    }

    static func printKey(_ nameKey: String, _ setCode: String, _ rarity: String) -> String {
        codeKey(nameKey, setCode) + "|" + rarity.lowercased()
    }

    /// Price of one print; nil when Cardmarket has nothing matching (the caller falls back).
    func price(nameKey: String, setCode: String, rarity: String) -> Double? {
        if setCode.isEmpty { return byCard[nameKey] }
        if !rarity.isEmpty, let p = byPrint[Self.printKey(nameKey, setCode, rarity)] { return p }
        return byCode[Self.codeKey(nameKey, setCode)]
    }
}

enum CardmarketSource {
    static let productsURL = URL(string: "https://downloads.s3.cardmarket.com/productCatalog/productList/products_singles_3.json")!
    static let priceGuideURL = URL(string: "https://downloads.s3.cardmarket.com/productCatalog/priceGuide/price_guide_3.json")!

    /// The built guide (small).
    nonisolated static var guideURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cardmarket-guide-v1.json")
    }

    /// The product list changes only when new cards come out; kept so the daily update needs one file.
    nonisolated static var productsCacheURL: URL {
        let dir = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
        return dir.appendingPathComponent("cardmarket-products.json")
    }

    static func loadSaved() -> CardmarketGuide? {
        guard let data = try? Data(contentsOf: guideURL) else { return nil }
        return try? JSONDecoder().decode(CardmarketGuide.self, from: data)
    }

    static func save(_ guide: CardmarketGuide) {
        if let data = try? JSONEncoder().encode(guide) { try? data.write(to: guideURL, options: .atomic) }
    }

    // MARK: Files

    private struct ProductFile: Decodable {
        struct Product: Decodable {
            let idProduct: Int
            let name: String
            let idExpansion: Int
        }
        let products: [FailableDecodable<Product>]
    }

    private struct PriceFile: Decodable {
        struct Entry: Decodable {
            let idProduct: Int
            let trend: Double?
            let avg: Double?
            let low: Double?
            let avg7: Double?
            let avg30: Double?
        }
        let createdAt: String?
        let priceGuides: [FailableDecodable<Entry>]
    }

    private struct Price {
        /// What is shown: Cardmarket's Price Trend (or the nearest average when there is no trend).
        let shown: Double
        /// Steadier value used to order products and to pick the cheapest print.
        let steady: Double
    }

    /// Rough order of how expensive a rarity is, to pair rarities with products when the YGOPRODeck price is missing.
    private static let rarityRank: [String: Int] = [
        "common": 0, "short print": 0, "super short print": 0, "normal parallel rare": 1, "mosaic rare": 1,
        "shatterfoil rare": 1, "starfoil rare": 1, "duel terminal normal parallel rare": 1, "rare": 1,
        "super rare": 2, "super parallel rare": 2, "ultra rare": 3, "ultra parallel rare": 3, "gold rare": 4,
        "secret rare": 4, "platinum rare": 5, "ultimate rare": 5, "premium gold rare": 5, "gold secret rare": 5,
        "collector's rare": 6, "prismatic secret rare": 6, "ghost/gold rare": 6, "platinum secret rare": 7,
        "quarter century secret rare": 8, "ghost rare": 8, "starlight rare": 9, "10000 secret rare": 10
    ]

    // MARK: Building

    /// Matches Cardmarket's products to YGOPRODeck prints. Runs off the main thread (~1 s).
    static func build(productsData: Data, priceData: Data, cards: [CardInfo]) throws -> CardmarketGuide {
        let products = try JSONDecoder().decode(ProductFile.self, from: productsData).products.compactMap { $0.value }
        let priceFile = try JSONDecoder().decode(PriceFile.self, from: priceData)
        var prices: [Int: Price] = [:]
        prices.reserveCapacity(priceFile.priceGuides.count)
        for case let e? in priceFile.priceGuides.map({ $0.value }) {
            let averages = [e.trend, e.avg7, e.avg30].compactMap { $0 }.filter { $0 > 0 }.sorted()
            guard let shown = [e.trend, e.avg30, e.avg7, e.avg, e.low].compactMap({ $0 }).first(where: { $0 > 0 }) else { continue }
            let steady = averages.isEmpty ? shown : averages[averages.count / 2]
            prices[e.idProduct] = Price(shown: shown, steady: steady)
        }

        // Cardmarket expansions: which cards each holds.
        var expansionNames: [Int: Set<String>] = [:]
        var nameToExpansions: [String: Set<Int>] = [:]
        var productsByExpansionName: [String: [Int]] = [:]
        for p in products {
            let k = NameKey.make(p.name)
            guard !k.isEmpty else { continue }
            expansionNames[p.idExpansion, default: []].insert(k)
            nameToExpansions[k, default: []].insert(p.idExpansion)
            productsByExpansionName["\(p.idExpansion)|\(k)", default: []].append(p.idProduct)
        }

        // YGOPRODeck sets: which cards each holds.
        var setNames: [String: Set<String>] = [:]
        var nameToSets: [String: Set<String>] = [:]
        for card in cards {
            let k = NameKey.make(card.name)
            for p in card.prints {
                setNames[p.setName, default: []].insert(k)
                nameToSets[k, default: []].insert(p.setName)
            }
        }

        // Pair sets with expansions by overlap (Jaccard). A weaker overlap is accepted when the two
        // are each other's best match.
        func jaccard(_ a: Int, _ b: Int, _ shared: Int) -> Double { Double(shared) / Double(max(1, a + b - shared)) }
        var bestExpansion: [String: (score: Double, expansion: Int)] = [:]
        for (setName, names) in setNames {
            var counts: [Int: Int] = [:]
            for n in names { for e in nameToExpansions[n] ?? [] { counts[e, default: 0] += 1 } }
            var best: (score: Double, expansion: Int)?
            for (e, shared) in counts {
                let score = jaccard(names.count, expansionNames[e]?.count ?? 0, shared)
                if best == nil || score > best!.score || (score == best!.score && e < best!.expansion) { best = (score, e) }
            }
            bestExpansion[setName] = best
        }
        var bestSet: [Int: (score: Double, set: String)] = [:]
        for (e, names) in expansionNames {
            var counts: [String: Int] = [:]
            for n in names { for s in nameToSets[n] ?? [] { counts[s, default: 0] += 1 } }
            var best: (score: Double, set: String)?
            for (setName, shared) in counts {
                let score = jaccard(names.count, setNames[setName]?.count ?? 0, shared)
                if best == nil || score > best!.score || (score == best!.score && setName < best!.set) { best = (score, setName) }
            }
            bestSet[e] = best
        }
        var setExpansion: [String: Int] = [:]
        for (setName, best) in bestExpansion where best.score >= 0.5 || (best.score >= 0.2 && bestSet[best.expansion]?.set == setName) {
            setExpansion[setName] = best.expansion
        }

        var byPrint: [String: Double] = [:]
        var byCode: [String: Double] = [:]
        var byCard: [String: Double] = [:]
        for card in cards {
            let k = NameKey.make(card.name)
            // Any print: the cheapest version (steady value, so one odd sale doesn't make it 0.02 €).
            var cheapest: Double?
            for e in nameToExpansions[k] ?? [] {
                for id in productsByExpansionName["\(e)|\(k)"] ?? [] {
                    if let p = prices[id] { cheapest = min(cheapest ?? p.steady, p.steady) }
                }
            }
            if let cheapest { byCard[k] = cheapest }

            let printsBySet = Dictionary(grouping: card.prints, by: { $0.setName })
            for (setName, prints) in printsBySet {
                guard let e = setExpansion[setName] else { continue }
                let found = (productsByExpansionName["\(e)|\(k)"] ?? []).compactMap { id in prices[id] }
                    .sorted { $0.steady < $1.steady }
                guard !found.isEmpty else { continue }
                let ordered = prints.sorted {
                    let r0 = rarityRank[$0.rarity.lowercased()] ?? 3, r1 = rarityRank[$1.rarity.lowercased()] ?? 3
                    let p0 = $0.price ?? 0, p1 = $1.price ?? 0
                    return (p0 > 0 && p1 > 0 && p0 != p1) ? p0 < p1 : r0 < r1
                }
                let n = ordered.count, m = found.count
                for (i, p) in ordered.enumerated() {
                    // Same count: pair in order. Otherwise spread the prints over the products.
                    let j: Int
                    if n == m { j = i }
                    else if n == 1 { j = 0 }
                    else { j = Int((Double(i) * Double(m - 1) / Double(n - 1)).rounded()) }
                    let value = found[min(j, m - 1)].shown
                    byPrint[CardmarketGuide.printKey(k, p.setCode, p.rarity)] = value
                    let ck = CardmarketGuide.codeKey(k, p.setCode)
                    byCode[ck] = min(byCode[ck] ?? value, value)
                }
            }
        }

        let created = priceFile.createdAt.flatMap { cardmarketDate($0) } ?? Date()
        return CardmarketGuide(createdAt: created, byPrint: byPrint, byCode: byCode, byCard: byCard)
    }

    /// "2026-12-21T02:47:02+0100"
    static func cardmarketDate(_ s: String) -> Date? {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd'T'HH:mm:ssZ"
        return f.date(from: s)
    }
}
