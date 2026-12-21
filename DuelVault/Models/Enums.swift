import Foundation

// MARK: - Price source

enum PriceSource: String, CaseIterable, Identifiable {
    case cardmarket
    case tcgplayer

    var id: String { rawValue }

    var label: String {
        switch self {
        case .cardmarket: return "Cardmarket"
        case .tcgplayer: return "TCGplayer"
        }
    }

    var currencySymbol: String {
        switch self {
        case .cardmarket: return "€"
        case .tcgplayer: return "$"
        }
    }

    var currencyCode: String {
        switch self {
        case .cardmarket: return "EUR"
        case .tcgplayer: return "USD"
        }
    }

    static let storageKey = "priceSource"
}

// MARK: - Condition (raw values match the Sorted CSV export, e.g. "NearMint")

enum CardCondition: String, CaseIterable, Identifiable {
    case mint = "Mint"
    case nearMint = "NearMint"
    case excellent = "Excellent"
    case good = "Good"
    case lightPlayed = "LightPlayed"
    case played = "Played"
    case poor = "Poor"

    var id: String { rawValue }

    var label: String {
        switch self {
        case .mint: return "Mint"
        case .nearMint: return "Near Mint"
        case .excellent: return "Excellent"
        case .good: return "Good"
        case .lightPlayed: return "Light Played"
        case .played: return "Played"
        case .poor: return "Poor"
        }
    }

    var short: String {
        switch self {
        case .mint: return "M"
        case .nearMint: return "NM"
        case .excellent: return "EX"
        case .good: return "GD"
        case .lightPlayed: return "LP"
        case .played: return "PL"
        case .poor: return "PO"
        }
    }

    /// Tolerant parser for values coming from CSV files (Sorted, TCGplayer, Cardmarket wording).
    static func parse(_ raw: String) -> CardCondition? {
        let k = raw.lowercased().filter { $0.isLetter }
        switch k {
        case "mint", "m": return .mint
        case "nearmint", "nm": return .nearMint
        case "excellent", "ex", "lightlyplayed": return .excellent
        case "good", "gd", "moderatelyplayed": return .good
        case "lightplayed", "lp": return .lightPlayed
        case "played", "pl", "heavilyplayed", "hp": return .played
        case "poor", "po", "damaged", "dmg": return .poor
        default: return nil
        }
    }

    static func label(for raw: String) -> String {
        parse(raw)?.label ?? raw
    }

    static func short(for raw: String) -> String {
        parse(raw)?.short ?? String(raw.prefix(2)).uppercased()
    }
}

// MARK: - Printing / edition (raw values match Sorted: "1st Edition", "Unlimited", "Limited")

enum Printing: String, CaseIterable, Identifiable {
    case firstEdition = "1st Edition"
    case unlimited = "Unlimited"
    case limited = "Limited"

    var id: String { rawValue }

    var short: String {
        switch self {
        case .firstEdition: return "1st"
        case .unlimited: return "Unl"
        case .limited: return "Ltd"
        }
    }

    static func short(for raw: String) -> String {
        Printing(rawValue: raw)?.short ?? raw
    }
}

// MARK: - Card language

enum CardLanguage: String, CaseIterable, Identifiable {
    case en, de, fr, it, es, pt, ja, ko

    var id: String { rawValue }

    var label: String {
        switch self {
        case .en: return "English"
        case .de: return "German"
        case .fr: return "French"
        case .it: return "Italian"
        case .es: return "Spanish"
        case .pt: return "Portuguese"
        case .ja: return "Japanese"
        case .ko: return "Korean"
        }
    }

    var flag: String {
        switch self {
        case .en: return "🇬🇧"
        case .de: return "🇩🇪"
        case .fr: return "🇫🇷"
        case .it: return "🇮🇹"
        case .es: return "🇪🇸"
        case .pt: return "🇵🇹"
        case .ja: return "🇯🇵"
        case .ko: return "🇰🇷"
        }
    }

    /// Letters this language uses inside set codes ("BETB-DE009").
    var setCodeLanguage: String {
        switch self {
        case .en: return "EN"
        case .de: return "DE"
        case .fr: return "FR"
        case .it: return "IT"
        case .es: return "SP"
        case .pt: return "PT"
        case .ja: return "JP"
        case .ko: return "KR"
        }
    }

    /// Language code embedded in a set code, e.g. "BETB-DE009" -> .de
    static func fromSetCodeLanguage(_ code: String) -> CardLanguage? {
        switch code.uppercased() {
        case "EN", "E": return .en
        case "DE", "G": return .de
        case "FR", "F": return .fr
        case "IT", "I": return .it
        case "SP", "S", "ES": return .es
        case "PT", "P": return .pt
        case "JP", "JA": return .ja
        case "KR", "KO": return .ko
        default: return nil
        }
    }

    static func flag(for raw: String) -> String {
        CardLanguage(rawValue: raw.lowercased())?.flag ?? raw.uppercased()
    }
}

// MARK: - Deck boards (raw values match Sorted: "Main Deck", "Extra Deck", "Side Deck")

enum DeckBoard: String, CaseIterable, Identifiable {
    case main = "Main Deck"
    case extra = "Extra Deck"
    case side = "Side Deck"

    var id: String { rawValue }

    var sortOrder: Int {
        switch self {
        case .main: return 0
        case .extra: return 1
        case .side: return 2
        }
    }

    static func parse(_ raw: String) -> DeckBoard {
        let k = raw.lowercased()
        if k.contains("extra") { return .extra }
        if k.contains("side") { return .side }
        return .main
    }
}
