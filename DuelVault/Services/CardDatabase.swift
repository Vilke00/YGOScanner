import Foundation
import Observation

/// The latest card index for code without a `CardDatabase` at hand (price lookups off the main actor).
enum SharedCardIndex {
    private static let lock = NSLock()
    private static var value: CardIndex = .empty

    static var current: CardIndex {
        lock.lock()
        defer { lock.unlock() }
        return value
    }

    static func set(_ index: CardIndex) {
        lock.lock()
        value = index
        lock.unlock()
    }
}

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

    /// Cardmarket trend prices (see `CardmarketGuide`), refreshed daily while Cardmarket is the price source.
    private(set) var cardmarketLoading = false
    private(set) var cardmarketError: String?
    var cardmarketDate: Date? { index.cardmarket?.createdAt }
    private var cardmarketGuide: CardmarketGuide?
    private static let cardmarketUpdatedKey = "cardmarketUpdatedAt"
    private static let cardmarketProductsKey = "cardmarketProductsAt"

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

    private func publish(_ newIndex: CardIndex) {
        index = newIndex
        SharedCardIndex.set(newIndex)
    }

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
        if !UITestSupport.isActive {
            cardmarketGuide = await Task.detached(priority: .userInitiated) { CardmarketSource.loadSaved() }.value
        }
        if let cached {
            publish(cardmarketGuide.map { CardIndex(copying: cached, cardmarket: $0) } ?? cached)
            statusText = ""
            let stale = (lastUpdated.map { Date().timeIntervalSince($0) > Self.refreshInterval }) ?? true
            if stale { await refresh() }
        } else {
            await refresh()
        }
        await refreshCardmarket()
    }

    /// Downloads Cardmarket's price guide (~18 MB, daily) and product list (~15 MB, weekly) and matches
    /// them to the card database. Only while Cardmarket is the price source, unless `force`.
    func refreshCardmarket(force: Bool = false) async {
        guard !UITestSupport.isActive, !cardmarketLoading, !index.isEmpty else { return }
        let source = PriceSource(rawValue: UserDefaults.standard.string(forKey: PriceSource.storageKey) ?? "") ?? .cardmarket
        guard force || source == .cardmarket else { return }
        let last = UserDefaults.standard.double(forKey: Self.cardmarketUpdatedKey)
        let age = last > 0 ? Date().timeIntervalSince1970 - last : .infinity
        guard force || index.cardmarket == nil || age > 20 * 3600 else { return }
        cardmarketLoading = true
        cardmarketError = nil
        defer { cardmarketLoading = false }
        // Routine updates wait for Wi-Fi unless the prices are getting old.
        let cellularOK = force || index.cardmarket == nil || age > 3 * 86_400
        do {
            let priceData = try await Self.download(CardmarketSource.priceGuideURL, cellularOK: cellularOK)
            let productsAt = UserDefaults.standard.double(forKey: Self.cardmarketProductsKey)
            var productsData: Data?
            if productsAt > 0, Date().timeIntervalSince1970 - productsAt < 7 * 86_400 {
                productsData = try? Data(contentsOf: CardmarketSource.productsCacheURL)
            }
            if productsData == nil {
                let fresh = try await Self.download(CardmarketSource.productsURL, cellularOK: cellularOK)
                try? fresh.write(to: CardmarketSource.productsCacheURL, options: .atomic)
                UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.cardmarketProductsKey)
                productsData = fresh
            }
            guard let productsData else { throw URLError(.cannotParseResponse) }
            let cards = index.cards
            let guide = try await Task.detached(priority: .utility) { () throws -> CardmarketGuide in
                let g = try CardmarketSource.build(productsData: productsData, priceData: priceData, cards: cards)
                CardmarketSource.save(g)
                return g
            }.value
            guard !guide.byCard.isEmpty else { throw URLError(.cannotParseResponse) }
            cardmarketGuide = guide
            publish(CardIndex(copying: index, cardmarket: guide))
            UserDefaults.standard.set(Date().timeIntervalSince1970, forKey: Self.cardmarketUpdatedKey)
        } catch {
            if (error as? URLError)?.networkUnavailableReason != nil {
                return   // will update on Wi-Fi
            }
            cardmarketError = "Could not update Cardmarket prices: \(error.localizedDescription)"
        }
    }

    private static func download(_ url: URL, cellularOK: Bool) async throws -> Data {
        var request = URLRequest(url: url)
        request.allowsExpensiveNetworkAccess = cellularOK
        request.timeoutInterval = 120
        let (data, response) = try await URLSession.shared.data(for: request)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { throw URLError(.badServerResponse) }
        return data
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
            let guide = cardmarketGuide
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
                return CardIndex(cards: cards, sets: sets, cardmarket: guide)
            }.value
            guard !newIndex.isEmpty else { throw URLError(.cannotParseResponse) }
            publish(newIndex)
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
