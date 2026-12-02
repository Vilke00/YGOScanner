import Foundation

struct ParsedDeckCard: Identifiable {
    let id = UUID()
    var cardId: Int
    var name: String
    var board: DeckBoard
    var quantity: Int
    var setCode: String = ""
    var resolved: Bool
}

struct ParsedDeck {
    var name: String = ""
    var cards: [ParsedDeckCard] = []
    var unresolved: [String] = []

    var total: Int { cards.reduce(0) { $0 + $1.quantity } }
    func count(_ board: DeckBoard) -> Int { cards.filter { $0.board == board }.reduce(0) { $0 + $1.quantity } }

    /// Merges duplicate lines (same card + board).
    mutating func normalize() {
        var merged: [ParsedDeckCard] = []
        for c in cards {
            if let i = merged.firstIndex(where: { $0.board == c.board && NameKey.make($0.name) == NameKey.make(c.name) }) {
                merged[i].quantity += c.quantity
            } else {
                merged.append(c)
            }
        }
        cards = merged
    }
}

enum DeckIOError: LocalizedError {
    case empty
    case noDeckFound

    var errorDescription: String? {
        switch self {
        case .empty: return "Nothing to import."
        case .noDeckFound:
            return "No deck list found on that page. Download the .ydk file (or copy the deck list / ydke:// link) and import that instead."
        }
    }
}

/// Reads deck lists from the formats people share online:
/// YDK files, ydke:// links, plain text lists ("3 Ash Blossom & Joyous Spring", "3x …", "… x3"),
/// Sorted CSV deck exports and web pages that embed a ydke link or YGOPRODeck deck data.
enum DeckParser {
    static func parse(_ text: String, index: CardIndex) throws -> ParsedDeck {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw DeckIOError.empty }

        if let range = trimmed.range(of: #"ydke://[A-Za-z0-9+/=!]+"#, options: .regularExpression) {
            return parseYDKE(String(trimmed[range]), index: index)
        }
        let lower = trimmed.lowercased()
        if lower.contains("#main") || lower.contains("!side") || lower.contains("#extra") {
            return parseYDK(trimmed, index: index)
        }
        if lower.contains("list type,list name") {
            return parseSortedDeck(trimmed, index: index)
        }
        return parseList(trimmed, index: index)
    }

    // MARK: YDK

    static func parseYDK(_ text: String, index: CardIndex) -> ParsedDeck {
        var deck = ParsedDeck()
        var board: DeckBoard = .main
        var order: [(Int, DeckBoard)] = []
        for raw in text.components(separatedBy: .newlines) {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { continue }
            let l = line.lowercased()
            if l.hasPrefix("#main") { board = .main; continue }
            if l.hasPrefix("#extra") { board = .extra; continue }
            if l.hasPrefix("!side") { board = .side; continue }
            if l.hasPrefix("#") || l.hasPrefix("!") { continue }
            if let id = Int(line.filter { $0.isNumber }) { order.append((id, board)) }
        }
        add(ids: order, to: &deck, index: index)
        return deck
    }

    // MARK: ydke://

    static func parseYDKE(_ url: String, index: CardIndex) -> ParsedDeck {
        var deck = ParsedDeck()
        let body = url.replacingOccurrences(of: "ydke://", with: "")
        let parts = body.split(separator: "!", omittingEmptySubsequences: false).map(String.init)
        let boards: [DeckBoard] = [.main, .extra, .side]
        var order: [(Int, DeckBoard)] = []
        for (i, part) in parts.prefix(3).enumerated() where !part.isEmpty {
            guard let data = Data(base64Encoded: part) else { continue }
            let bytes = [UInt8](data)
            var j = 0
            while j + 3 < bytes.count {
                let v = Int(bytes[j]) | Int(bytes[j + 1]) << 8 | Int(bytes[j + 2]) << 16 | Int(bytes[j + 3]) << 24
                order.append((v, boards[i]))
                j += 4
            }
        }
        add(ids: order, to: &deck, index: index)
        return deck
    }

    static func makeYDKE(_ entries: [(cardId: Int, board: DeckBoard, quantity: Int)]) -> String {
        func encode(_ board: DeckBoard) -> String {
            var bytes: [UInt8] = []
            for e in entries where e.board == board && e.cardId > 0 {
                for _ in 0..<e.quantity {
                    let v = UInt32(truncatingIfNeeded: e.cardId)
                    bytes.append(UInt8(v & 0xFF))
                    bytes.append(UInt8((v >> 8) & 0xFF))
                    bytes.append(UInt8((v >> 16) & 0xFF))
                    bytes.append(UInt8((v >> 24) & 0xFF))
                }
            }
            return Data(bytes).base64EncodedString()
        }
        return "ydke://" + encode(.main) + "!" + encode(.extra) + "!" + encode(.side) + "!"
    }

    private static func add(ids: [(Int, DeckBoard)], to deck: inout ParsedDeck, index: CardIndex) {
        for (id, board) in ids {
            if let card = index.card(id: id) {
                deck.cards.append(ParsedDeckCard(cardId: card.id, name: card.name, board: board, quantity: 1, resolved: true))
            } else {
                deck.unresolved.append("#\(id)")
            }
        }
        deck.normalize()
    }

    // MARK: Plain text list

    static func parseList(_ text: String, index: CardIndex) -> ParsedDeck {
        var deck = ParsedDeck()
        var board: DeckBoard? = nil
        let countFirst = try? NSRegularExpression(pattern: #"^(\d{1,2})\s*[xX×]?\s+(.+)$"#)
        let countLast = try? NSRegularExpression(pattern: #"^(.+?)\s+[xX×]\s*(\d{1,2})$"#)
        let codeSuffix = try? NSRegularExpression(pattern: #"\s*[\(\[]([A-Za-z0-9]{2,5}-[A-Za-z0-9]{2,7})[\)\]]\s*$"#)

        for raw in text.components(separatedBy: .newlines) {
            var line = raw.trimmingCharacters(in: .whitespaces)
            line = line.trimmingCharacters(in: CharacterSet(charactersIn: "-•*\t "))
            if line.isEmpty { continue }
            let l = line.lowercased()

            // Section headers.
            let headerText = l.replacingOccurrences(of: #"[\(\[:]?\s*\d*\s*(cards?)?[\)\]]?\s*:?$"#, with: "", options: .regularExpression)
                .trimmingCharacters(in: .whitespaces)
            if ["main", "main deck", "maindeck", "#main", "monster", "monsters", "spell", "spells", "trap", "traps",
                "spell cards", "trap cards", "monster cards"].contains(headerText) { board = .main; continue }
            if ["extra", "extra deck", "#extra", "extradeck"].contains(headerText) { board = .extra; continue }
            if ["side", "side deck", "!side", "sidedeck", "side board", "sideboard"].contains(headerText) { board = .side; continue }
            if l.hasPrefix("#") || l.hasPrefix("//") { continue }

            var quantity = 1
            var name = line
            var hadCount = false
            let ns = line as NSString
            let full = NSRange(location: 0, length: ns.length)
            if let m = countFirst?.firstMatch(in: line, range: full) {
                quantity = Int(ns.substring(with: m.range(at: 1))) ?? 1
                name = ns.substring(with: m.range(at: 2))
                hadCount = true
            } else if let m = countLast?.firstMatch(in: line, range: full) {
                name = ns.substring(with: m.range(at: 1))
                quantity = Int(ns.substring(with: m.range(at: 2))) ?? 1
                hadCount = true
            }
            var setCode = ""
            let nameNS = name as NSString
            if let m = codeSuffix?.firstMatch(in: name, range: NSRange(location: 0, length: nameNS.length)) {
                setCode = nameNS.substring(with: m.range(at: 1)).uppercased()
                name = nameNS.substring(to: m.range.location)
            }
            name = name.trimmingCharacters(in: .whitespaces)
            guard !name.isEmpty, quantity > 0 else { continue }

            var resolvedCard = index.resolve(name: name, setCode: setCode)
            if resolvedCard == nil, let whole = index.card(named: line) {
                // Names that start with a number, e.g. "7 Colored Fish".
                resolvedCard = whole
                quantity = 1
            }
            if let card = resolvedCard {
                let b = board ?? (card.isExtraDeck ? .extra : .main)
                deck.cards.append(ParsedDeckCard(cardId: card.id, name: card.name, board: b, quantity: quantity, setCode: setCode, resolved: true))
            } else {
                deck.unresolved.append(name)
                // Only keep unknown lines that look like card entries ("3 Something"), not headers / totals.
                if hadCount {
                    deck.cards.append(ParsedDeckCard(cardId: 0, name: name, board: board ?? .main, quantity: quantity, setCode: setCode, resolved: false))
                }
            }
        }
        deck.normalize()
        return deck
    }

    // MARK: Sorted CSV (deck rows only)

    static func parseSortedDeck(_ text: String, index: CardIndex) -> ParsedDeck {
        var deck = ParsedDeck()
        for row in SortedCSV.parseRows(text) {
            if deck.name.isEmpty, row.listType.lowercased() == "deck" { deck.name = row.listName }
            let card = index.resolve(name: row.cardName, setCode: row.cardNumber)
            let board = row.board.isEmpty ? ((card?.isExtraDeck ?? false) ? DeckBoard.extra : .main) : DeckBoard.parse(row.board)
            deck.cards.append(ParsedDeckCard(cardId: card?.id ?? 0, name: card?.name ?? row.cardName, board: board,
                                             quantity: row.quantity, setCode: row.cardNumber, resolved: card != nil))
            if card == nil { deck.unresolved.append(row.cardName) }
        }
        deck.normalize()
        return deck
    }

    // MARK: Web pages

    static func fetch(_ url: URL, index: CardIndex) async throws -> ParsedDeck {
        var request = URLRequest(url: url)
        request.setValue("Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1", forHTTPHeaderField: "User-Agent")
        let (data, _) = try await URLSession.shared.data(for: request)
        let html = String(decoding: data, as: UTF8.self)
        var deck = try parseHTML(html, index: index)
        if deck.name.isEmpty { deck.name = pageTitle(html) ?? "" }
        return deck
    }

    static func parseHTML(_ html: String, index: CardIndex) throws -> ParsedDeck {
        if let r = html.range(of: #"ydke://[A-Za-z0-9+/=!]+"#, options: .regularExpression) {
            return parseYDKE(String(html[r]), index: index)
        }
        // YGOPRODeck deck pages embed the lists as JS arrays of passcodes.
        var order: [(Int, DeckBoard)] = []
        let vars: [(String, DeckBoard)] = [("maindeckjs", .main), ("extradeckjs", .extra), ("sidedeckjs", .side)]
        for (name, board) in vars {
            let pattern = name + #"\s*=\s*'?(\[[^\]]*\])"#
            guard let r = html.range(of: pattern, options: .regularExpression) else { continue }
            let chunk = String(html[r])
            let ids = chunk.components(separatedBy: CharacterSet.decimalDigits.inverted).compactMap { Int($0) }.filter { $0 > 999 }
            order.append(contentsOf: ids.map { ($0, board) })
        }
        if !order.isEmpty {
            var deck = ParsedDeck()
            add(ids: order, to: &deck, index: index)
            return deck
        }
        // Hidden inputs / data attributes holding JSON arrays of passcodes.
        let unescaped = html.replacingOccurrences(of: "&quot;", with: "\"")
        let inputs: [(String, DeckBoard)] = [("main_deck", .main), ("extra_deck", .extra), ("side_deck", .side)]
        for (name, board) in inputs {
            let pattern = name + #""[^>]*value="?'?(\[[^\]]*\])"#
            guard let r = unescaped.range(of: pattern, options: .regularExpression) else { continue }
            let ids = String(unescaped[r]).components(separatedBy: CharacterSet.decimalDigits.inverted)
                .compactMap { Int($0) }.filter { $0 > 999 }
            order.append(contentsOf: ids.map { ($0, board) })
        }
        if !order.isEmpty {
            var deck = ParsedDeck()
            add(ids: order, to: &deck, index: index)
            return deck
        }
        // Card links inside the main / extra / side sections (one link per copy).
        if let linkDeck = parseCardLinks(html, index: index), !linkDeck.cards.isEmpty {
            return linkDeck
        }
        // A pasted YDK inside a <pre>/<textarea>.
        if html.contains("#main") {
            let stripped = html.replacingOccurrences(of: "<[^>]+>", with: "\n", options: .regularExpression)
            let deck = parseYDK(stripped, index: index)
            if !deck.cards.isEmpty { return deck }
        }
        throw DeckIOError.noDeckFound
    }

    /// Last resort for deck pages: collect "/card/?search=<passcode>" links per section.
    private static func parseCardLinks(_ html: String, index: CardIndex) -> ParsedDeck? {
        guard let regex = try? NSRegularExpression(pattern: #"card/\?search=(\d{4,9})"#) else { return nil }
        let ns = html as NSString
        let matches = regex.matches(in: html, range: NSRange(location: 0, length: ns.length))
        guard !matches.isEmpty else { return nil }
        func position(_ marker: String) -> Int? {
            let r = ns.range(of: marker, options: .caseInsensitive)
            return r.location == NSNotFound ? nil : r.location
        }
        let mainStart = position("id=\"main_deck") ?? position("Main Deck")
        let extraStart = position("id=\"extra_deck") ?? position("Extra Deck (")
        let sideStart = position("id=\"side_deck") ?? position("Side Deck (")
        var order: [(Int, DeckBoard)] = []
        for m in matches {
            guard let id = Int(ns.substring(with: m.range(at: 1))) else { continue }
            let loc = m.range.location
            if let mainStart, loc < mainStart { continue }
            var board: DeckBoard = .main
            if let extraStart, loc > extraStart { board = .extra }
            if let sideStart, loc > sideStart, sideStart > (extraStart ?? 0) { board = .side }
            if mainStart == nil && extraStart == nil, let card = index.card(id: id), card.isExtraDeck { board = .extra }
            order.append((id, board))
        }
        guard !order.isEmpty else { return nil }
        var deck = ParsedDeck()
        add(ids: order, to: &deck, index: index)
        return deck
    }

    private static func pageTitle(_ html: String) -> String? {
        guard let r = html.range(of: #"<title>[^<]*</title>"#, options: [.regularExpression, .caseInsensitive]) else { return nil }
        let title = String(html[r])
            .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            .components(separatedBy: "|").first?
            .trimmingCharacters(in: .whitespacesAndNewlines)
        return title?.isEmpty == false ? title : nil
    }
}

enum DeckExporter {
    static func ydk(_ deck: Deck) -> String {
        var lines = ["#created by DuelVault", "#main"]
        for e in deck.sortedEntries where e.boardValue == .main && e.cardId > 0 {
            lines.append(contentsOf: Array(repeating: String(e.cardId), count: e.quantity))
        }
        lines.append("#extra")
        for e in deck.sortedEntries where e.boardValue == .extra && e.cardId > 0 {
            lines.append(contentsOf: Array(repeating: String(e.cardId), count: e.quantity))
        }
        lines.append("!side")
        for e in deck.sortedEntries where e.boardValue == .side && e.cardId > 0 {
            lines.append(contentsOf: Array(repeating: String(e.cardId), count: e.quantity))
        }
        return lines.joined(separator: "\n") + "\n"
    }

    static func ydke(_ deck: Deck) -> String {
        DeckParser.makeYDKE(deck.sortedEntries.map { (cardId: $0.cardId, board: $0.boardValue, quantity: $0.quantity) })
    }

    static func textList(_ deck: Deck) -> String {
        var out: [String] = []
        for board in DeckBoard.allCases {
            let entries = deck.sortedEntries.filter { $0.boardValue == board }
            guard !entries.isEmpty else { continue }
            out.append("\(board.rawValue) (\(entries.reduce(0) { $0 + $1.quantity }))")
            for e in entries { out.append("\(e.quantity) \(e.cardName)") }
            out.append("")
        }
        return out.joined(separator: "\n")
    }

    static func missingList(_ analysis: DeckAnalysis) -> String {
        analysis.missing.map { "\($0.missing) \($0.name)" }.joined(separator: "\n")
    }
}
