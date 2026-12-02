import Foundation

/// One printing of a card (set code + rarity). Prices from YGOPRODeck are TCGplayer based (USD).
struct CardPrint: Codable, Hashable {
    var setName: String
    var setCode: String
    var rarity: String
    var rarityCode: String?
    var price: Double?
}

/// Compact card record stored on device (built from the YGOPRODeck API).
struct CardInfo: Codable, Identifiable, Hashable {
    var id: Int
    var name: String
    var type: String
    var frameType: String
    var desc: String
    var atk: Int?
    var def: Int?
    var level: Int?
    var race: String?
    var attribute: String?
    var archetype: String?
    var linkval: Int?
    var scale: Int?
    var imageIds: [Int]
    var prints: [CardPrint]
    var cardmarketPrice: Double?
    var tcgplayerPrice: Double?
    var banTCG: String?

    var isExtraDeck: Bool {
        let f = frameType.lowercased()
        return f.contains("fusion") || f.contains("synchro") || f.contains("xyz") || f.contains("link")
    }

    var isMonster: Bool { type.lowercased().contains("monster") || type.lowercased().contains("token") }
    var isSpell: Bool { type.lowercased().contains("spell") }
    var isTrap: Bool { type.lowercased().contains("trap") }

    var kindLabel: String {
        if isSpell { return "Spell" }
        if isTrap { return "Trap" }
        return "Monster"
    }

    /// Short type line, e.g. "[Spellcaster / Effect]" or "[Spell Card · Quick-Play]".
    var typeLine: String {
        if isSpell || isTrap {
            let sub = race ?? "Normal"
            return "\(isSpell ? "Spell" : "Trap") Card · \(sub)"
        }
        var parts: [String] = []
        if let race { parts.append(race) }
        let extras = type
            .replacingOccurrences(of: " Monster", with: "")
            .split(separator: " ")
            .map(String.init)
        parts.append(contentsOf: extras)
        return parts.joined(separator: " / ")
    }

    var statsLine: String? {
        guard isMonster else { return nil }
        var s: [String] = []
        if let linkval { s.append("LINK-\(linkval)") }
        else if let level {
            s.append(frameType.lowercased().contains("xyz") ? "Rank \(level)" : "Level \(level)")
        }
        if let scale { s.append("Scale \(scale)") }
        if let atk { s.append("ATK \(atk < 0 ? "?" : String(atk))") }
        if linkval == nil, let def { s.append("DEF \(def < 0 ? "?" : String(def))") }
        return s.joined(separator: " · ")
    }

    /// Distinct rarities printed under the same set code (language independent).
    func prints(matchingCode code: String) -> [CardPrint] {
        guard let key = SetCode.key(code) else { return [] }
        return prints.filter { SetCode.key($0.setCode) == key }
    }
}

struct CardSetInfo: Codable, Hashable, Identifiable {
    var name: String
    var code: String
    var cardCount: Int
    var date: String?

    var id: String { code + "|" + name }
}

// MARK: - Set code helpers

enum SetCode {
    private static let languageCodes = ["EN", "DE", "FR", "IT", "SP", "PT", "JP", "JA", "KR", "AE", "ES"]
    private static let singleLetterLanguages: Set<Character> = ["E", "G", "F", "I", "S", "P", "D"]

    /// Normalizes a set code to a language independent key: "BETB-DE009" -> "BETB-009",
    /// "L26D-ENX39" -> "L26D-X39", "LOB-E001" -> "LOB-001".
    static func key(_ raw: String) -> String? {
        let up = raw.uppercased()
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "—", with: "-")
            .replacingOccurrences(of: "–", with: "-")
        let parts = up.split(separator: "-", maxSplits: 1, omittingEmptySubsequences: false)
        guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
        let prefix = String(parts[0])
        var rest = String(parts[1])
        for lang in languageCodes where rest.hasPrefix(lang) && rest.count > lang.count + 1 {
            rest.removeFirst(lang.count)
            return prefix + "-" + rest
        }
        if rest.count == 4, let first = rest.first, singleLetterLanguages.contains(first),
           rest.dropFirst().allSatisfy({ $0.isNumber }) {
            rest.removeFirst()
        }
        return prefix + "-" + rest
    }

    /// Prefix before the dash: "BETB-EN009" -> "BETB".
    static func prefix(_ raw: String) -> String {
        String(raw.split(separator: "-").first ?? Substring(raw)).uppercased()
    }

    /// Language letters inside a set code: "BETB-DE009" -> "DE".
    static func languagePart(_ raw: String) -> String? {
        let parts = raw.uppercased().split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return nil }
        let rest = String(parts[1])
        for lang in languageCodes where rest.hasPrefix(lang) { return lang }
        return nil
    }
}

// MARK: - YGOPRODeck API decoding (tolerant: bad records are skipped, numbers may be strings)

struct FailableDecodable<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws {
        value = try? T(from: decoder)
    }
}

struct APICardResponse: Decodable {
    let data: [FailableDecodable<APICard>]
}

struct APICard: Decodable {
    let id: Int
    let name: String
    let type: String
    let frameType: String
    let desc: String
    let atk: Int?
    let def: Int?
    let level: Int?
    let race: String?
    let attribute: String?
    let archetype: String?
    let linkval: Int?
    let scale: Int?
    let sets: [CardPrint]
    let imageIds: [Int]
    let cardmarketPrice: Double?
    let tcgplayerPrice: Double?
    let banTCG: String?

    private enum CodingKeys: String, CodingKey {
        case id, name, type, frameType, desc, atk, def, level, race, attribute, archetype, linkval, scale
        case cardSets = "card_sets"
        case cardImages = "card_images"
        case cardPrices = "card_prices"
        case banlistInfo = "banlist_info"
    }

    private struct APISet: Decodable {
        let setName: String?
        let setCode: String?
        let setRarity: String?
        let setRarityCode: String?
        let setPrice: String?
        private enum CodingKeys: String, CodingKey {
            case setName = "set_name"
            case setCode = "set_code"
            case setRarity = "set_rarity"
            case setRarityCode = "set_rarity_code"
            case setPrice = "set_price"
        }
    }

    private struct APIImage: Decodable {
        let id: Int?
    }

    private struct APIPrice: Decodable {
        let cardmarketPrice: String?
        let tcgplayerPrice: String?
        private enum CodingKeys: String, CodingKey {
            case cardmarketPrice = "cardmarket_price"
            case tcgplayerPrice = "tcgplayer_price"
        }
    }

    private struct APIBan: Decodable {
        let banTcg: String?
        private enum CodingKeys: String, CodingKey {
            case banTcg = "ban_tcg"
        }
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(Int.self, forKey: .id)
        name = try c.decode(String.self, forKey: .name)
        type = (try? c.decode(String.self, forKey: .type)) ?? ""
        frameType = (try? c.decode(String.self, forKey: .frameType)) ?? ""
        desc = (try? c.decode(String.self, forKey: .desc)) ?? ""
        atk = APICard.flexInt(c, .atk)
        def = APICard.flexInt(c, .def)
        level = APICard.flexInt(c, .level)
        race = try? c.decode(String.self, forKey: .race)
        attribute = try? c.decode(String.self, forKey: .attribute)
        archetype = try? c.decode(String.self, forKey: .archetype)
        linkval = APICard.flexInt(c, .linkval)
        scale = APICard.flexInt(c, .scale)

        let apiSets = (try? c.decode([FailableDecodable<APISet>].self, forKey: .cardSets))?.compactMap { $0.value } ?? []
        sets = apiSets.compactMap { s in
            guard let code = s.setCode, !code.isEmpty else { return nil }
            return CardPrint(
                setName: s.setName ?? "",
                setCode: code,
                rarity: s.setRarity ?? "",
                rarityCode: s.setRarityCode,
                price: APICard.money(s.setPrice)
            )
        }
        let images = (try? c.decode([FailableDecodable<APIImage>].self, forKey: .cardImages))?.compactMap { $0.value?.id } ?? []
        imageIds = images.isEmpty ? [id] : images
        let prices = (try? c.decode([FailableDecodable<APIPrice>].self, forKey: .cardPrices))?.compactMap { $0.value }.first
        cardmarketPrice = APICard.money(prices?.cardmarketPrice)
        tcgplayerPrice = APICard.money(prices?.tcgplayerPrice)
        banTCG = (try? c.decode(APIBan.self, forKey: .banlistInfo))?.banTcg
    }

    private static func flexInt(_ c: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) -> Int? {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let v = try? c.decode(Double.self, forKey: key) { return Int(v) }
        if let s = try? c.decode(String.self, forKey: key) { return Int(s) }
        return nil
    }

    static func money(_ s: String?) -> Double? {
        guard let s, let v = Double(s), v > 0 else { return nil }
        return v
    }

    var cardInfo: CardInfo {
        CardInfo(
            id: id, name: name, type: type, frameType: frameType, desc: desc,
            atk: atk, def: def, level: level, race: race, attribute: attribute,
            archetype: archetype, linkval: linkval, scale: scale,
            imageIds: imageIds, prints: sets,
            cardmarketPrice: cardmarketPrice, tcgplayerPrice: tcgplayerPrice, banTCG: banTCG
        )
    }
}

struct APISetInfo: Decodable {
    let setName: String?
    let setCode: String?
    let numOfCards: Int?
    let tcgDate: String?

    private enum CodingKeys: String, CodingKey {
        case setName = "set_name"
        case setCode = "set_code"
        case numOfCards = "num_of_cards"
        case tcgDate = "tcg_date"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        setName = try? c.decode(String.self, forKey: .setName)
        setCode = try? c.decode(String.self, forKey: .setCode)
        if let n = try? c.decode(Int.self, forKey: .numOfCards) {
            numOfCards = n
        } else if let s = try? c.decode(String.self, forKey: .numOfCards) {
            numOfCards = Int(s)
        } else {
            numOfCards = nil
        }
        tcgDate = try? c.decode(String.self, forKey: .tcgDate)
    }
}
