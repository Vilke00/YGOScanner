import SwiftUI
import SwiftData

private struct SearchKey: Equatable {
    var query: String
    var filter: CardIndex.SearchFilter
    var built: Date
}

struct SearchView: View {
    @Environment(CardDatabase.self) private var db
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query private var items: [CollectionItem]

    @State private var query = ""
    @State private var filter = CardIndex.SearchFilter()
    @State private var results: [CardInfo] = []
    @State private var showFilters = false

    let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    DatabaseStatusBanner()
                    if query.isEmpty && filter.isDefault {
                        EmptyStateView(icon: "magnifyingglass",
                                       title: "Search \(db.index.cards.count.formatted()) cards",
                                       message: "Name, archetype or set code. Use the filter button for type, attribute, race and sets.")
                    } else if results.isEmpty {
                        EmptyStateView(icon: "questionmark.square.dashed", title: "No results", message: "Try a different spelling or fewer filters.")
                    } else {
                        let owned = OwnershipIndex(items: items)
                        HStack {
                            Text("\(results.count)\(results.count >= 300 ? "+" : "") \(results.count == 1 ? "item" : "items")")
                                .font(.footnote)
                                .foregroundStyle(Theme.secondaryText)
                            Spacer()
                        }
                        LazyVGrid(columns: columns, spacing: 10) {
                            ForEach(results) { card in
                                NavigationLink(value: CardRoute(cardId: card.id)) {
                                    VStack(spacing: 3) {
                                        CardTile(cardId: card.id,
                                                 priceText: Money.format(Pricing.price(card: card, setCode: "", rarity: "", source: priceSource), priceSource))
                                        let have = owned.owned(NameKey.make(card.name))
                                        Text(have > 0 ? "Owned \(have)" : " ")
                                            .font(.caption2)
                                            .foregroundStyle(Theme.green)
                                    }
                                }
                                .buttonStyle(.plain)
                                .accessibilityIdentifier("search.\(card.name)")
                            }
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 20)
            }
            .background(Theme.background)
            .navigationTitle("Search")
            .navigationBarTitleDisplayMode(.inline)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search cards…")
            .autocorrectionDisabled()
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showFilters = true } label: {
                        Image(systemName: filter.isDefault ? "line.3.horizontal.decrease.circle" : "line.3.horizontal.decrease.circle.fill")
                    }
                }
            }
            .appDestinations()
            .sheet(isPresented: $showFilters) { SearchFilterSheet(filter: $filter) }
            .task(id: SearchKey(query: query, filter: filter, built: db.index.builtAt)) {
                try? await Task.sleep(nanoseconds: 200_000_000)
                if Task.isCancelled { return }
                if query.isEmpty && filter.isDefault {
                    results = []
                } else {
                    results = db.index.search(query, filter: filter)
                }
            }
        }
    }
}

struct SearchFilterSheet: View {
    @Binding var filter: CardIndex.SearchFilter
    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var showSets = false

    let kinds = ["All", "Monster", "Spell", "Trap", "Extra"]
    let attributes = ["All", "DARK", "LIGHT", "EARTH", "WATER", "FIRE", "WIND", "DIVINE"]

    var body: some View {
        NavigationStack {
            Form {
                Section("Card type") {
                    Picker("Type", selection: $filter.kind) {
                        ForEach(kinds, id: \.self) { Text($0).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
                Section("Monster") {
                    Picker("Attribute", selection: $filter.attribute) {
                        ForEach(attributes, id: \.self) { Text($0.capitalized).tag($0) }
                    }
                    Picker("Type / race", selection: $filter.race) {
                        Text("All").tag("All")
                        ForEach(db.index.allRaces, id: \.self) { Text($0).tag($0) }
                    }
                }
                Section("Set") {
                    Button {
                        showSets = true
                    } label: {
                        HStack {
                            Text("Sets").foregroundStyle(.white)
                            Spacer()
                            Text(filter.setPrefixes.isEmpty ? "Any" : "\(filter.setMode.rawValue): \(filter.setPrefixes.sorted().joined(separator: ", "))")
                                .foregroundStyle(Theme.secondaryText)
                                .lineLimit(1)
                        }
                    }
                }
                Section {
                    Toggle("Also search card text", isOn: $filter.searchText)
                }
            }
            .navigationTitle("Advanced Search")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Clear all") { filter = CardIndex.SearchFilter() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .sheet(isPresented: $showSets) {
                SetPickerSheet(selection: $filter.setPrefixes, mode: $filter.setMode)
            }
        }
    }
}

/// Multi-select list of sets (newest first).
struct SetPickerSheet: View {
    @Binding var selection: Set<String>
    @Binding var mode: CardIndex.SearchFilter.SetMode
    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                Picker("Mode", selection: $mode) {
                    ForEach(CardIndex.SearchFilter.SetMode.allCases, id: \.self) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                ForEach(filteredSets) { set in
                    let prefix = SetCode.prefix(set.code)
                    Button {
                        if selection.contains(prefix) { selection.remove(prefix) } else { selection.insert(prefix) }
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(set.name).foregroundStyle(.white)
                                Text([prefix, set.date].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            if selection.contains(prefix) {
                                Image(systemName: "checkmark").foregroundStyle(Theme.accent)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, prompt: "Search sets")
            .navigationTitle("Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .cancellationAction) { Button("Clear") { selection = [] } }
            }
        }
    }

    private var filteredSets: [CardSetInfo] {
        guard !query.isEmpty else { return db.index.sets }
        return db.index.sets.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.code.localizedCaseInsensitiveContains(query) }
    }
}

/// Pick a card from the whole database, then show `destination` for it (pushed).
struct CardPickerSheet<Destination: View>: View {
    let title: String
    let destination: (CardInfo) -> Destination

    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CardInfo] = []

    init(title: String, @ViewBuilder destination: @escaping (CardInfo) -> Destination) {
        self.title = title
        self.destination = destination
    }

    var body: some View {
        NavigationStack {
            List(results) { card in
                NavigationLink(value: card.id) {
                    CardRow(cardId: card.id, name: card.name, subtitle: card.typeLine)
                }
            }
            .listStyle(.plain)
            .overlay {
                if results.isEmpty {
                    Text(query.isEmpty ? "Type a card name" : "No results")
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Card name")
            .autocorrectionDisabled()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .navigationDestination(for: Int.self) { id in
                if let card = db.index.card(id: id) {
                    destination(card)
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task(id: query) {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
                results = query.isEmpty ? [] : db.index.search(query, limit: 80)
            }
        }
    }
}

/// Pick a card and return it (closes the sheet).
struct CardSearchPicker: View {
    let title: String
    let onPick: (CardInfo) -> Void

    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CardInfo] = []

    var body: some View {
        NavigationStack {
            List(results) { card in
                Button {
                    onPick(card)
                    dismiss()
                } label: {
                    CardRow(cardId: card.id, name: card.name, subtitle: card.typeLine)
                }
                .buttonStyle(.plain)
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Card name")
            .autocorrectionDisabled()
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
            .task(id: query) {
                try? await Task.sleep(nanoseconds: 150_000_000)
                if Task.isCancelled { return }
                results = query.isEmpty ? [] : db.index.search(query, limit: 80)
            }
        }
    }
}
