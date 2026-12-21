import Foundation

struct PrintRef: Hashable {
    let cardIndex: Int
    let printIndex: Int
}

/// Immutable, thread-safe lookup structure over the whole card pool.
final class CardIndex: @unchecked Sendable {
    let cards: [CardInfo]
    let sets: [CardSetInfo]
    let builtAt: Date

    private let byId: [Int: Int]
    private let byNameKey: [String: Int]
    private let byWordKey: [String: Int]
    private let byCodeKey: [String: [PrintRef]]
    private let nameBytes: [[UInt8]]
    private let nameKeys: [String]
    /// Words of each name ("zoroa", "the", "magistus", …) for typo-tolerant search.
    private let nameWords: [[[UInt8]]]
    let setPrefixes: [String: String]   // "BETB" -> "Beyond The Brave"
    /// Cardmarket trend prices per print, when downloaded.
    let cardmarket: CardmarketGuide?

    static let empty = CardIndex(cards: [], sets: [])

    /// Same index with other Cardmarket prices (the lookup tables are shared, not rebuilt).
    init(copying other: CardIndex, cardmarket: CardmarketGuide?) {
        cards = other.cards
        sets = other.sets
        builtAt = other.builtAt
        byId = other.byId
        byNameKey = other.byNameKey
        byWordKey = other.byWordKey
        byCodeKey = other.byCodeKey
        nameBytes = other.nameBytes
        nameKeys = other.nameKeys
        nameWords = other.nameWords
        setPrefixes = other.setPrefixes
        self.cardmarket = cardmarket
    }

    init(cards: [CardInfo], sets: [CardSetInfo], cardmarket: CardmarketGuide? = nil) {
        self.cards = cards
        self.cardmarket = cardmarket
        self.builtAt = Date()
        var byId: [Int: Int] = [:]
        var byNameKey: [String: Int] = [:]
        var byWordKey: [String: Int] = [:]
        var byCodeKey: [String: [PrintRef]] = [:]
        var nameBytes: [[UInt8]] = []
        var nameKeys: [String] = []
        var nameWords: [[[UInt8]]] = []
        var prefixes: [String: String] = [:]
        nameBytes.reserveCapacity(cards.count)
        nameKeys.reserveCapacity(cards.count)

        for (i, card) in cards.enumerated() {
            byId[card.id] = i
            for alt in card.imageIds where byId[alt] == nil { byId[alt] = i }
            let key = NameKey.make(card.name)
            if byNameKey[key] == nil { byNameKey[key] = i }
            let wordKey = NameKey.words(card.name)
            if !wordKey.isEmpty, byWordKey[wordKey] == nil { byWordKey[wordKey] = i }
            nameKeys.append(key)
            nameWords.append(Self.words(card.name).map { Array($0.utf8) })
            nameBytes.append(Array(key.utf8))
            for (p, print) in card.prints.enumerated() {
                if let k = SetCode.key(print.setCode) {
                    byCodeKey[k, default: []].append(PrintRef(cardIndex: i, printIndex: p))
                }
                let prefix = SetCode.prefix(print.setCode)
                if prefixes[prefix] == nil { prefixes[prefix] = print.setName }
            }
        }
        var allSets = sets
        if allSets.isEmpty {
            allSets = prefixes.map { CardSetInfo(name: $0.value, code: $0.key, cardCount: 0, date: nil) }
        }
        self.sets = allSets.sorted { ($0.date ?? "") > ($1.date ?? "") }
        self.byId = byId
        self.byNameKey = byNameKey
        self.byWordKey = byWordKey
        self.byCodeKey = byCodeKey
        self.nameBytes = nameBytes
        self.nameKeys = nameKeys
        self.nameWords = nameWords
        self.setPrefixes = prefixes
    }

    var isEmpty: Bool { cards.isEmpty }

    // MARK: Lookups

    func card(id: Int) -> CardInfo? {
        guard let i = byId[id] else { return nil }
        return cards[i]
    }

    /// Exact name match, falling back to the same words in another order
    /// (other apps sometimes use a different English name than YGOPRODeck).
    func card(named name: String) -> CardInfo? {
        guard let i = cardIndex(named: name) else { return nil }
        return cards[i]
    }

    func cardIndex(named name: String) -> Int? {
        if let i = byNameKey[NameKey.make(name)] { return i }
        let words = NameKey.words(name)
        return words.isEmpty ? nil : byWordKey[words]
    }

    func print(_ ref: PrintRef) -> CardPrint {
        cards[ref.cardIndex].prints[ref.printIndex]
    }

    /// Exact (language independent) set code lookup.
    func prints(forCode code: String) -> [PrintRef] {
        guard let key = SetCode.key(code) else { return [] }
        return byCodeKey[key] ?? []
    }

    /// Resolves a card from what a CSV/deck list gives us: set code first, then name.
    func resolve(name: String, setCode: String) -> CardInfo? {
        if !setCode.isEmpty {
            let refs = prints(forCode: setCode)
            var seen = Set<Int>()
            let candidates = refs.map(\.cardIndex).filter { seen.insert($0).inserted }
            let key = NameKey.make(name)
            if let i = candidates.first(where: { name.isEmpty || nameKeys[$0] == key }) { return cards[i] }
            if let i = cardIndex(named: name), candidates.contains(i) { return cards[i] }
            // A set code belongs to one card; trust it when the name is spelled differently
            // (e.g. Sorted "Empire of Endymion" vs YGOPRODeck "Endymion Empire").
            if candidates.count == 1 { return cards[candidates[0]] }
        }
        if let c = card(named: name) { return c }
        if let m = bestNameMatch(name, minScore: 0.9) { return cards[m.index] }
        if let i = wordResolve(name) { return cards[i] }
        return nil
    }

    /// Last resort for names spelled differently than YGOPRODeck, e.g. Sorted's
    /// "Zoroa, The Magistus Victorious Verethragna" vs "Zoroa, the Magistus Verethragna":
    /// every word of the card's name must be there (small typos allowed) with at most one extra
    /// word, or one missing word for longer names. Only a single clear winner is accepted.
    func wordResolve(_ name: String) -> Int? {
        let filler: Set<String> = ["the", "of", "a", "an", "and"]
        let typed = Self.words(name).filter { !filler.contains($0) }.map { Array($0.utf8) }
        guard typed.count >= 2 else { return nil }
        func same(_ a: [UInt8], _ b: [UInt8]) -> Int? {
            if a == b { return 0 }
            let limit = min(a.count, b.count) >= 7 ? 2 : (min(a.count, b.count) >= 4 ? 1 : 0)
            return limit == 0 ? nil : Self.levenshtein(a, b, limit: limit)
        }
        var best: (index: Int, penalty: Int, distance: Int)?
        var tie = false
        for i in 0..<nameWords.count {
            let words = nameWords[i].filter { !filler.contains(String(decoding: $0, as: UTF8.self)) }
            guard !words.isEmpty, abs(words.count - typed.count) <= 1 else { continue }
            var usedTyped = Set<Int>()
            var missing = 0
            var distance = 0
            for w in words {
                var hit: (Int, Int)?
                for (t, q) in typed.enumerated() where !usedTyped.contains(t) {
                    if let d = same(q, w), d < (hit?.1 ?? Int.max) { hit = (t, d) }
                }
                if let hit { usedTyped.insert(hit.0); distance += hit.1 } else { missing += 1 }
                if missing > 1 { break }
            }
            let extra = typed.count - usedTyped.count
            let ok = (missing == 0 && extra <= 1) || (missing == 1 && extra == 0 && words.count >= 3)
            guard ok else { continue }
            let penalty = missing + extra
            if let b = best {
                if penalty < b.penalty || (penalty == b.penalty && distance < b.distance) {
                    best = (i, penalty, distance); tie = false
                } else if penalty == b.penalty && distance == b.distance {
                    tie = true
                }
            } else {
                best = (i, penalty, distance)
            }
        }
        return tie ? nil : best?.index
    }

    // MARK: OCR friendly set code lookup

    private static let confusions: [Character: [Character]] = [
        "0": ["O", "D", "Q"], "O": ["0", "D"], "D": ["0", "O"], "Q": ["0", "O"],
        "1": ["I", "L", "T"], "I": ["1", "L"], "L": ["1", "I"], "T": ["1"],
        "5": ["S"], "S": ["5"], "8": ["B"], "B": ["8"], "2": ["Z"], "Z": ["2"],
        "6": ["G"], "G": ["6"], "4": ["A"], "A": ["4"], "7": ["T"]
    ]

    /// Tries the code as read and a bounded set of OCR confusion variants.
    func resolveScannedCode(_ raw: String) -> [PrintRef] {
        let direct = prints(forCode: raw)
        if !direct.isEmpty { return direct }
        let up = raw.uppercased()
        let parts = up.split(separator: "-", maxSplits: 1)
        guard parts.count == 2 else { return [] }
        // Only consider prefixes of real sets; this keeps hyphenated rules text ("QUICK-PLAY") cheap.
        let prefixVariants = Self.variants(Array(parts[0]), limit: 48).filter { setPrefixes[$0] != nil }
        guard !prefixVariants.isEmpty else { return [] }
        let restVariants = Self.variants(Array(parts[1]), limit: 96)
        for p in prefixVariants {
            for r in restVariants {
                let refs = prints(forCode: p + "-" + r)
                if !refs.isEmpty { return refs }
            }
        }
        return []
    }

    private static func variants(_ chars: [Character], limit: Int) -> [String] {
        var results: [[Character]] = [chars]
        for (i, ch) in chars.enumerated() {
            guard let alts = confusions[ch] else { continue }
            var next = results
            for r in results {
                for a in alts {
                    var copy = r
                    copy[i] = a
                    next.append(copy)
                    if next.count >= limit { break }
                }
                if next.count >= limit { break }
            }
            results = next
            if results.count >= limit { break }
        }
        return results.map { String($0) }
    }

    // MARK: Fuzzy name matching

    struct NameMatch {
        let index: Int
        let score: Double
    }

    /// Best fuzzy match for OCR'd text. Score is 1 - (edit distance / longer length).
    func bestNameMatch(_ text: String, minScore: Double = 0.75, restrictTo allowed: Set<Int>? = nil) -> NameMatch? {
        let key = NameKey.make(text)
        guard key.count >= 3 else { return nil }
        if let i = byNameKey[key], allowed == nil || allowed!.contains(i) { return NameMatch(index: i, score: 1) }
        let q = Array(key.utf8)
        var bestIndex = -1
        var bestScore = minScore - 0.0001

        for i in 0..<nameBytes.count {
            if let allowed, !allowed.contains(i) { continue }
            let n = nameBytes[i]
            let maxLen = max(n.count, q.count)
            let lenDiff = abs(n.count - q.count)
            let upperBound = 1.0 - Double(lenDiff) / Double(maxLen)
            if upperBound <= bestScore { continue }
            let limit = Int(Double(maxLen) * (1.0 - bestScore))
            guard let d = Self.levenshtein(q, n, limit: limit) else { continue }
            let score = 1.0 - Double(d) / Double(maxLen)
            if score > bestScore {
                bestScore = score
                bestIndex = i
            }
        }
        if bestIndex >= 0 { return NameMatch(index: bestIndex, score: bestScore) }

        // Partial read (e.g. long names cut off): prefix containment.
        if key.count >= 10 {
            var candidate: Int?
            for i in 0..<nameKeys.count where nameKeys[i].hasPrefix(key) {
                if let allowed, !allowed.contains(i) { continue }
                if let c = candidate {
                    if nameKeys[i].count < nameKeys[c].count { candidate = i }
                } else {
                    candidate = i
                }
            }
            if let c = candidate {
                return NameMatch(index: c, score: max(minScore, Double(key.count) / Double(nameKeys[c].count)))
            }
        }
        return nil
    }

    /// Edit distance with an early exit once the distance is guaranteed to exceed `limit`.
    /// Lowercase ASCII words of a name, without diacritics.
    static func words(_ text: String) -> [String] {
        let folded = text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "en_US")).lowercased()
        return folded.split { !($0.isASCII && ($0.isLetter || $0.isNumber)) }.map(String.init)
    }

    /// How well one typed word fits one word of a name: 0 = exact or prefix, 1–2 = typos, nil = no match.
    private static func wordDistance(_ q: [UInt8], _ n: [UInt8]) -> Int? {
        if n.count >= q.count, n.starts(with: q) { return 0 }
        guard q.count >= 4 else { return nil }
        let limit = q.count >= 7 ? 2 : 1
        var best = levenshtein(q, n, limit: limit)
        // Still typing: compare with the start of a longer word.
        if n.count > q.count, let d = levenshtein(q, Array(n.prefix(q.count)), limit: limit) {
            best = min(best ?? d, d)
        }
        return best
    }

    /// Cards whose name contains (almost) every typed word, in any order, with small typos.
    /// One word may be wrong or missing when three or more are typed.
    private func wordSearch(_ query: String, excluding seen: Set<Int>, filter: SearchFilter, limit: Int) -> [CardInfo] {
        let filler: Set<String> = ["the", "of", "a", "an", "and"]
        let typed = Self.words(query).filter { !filler.contains($0) }.map { Array($0.utf8) }
        guard !typed.isEmpty, typed.joined().count >= 3 else { return [] }
        let required = typed.count >= 3 ? typed.count - 1 : typed.count
        var scored: [(index: Int, matched: Int, distance: Int)] = []
        for i in 0..<nameWords.count where !seen.contains(i) {
            let words = nameWords[i]
            var matched = 0
            var distance = 0
            for (n, q) in typed.enumerated() {
                var best: Int?
                for w in words {
                    if let d = Self.wordDistance(q, w) { best = min(best ?? d, d); if d == 0 { break } }
                }
                if let best { matched += 1; distance += best }
                else if typed.count - (n + 1) + matched < required { break }
            }
            if matched >= required, matches(cards[i], filter: filter) {
                scored.append((i, matched, distance))
            }
        }
        scored.sort {
            if $0.matched != $1.matched { return $0.matched > $1.matched }
            if $0.distance != $1.distance { return $0.distance < $1.distance }
            return cards[$0.index].name.count < cards[$1.index].name.count
        }
        return scored.prefix(limit).map { cards[$0.index] }
    }

    static func levenshtein(_ a: [UInt8], _ b: [UInt8], limit: Int) -> Int? {
        if a.isEmpty { return b.count <= limit ? b.count : nil }
        if b.isEmpty { return a.count <= limit ? a.count : nil }
        if abs(a.count - b.count) > limit { return nil }
        var prev = Array(0...b.count)
        var curr = [Int](repeating: 0, count: b.count + 1)
        for i in 1...a.count {
            curr[0] = i
            var rowMin = curr[0]
            let ai = a[i - 1]
            for j in 1...b.count {
                let cost = ai == b[j - 1] ? 0 : 1
                let v = min(prev[j] + 1, curr[j - 1] + 1, prev[j - 1] + cost)
                curr[j] = v
                if v < rowMin { rowMin = v }
            }
            if rowMin > limit { return nil }
            swap(&prev, &curr)
        }
        let d = prev[b.count]
        return d <= limit ? d : nil
    }

    // MARK: Search

    struct SearchFilter: Equatable {
        var kind: String = "All"          // All, Monster, Spell, Trap, Extra
        var attribute: String = "All"
        var race: String = "All"
        var setPrefixes: Set<String> = []
        var setMode: SetMode = .includesAny
        var searchText: Bool = false

        enum SetMode: String, CaseIterable {
            case includesAny = "Includes any"
            case excludes = "Excludes"
        }

        var isDefault: Bool {
            kind == "All" && attribute == "All" && race == "All" && setPrefixes.isEmpty
        }
    }

    func search(_ query: String, filter: SearchFilter = SearchFilter(), limit: Int = 300) -> [CardInfo] {
        let q = query.trimmingCharacters(in: .whitespaces).lowercased()
        let qKey = NameKey.make(q)

        // Set code ("BLGG-EN043") or set prefix ("BLGG"): list those prints first.
        var codeHits: [CardInfo] = []
        var seen = Set<Int>()
        let upper = q.uppercased()
        if upper.contains("-") {
            for ref in prints(forCode: upper) where seen.insert(ref.cardIndex).inserted {
                if matches(cards[ref.cardIndex], filter: filter) { codeHits.append(cards[ref.cardIndex]) }
            }
        } else if upper.count >= 3, setPrefixes[upper] != nil {
            for (i, card) in cards.enumerated() where card.prints.contains(where: { SetCode.prefix($0.setCode) == upper }) {
                if matches(card, filter: filter), seen.insert(i).inserted { codeHits.append(card) }
            }
            codeHits.sort { a, b in
                let ca = a.prints.first { SetCode.prefix($0.setCode) == upper }?.setCode ?? ""
                let cb = b.prints.first { SetCode.prefix($0.setCode) == upper }?.setCode ?? ""
                return ca < cb
            }
        }

        var prefixHits: [CardInfo] = []
        var otherHits: [CardInfo] = []

        for (i, card) in cards.enumerated() where !seen.contains(i) {
            if !matches(card, filter: filter) { continue }
            if qKey.isEmpty {
                otherHits.append(card)
            } else if nameKeys[i].hasPrefix(qKey) {
                prefixHits.append(card)
            } else if nameKeys[i].contains(qKey) || (card.archetype.map { NameKey.make($0).contains(qKey) } ?? false) {
                otherHits.append(card)
            } else if filter.searchText, card.desc.lowercased().contains(q) {
                otherHits.append(card)
            }
        }
        prefixHits.sort { $0.name.count != $1.name.count ? $0.name.count < $1.name.count : $0.name < $1.name }
        if !qKey.isEmpty { otherHits.sort { $0.name < $1.name } }
        var hits = codeHits + prefixHits + otherHits
        // Words in another order, skipped words ("zoroa magistus") or typos ("verethargna").
        if qKey.count >= 3, hits.count < limit {
            let found = Set(hits.map { $0.id })
            let skip = Set(cards.indices.filter { found.contains(cards[$0].id) })
            hits += wordSearch(q, excluding: skip, filter: filter, limit: limit - hits.count)
        }
        return Array(hits.prefix(limit))
    }

    private func matches(_ card: CardInfo, filter: SearchFilter) -> Bool {
        switch filter.kind {
        case "Monster": if !card.isMonster { return false }
        case "Spell": if !card.isSpell { return false }
        case "Trap": if !card.isTrap { return false }
        case "Extra": if !card.isExtraDeck { return false }
        default: break
        }
        if filter.attribute != "All", card.attribute?.uppercased() != filter.attribute.uppercased() { return false }
        if filter.race != "All", card.race != filter.race { return false }
        if !filter.setPrefixes.isEmpty {
            let has = card.prints.contains { filter.setPrefixes.contains(SetCode.prefix($0.setCode)) }
            switch filter.setMode {
            case .includesAny: if !has { return false }
            case .excludes: if has { return false }
            }
        }
        return true
    }

    var allRaces: [String] {
        Array(Set(cards.compactMap { $0.race })).sorted()
    }
}
