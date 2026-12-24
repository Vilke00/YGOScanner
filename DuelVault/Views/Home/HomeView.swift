import SwiftUI
import SwiftData

struct HomeView: View {
    @Binding var tab: AppTab

    @Environment(CardDatabase.self) private var db
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("hideValue") private var hideValue = false
    @Query private var items: [CollectionItem]
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query private var wishlist: [WishlistItem]

    @State private var showSettings = false
    @State private var showDeckImport = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 22) {
                    valueHeader
                    quickActions
                    DatabaseStatusBanner()
                    if StoreHealth.openError != nil {
                        Label("Your saved collection couldn't be opened. Settings → Find lost collection.",
                              systemImage: "exclamationmark.triangle.fill")
                            .font(.footnote)
                            .foregroundStyle(Theme.red)
                            .padding(.horizontal)
                    }
                    jumpBackIn
                }
                .padding(.bottom, 30)
            }
            .background(Theme.background)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button { showSettings = true } label: {
                        Image(systemName: "gearshape.fill")
                    }
                    .accessibilityIdentifier("home.settings")
                }
                ToolbarItem(placement: .principal) {
                    Text("DuelVault").font(.headline)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
            .sheet(isPresented: $showSettings) { SettingsView() }
            .sheet(isPresented: $showDeckImport) { DeckImportView() }
        }
    }

    private var totalCards: Int { items.reduce(0) { $0 + $1.quantity } }

    private var valueHeader: some View {
        let value = Pricing.value(of: items, index: db.index, source: priceSource)
        let base = Pricing.profitBase(of: items, index: db.index, source: priceSource)
        return VStack(spacing: 8) {
            HStack(spacing: 6) {
                Image(systemName: "circle.hexagongrid.fill").foregroundStyle(Theme.gold)
                Text("Yu-Gi-Oh! · \(pluralize(totalCards, "card"))")
                    .accessibilityIdentifier("home.count")
            }
            .font(.footnote.weight(.medium))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Capsule().fill(Theme.surface))

            HStack(spacing: 6) {
                Text("Current Value · \(priceSource.label)")
                Button { hideValue.toggle() } label: {
                    Image(systemName: hideValue ? "eye.slash.fill" : "eye.fill")
                }
            }
            .font(.footnote)
            .foregroundStyle(Theme.secondaryText)

            Text(hideValue ? "•••••" : Money.format(value, priceSource))
                .font(.system(size: 44, weight: .bold, design: .rounded))
                .accessibilityIdentifier("home.value")
            if let base, !hideValue {
                Text(Money.delta(current: base.value, paid: base.paid, priceSource) + " vs. paid")
                    .font(.footnote)
                    .foregroundStyle(base.value >= base.paid ? Theme.green : Theme.red)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 20)
        .padding(.bottom, 8)
        .background(
            LinearGradient(colors: [Theme.gold.opacity(0.18), .clear], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
        )
    }

    private var quickActions: some View {
        HStack {
            quickButton("Scanner", icon: "eye") { tab = .scan }
            quickButton("Search", icon: "magnifyingglass") { tab = .search }
            quickButton("Wishlist", icon: "heart", badge: wishlist.isEmpty ? nil : "\(wishlist.reduce(0) { $0 + $1.quantity })") { tab = .wishlist }
            quickButton("Import deck", icon: "square.and.arrow.down") { showDeckImport = true }
        }
        .padding(.horizontal)
    }

    private func quickButton(_ title: String, icon: String, badge: String? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: icon)
                    .font(.title3)
                    .frame(width: 54, height: 54)
                    .background(Circle().fill(Theme.surface))
                    .overlay(alignment: .topTrailing) {
                        if let badge {
                            Text(badge)
                                .font(.caption2.bold())
                                .padding(.horizontal, 5)
                                .padding(.vertical, 1)
                                .background(Capsule().fill(Theme.red))
                                .offset(x: 4, y: -2)
                        }
                    }
                Text(title)
                    .font(.caption)
                    .foregroundStyle(.white.opacity(0.85))
            }
            .frame(maxWidth: .infinity)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var jumpBackIn: some View {
        let ownership = OwnershipIndex(items: items)
        VStack(alignment: .leading, spacing: 12) {
            if !decks.isEmpty {
                Text("Jump back in")
                    .font(.title3.bold())
                    .padding(.horizontal)
                ForEach(decks.prefix(4)) { deck in
                    let analysis = DeckAnalysis(deck: deck, ownership: ownership)
                    NavigationLink(value: deck) {
                        ListCoverCard(
                            title: deck.name,
                            coverCardId: deck.coverCardId,
                            count: deck.cardCount,
                            valueText: Money.format(Pricing.value(of: deck.storedItems, index: db.index, source: priceSource), priceSource),
                            completion: (owned: analysis.totalCovered, needed: analysis.totalNeeded),
                            isDeck: true
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }
            }
            if !folders.isEmpty {
                Text("Folders")
                    .font(.title3.bold())
                    .padding(.horizontal)
                    .padding(.top, 6)
                ForEach(folders.prefix(4)) { folder in
                    NavigationLink(value: folder) {
                        let value = Pricing.value(of: folder.items, index: db.index, source: priceSource)
                        let base = Pricing.profitBase(of: folder.items, index: db.index, source: priceSource)
                        ListCoverCard(
                            title: folder.name,
                            coverCardId: folder.coverCardId,
                            count: folder.cardCount,
                            valueText: Money.format(value, priceSource),
                            deltaText: base.map { Money.delta(current: $0.value, paid: $0.paid, priceSource) },
                            deltaPositive: base.map { $0.value >= $0.paid } ?? true
                        )
                    }
                    .buttonStyle(.plain)
                    .padding(.horizontal)
                }
            }
            if decks.isEmpty && folders.isEmpty && items.isEmpty {
                EmptyStateView(
                    icon: "rectangle.portrait.on.rectangle.portrait.angled",
                    title: "Start your collection",
                    message: "Scan your cards, import your Sorted export from Settings, or import a deck list to see what you're missing.",
                    actionTitle: "Scan cards",
                    action: { tab = .scan }
                )
            }
        }
    }
}
