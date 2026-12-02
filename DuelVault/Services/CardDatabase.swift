import Foundation
import Observation

/// Downloads the full card pool + prices from YGOPRODeck, caches it on device and exposes a `CardIndex`.
@MainActor
@Observable
final class CardDatabase {
    static let shared = CardDatabase()

    private(set) var index: CardIndex = .empty
    private(set) var isLoading = false
    private(set) var statusText = ""
    private(set) var errorText: String?
    private(set) var lastUpdated: Date?

    private static let cardsURL = URL(string: "https://db.ygoprodeck.com/api/v7/cardinfo.php")!
    private static let setsURL = URL(string: "https://db.ygoprodeck.com/api/v7/cardsets.php")!
    private static let lastUpdatedKey = "cardDatabaseUpdatedAt"
    private static let refreshInterval: TimeInterval = 60 * 60 * 24 * 3

    private struct Snapshot: Codable {
        var cards: [CardInfo]
        var sets: [CardSetInfo]
    }

    private nonisolated static var storeURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cards-v1.json")
    }

    var isReady: Bool { !index.isEmpty }

    init() {
        let t = UserDefaults.standard.double(forKey: Self.lastUpdatedKey)
        lastUpdated = t > 0 ? Date(timeIntervalSince1970: t) : nil
    }

    /// Loads the cached snapshot (fast) and refreshes from the network when it is missing or stale.
    func bootstrap() async {
        guard index.isEmpty, !isLoading else { return }
        isLoading = true
        statusText = "Loading card database…"
        let cached = await Task.detached(priority: .userInitiated) { () -> CardIndex? in
            guard let data = try? Data(contentsOf: CardDatabase.storeURL),
                  let snap = try? JSONDecoder().decode(Snapshot.self, from: data),
                  !snap.cards.isEmpty else { return nil }
            return CardIndex(cards: snap.cards, sets: snap.sets)
        }.value
        isLoading = false
        if let cached {
            index = cached
            statusText = ""
            let stale = (lastUpdated.map { Date().timeIntervalSince($0) > Self.refreshInterval }) ?? true
            if stale { await refresh() }
        } else {
            await refresh()
        }
    }

    /// Downloads cards, sets and prices. Prices on YGOPRODeck are refreshed daily.
    func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        errorText = nil
        statusText = index.isEmpty ? "Downloading card database (first launch, ~1 min)…" : "Updating cards & prices…"
        do {
            let (cardData, cardResp) = try await URLSession.shared.data(from: Self.cardsURL)
            if let http = cardResp as? HTTPURLResponse, http.statusCode != 200 {
                throw URLError(.badServerResponse)
            }
            let setData = try? await URLSession.shared.data(from: Self.setsURL).0
            statusText = "Indexing cards…"
            let newIndex = try await Task.detached(priority: .userInitiated) { () throws -> CardIndex in
                let decoded = try JSONDecoder().decode(APICardResponse.self, from: cardData)
                let cards = decoded.data.compactMap { $0.value?.cardInfo }
                var sets: [CardSetInfo] = []
                if let setData, let apiSets = try? JSONDecoder().decode([FailableDecodable<APISetInfo>].self, from: setData) {
                    var seen = Set<String>()
                    for s in apiSets.compactMap({ $0.value }) {
                        guard let name = s.setName, let code = s.setCode, !code.isEmpty else { continue }
                        if seen.insert(code + name).inserted {
                            sets.append(CardSetInfo(name: name, code: code.uppercased(), cardCount: s.numOfCards ?? 0, date: s.tcgDate))
                        }
                    }
                }
                let snap = Snapshot(cards: cards, sets: sets)
                if let data = try? JSONEncoder().encode(snap) {
                    try? data.write(to: CardDatabase.storeURL, options: .atomic)
                }
                return CardIndex(cards: cards, sets: sets)
            }.value
            guard !newIndex.isEmpty else { throw URLError(.cannotParseResponse) }
            index = newIndex
            lastUpdated = Date()
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.lastUpdatedKey)
            statusText = ""
        } catch {
            errorText = "Could not update the card database: \(error.localizedDescription)"
            statusText = ""
        }
        isLoading = false
    }
}
