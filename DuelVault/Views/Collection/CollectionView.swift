import SwiftUI
import UIKit
import SwiftData
import UniformTypeIdentifiers

enum CollectionSegment: String, CaseIterable, Identifiable {
    case all = "ALL"
    case folders = "FOLDERS"
    case decks = "DECKS"
    var id: String { rawValue }
}

enum ItemSort: String, CaseIterable, Identifiable {
    case value = "Current value"
    case name = "Name"
    case dateAdded = "Date added"
    case pricePaid = "Price paid"
    case profit = "Profit amount"
    case setNumber = "Set number"
    case quantity = "Quantity"
    var id: String { rawValue }
}

enum ItemLayout: String, CaseIterable, Identifiable {
    case grid = "Grid"
    case list = "List"
    var id: String { rawValue }
}

enum ItemSorter {
    static func sort(_ items: [CollectionItem], by sort: ItemSort, ascending: Bool, index: CardIndex, source: PriceSource) -> [CollectionItem] {
        var priceCache: [UUID: Double] = [:]
        func price(_ i: CollectionItem) -> Double {
            if let p = priceCache[i.uid] { return p }
            let p = Pricing.price(for: i, index: index, source: source) ?? 0
            priceCache[i.uid] = p
            return p
        }
        /// Profit per card; items without a price paid in this currency count as 0.
        func profit(_ i: CollectionItem) -> Double {
            i.paidPrice(in: source).map { price(i) - $0 } ?? 0
        }
        let sorted = items.sorted { a, b in
            switch sort {
            case .value: return price(a) * Double(a.quantity) < price(b) * Double(b.quantity)
            case .name: return a.cardName.localizedCaseInsensitiveCompare(b.cardName) == .orderedAscending
            case .dateAdded: return a.dateAdded < b.dateAdded
            case .pricePaid: return (a.pricePaid ?? 0) < (b.pricePaid ?? 0)
            case .profit: return profit(a) < profit(b)
            case .setNumber: return a.setCode < b.setCode
            case .quantity: return a.quantity < b.quantity
            }
        }
        return ascending ? sorted : sorted.reversed()
    }

    static func filter(_ items: [CollectionItem], text: String) -> [CollectionItem] {
        let q = text.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty else { return items }
        let key = NameKey.make(q)
        return items.filter {
            $0.nameKey.contains(key) || $0.setCode.localizedCaseInsensitiveContains(q) ||
                $0.setName.localizedCaseInsensitiveContains(q) || $0.rarity.localizedCaseInsensitiveContains(q)
        }
    }
}

struct CollectionView: View {
    @Binding var tab: AppTab

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("collectionSort") private var sort: ItemSort = .value
    @AppStorage("collectionAscending") private var ascending = false
    @AppStorage("collectionLayout") private var layout: ItemLayout = .grid
    @AppStorage("hideStored") private var hideStored = false

    @Query private var items: [CollectionItem]
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    @State private var segment: CollectionSegment = .all
    @State private var searchText = ""
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var showDisplay = false
    @State private var showNewFolder = false
    @State private var showNewDeck = false
    @State private var newName = ""
    @State private var showImportSorted = false
    @State private var showDeckImport = false
    @State private var showMove = false
    @State private var showDeleteConfirm = false
    @State private var editingItem: CollectionItem?
    @State private var shareFile: ExportFile?
    @State private var showSales = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 10) {
                header
                searchBar
                content
            }
            .background(Theme.background)
            .toolbar(.hidden, for: .navigationBar)
            .appDestinations()
            .safeAreaInset(edge: .bottom) {
                if selecting { selectionBar }
            }
            .navigationDestination(isPresented: $showSales) { SalesView() }
            .sheet(isPresented: $showDisplay) { DisplayOptionsSheet() }
            .sheet(isPresented: $showImportSorted) { SortedImportView() }
            .sheet(isPresented: $showDeckImport) { DeckImportView() }
            .sheet(item: $editingItem) { item in ItemEditorSheet(item: item) }
            .sheet(item: $shareFile) { file in ActivityView(items: [file.url]) }
            .sheet(isPresented: $showMove) {
                DestinationPickerSheet(title: "Move \(selectedItems.count) to…") { folder, deck in
                    CollectionActions.move(selectedItems, toFolder: folder, toDeck: deck)
                    try? context.save()
                    endSelection()
                }
            }
            .sheet(isPresented: $showNewFolder) {
                NameEditorSheet(title: "New folder", initialName: "", actionTitle: "Create") { n in
                    newName = n
                    createFolder()
                }
            }
            .sheet(isPresented: $showNewDeck) {
                NameEditorSheet(title: "New deck", initialName: "", actionTitle: "Create") { n in
                    newName = n
                    createDeck()
                }
            }
            .confirmationDialog("Delete \(selection.count) stacks?", isPresented: $showDeleteConfirm, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    for item in selectedItems { context.delete(item) }
                    try? context.save()
                    endSelection()
                }
            }
        }
    }

    // MARK: Header

    private var header: some View {
        HStack {
            Button { showDisplay = true } label: {
                Image(systemName: "line.3.horizontal")
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.surface))
            }
            .accessibilityIdentifier("collection.display")
            Spacer()
            PillPicker(options: CollectionSegment.allCases, selection: $segment) { $0.rawValue }
            Spacer()
            Menu {
                Button { selecting = true; segment = .all } label: { Label("Select", systemImage: "checklist") }
                Menu {
                    Button { showImportSorted = true } label: { Label("Import from Sorted (CSV)", systemImage: "s.circle") }
                    Button { showDeckImport = true } label: { Label("Import deck (YDK, list, link)", systemImage: "rectangle.stack.badge.plus") }
                } label: { Label("Import", systemImage: "square.and.arrow.down") }
                Menu {
                    Button { exportSorted() } label: { Label("Sorted (CSV)", systemImage: "s.circle") }
                    Button { copyList() } label: { Label("Copy list to clipboard", systemImage: "doc.on.doc") }
                } label: { Label("Export", systemImage: "square.and.arrow.up") }
                Button { showSales = true } label: { Label("Sales history", systemImage: "banknote") }
                Divider()
                Button { newName = ""; showNewFolder = true } label: { Label("New folder", systemImage: "folder.badge.plus") }
                Button { newName = ""; showNewDeck = true } label: { Label("New deck", systemImage: "rectangle.stack.badge.plus") }
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(Theme.surface))
            }
            .accessibilityIdentifier("collection.menu")
        }
        .foregroundStyle(.white)
        .padding(.horizontal)
        .padding(.top, 6)
    }

    private var searchBar: some View {
        HStack(spacing: 8) {
            HStack {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.secondaryText)
                TextField(segment == .all ? "Search all" : "Search", text: $searchText)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .accessibilityIdentifier("collection.search")
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText)
                    }
                    .accessibilityLabel("Clear text")
                    .accessibilityIdentifier("collection.search.clear")
                }
            }
            .padding(10)
            .background(Capsule().fill(Theme.surface))
            if segment == .all {
                Button { showDisplay = true } label: {
                    Image(systemName: "line.3.horizontal.decrease")
                        .frame(width: 40, height: 40)
                        .background(Circle().fill(Theme.surface))
                }
                .foregroundStyle(.white)
            }
        }
        .padding(.horizontal)
    }

    // MARK: Content

    @ViewBuilder
    private var content: some View {
        switch segment {
        case .all: allItems
        case .folders: folderList
        case .decks: deckList
        }
    }

    private var visibleItems: [CollectionItem] {
        let base = hideStored ? items.filter { $0.folder == nil && $0.deck == nil } : items
        return ItemSorter.sort(ItemSorter.filter(base, text: searchText), by: sort, ascending: ascending,
                               index: db.index, source: priceSource)
    }

    private var selectedItems: [CollectionItem] { items.filter { selection.contains($0.uid) } }

    @ViewBuilder
    private var allItems: some View {
        let list = visibleItems
        if items.isEmpty {
            ScrollView {
                EmptyStateView(icon: "rectangle.portrait.on.rectangle.portrait", title: "No cards yet",
                               message: "Scan cards or import your Sorted collection to see them here.",
                               actionTitle: "Scan cards", action: { tab = .scan })
                Button("Import from Sorted") { showImportSorted = true }
                    .padding(.top, 4)
            }
        } else {
            ScrollView {
                HStack {
                    Text("\(pluralize(list.reduce(0) { $0 + $1.quantity }, "card")) · \(Money.format(Pricing.value(of: list, index: db.index, source: priceSource), priceSource))")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                        .accessibilityIdentifier("collection.summary")
                    Spacer()
                }
                .padding(.horizontal)
                if list.isEmpty {
                    EmptyStateView(icon: "magnifyingglass",
                                   title: searchText.isEmpty ? "Nothing to show" : "No cards match “\(searchText)”",
                                   message: searchText.isEmpty
                                       ? "All cards are in decks or folders. Turn off “Hide items in decks & folders” in Display."
                                       : "Check the spelling, or search by set code (e.g. MP22-EN257).")
                        .padding(.top, 40)
                }
                ItemCollectionGrid(items: list, layout: layout, selecting: selecting, selection: $selection) { item in
                    editingItem = item
                }
                .padding(.horizontal, 10)
                .padding(.bottom, 20)
            }
        }
    }

    private var folderList: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                let filtered = folders.filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
                ForEach(filtered) { folder in
                    NavigationLink(value: folder) {
                        let value = Pricing.value(of: folder.items, index: db.index, source: priceSource)
                        let base = Pricing.profitBase(of: folder.items, index: db.index, source: priceSource)
                        ListCoverCard(title: folder.name, coverCardId: folder.coverCardId, count: folder.cardCount,
                                      valueText: Money.format(value, priceSource),
                                      deltaText: base.map { Money.delta(current: $0.value, paid: $0.paid, priceSource) },
                                      deltaPositive: base.map { $0.value >= $0.paid } ?? true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("folder.\(folder.name)")
                }
                Button { newName = ""; showNewFolder = true } label: {
                    Label("New folder", systemImage: "folder.badge.plus")
                        .frame(maxWidth: .infinity)
                        .padding()
                        .cardSurface()
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("folders.new")
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
    }

    private var deckList: some View {
        let ownership = OwnershipIndex(items: items)
        return ScrollView {
            LazyVStack(spacing: 12) {
                let filtered = decks.filter { searchText.isEmpty || $0.name.localizedCaseInsensitiveContains(searchText) }
                ForEach(filtered) { deck in
                    NavigationLink(value: deck) {
                        let analysis = DeckAnalysis(deck: deck, ownership: ownership)
                        ListCoverCard(title: deck.name, coverCardId: deck.coverCardId, count: deck.cardCount,
                                      valueText: Money.format(Pricing.value(of: deck.storedItems, index: db.index, source: priceSource), priceSource),
                                      completion: (owned: analysis.totalCovered, needed: analysis.totalNeeded),
                                      isDeck: true)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("deck.\(deck.name)")
                }
                HStack(spacing: 12) {
                    Button { newName = ""; showNewDeck = true } label: {
                        Label("New deck", systemImage: "plus")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .cardSurface()
                    }
                    .accessibilityIdentifier("decks.new")
                    Button { showDeckImport = true } label: {
                        Label("Import deck", systemImage: "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                            .padding()
                            .cardSurface()
                    }
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal)
            .padding(.bottom, 20)
        }
    }

    // MARK: Selection

    private var selectionBar: some View {
        HStack(spacing: 14) {
            Button("Done") { endSelection() }
                .font(.subheadline.bold())
            Spacer()
            Text("\(selection.count) selected")
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
            Spacer()
            Button {
                if selection.count == visibleItems.count { selection = [] } else { selection = Set(visibleItems.map { $0.uid }) }
            } label: { Image(systemName: "checklist.checked") }
            Button { showMove = true } label: { Image(systemName: "folder") }
                .disabled(selection.isEmpty)
            Button { showDeleteConfirm = true } label: { Image(systemName: "trash") }
                .disabled(selection.isEmpty)
                .tint(Theme.red)
        }
        .font(.title3)
        .padding(.horizontal, 20)
        .padding(.vertical, 12)
        .background(.ultraThinMaterial)
    }

    private func endSelection() {
        selecting = false
        selection = []
    }

    // MARK: Actions

    private func createFolder() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Folder(name: name))
        try? context.save()
        segment = .folders
    }

    private func createDeck() {
        let name = newName.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty else { return }
        context.insert(Deck(name: name))
        try? context.save()
        segment = .decks
    }

    private func exportSorted() {
        let csv = SortedCSV.export(items: items, decks: decks, index: db.index, source: priceSource)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        shareFile = ExportFile.write(csv, name: "DuelVault-Sorted-\(df.string(from: Date())).csv")
    }

    private func copyList() {
        let grouped = Dictionary(grouping: items, by: { $0.cardName })
        let text = grouped.keys.sorted().map { name in
            "\(grouped[name]!.reduce(0) { $0 + $1.quantity }) \(name)"
        }.joined(separator: "\n")
        UIPasteboard.general.string = text
    }
}

/// Grid / list of collection stacks with optional multi-select.
/// Stacks of the same print (card, set code, rarity, edition, language) shown as one tile, wherever
/// they are kept. Opening a group with several stacks lists them so one can be edited.
struct ItemGroup: Identifiable {
    let id: String
    var items: [CollectionItem]
    var first: CollectionItem { items[0] }
    var quantity: Int { items.reduce(0) { $0 + $1.quantity } }

    static func key(_ item: CollectionItem) -> String {
        [item.nameKey, SetCode.key(item.setCode) ?? item.setCode.uppercased(), item.rarity.lowercased(),
         item.isAnyPrint ? "" : item.printing.lowercased(), item.language.lowercased()].joined(separator: "|")
    }

    /// Keeps the sorted order: a group sits where its first stack was.
    static func make(_ items: [CollectionItem]) -> [ItemGroup] {
        var groups: [ItemGroup] = []
        var index: [String: Int] = [:]
        for item in items {
            let k = key(item)
            if let i = index[k] {
                groups[i].items.append(item)
            } else {
                index[k] = groups.count
                groups.append(ItemGroup(id: k, items: [item]))
            }
        }
        return groups
    }
}

struct ItemCollectionGrid: View {
    let items: [CollectionItem]
    let layout: ItemLayout
    let selecting: Bool
    @Binding var selection: Set<UUID>
    let onTap: (CollectionItem) -> Void

    @Environment(CardDatabase.self) private var db
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("showLocation") private var showLocation = false
    @State private var openGroup: ItemGroup?

    let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let groups = ItemGroup.make(items)
        Group {
            switch layout {
            case .grid:
                LazyVGrid(columns: columns, spacing: 10) {
                    ForEach(groups) { group in
                        Button { tap(group) } label: { gridCell(group) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("item.\(group.first.cardName)")
                    }
                }
            case .list:
                LazyVStack(spacing: 0) {
                    ForEach(groups) { group in
                        Button { tap(group) } label: { listRow(group) }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("item.\(group.first.cardName)")
                        Divider().overlay(Theme.stroke)
                    }
                }
            }
        }
        .sheet(item: $openGroup) { group in
            StackPickerSheet(group: group) { item in
                openGroup = nil
                // Let this sheet close before the editor sheet opens.
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { onTap(item) }
            }
            .presentationDetents([.medium, .large])
        }
    }

    private func priceText(_ item: CollectionItem) -> String {
        Money.format(Pricing.price(for: item, index: db.index, source: priceSource), priceSource)
    }

    private func isSelected(_ group: ItemGroup) -> Bool {
        group.items.allSatisfy { selection.contains($0.uid) }
    }

    private func locations(_ group: ItemGroup) -> String {
        var names: [String] = []
        for item in group.items where !names.contains(item.locationName) { names.append(item.locationName) }
        return names.joined(separator: ", ")
    }

    @ViewBuilder
    private func gridCell(_ group: ItemGroup) -> some View {
        let item = group.first
        VStack(alignment: .leading, spacing: 3) {
            CardTile(cardId: item.cardId, quantity: group.quantity,
                     priceText: priceText(item),
                     anyPrint: item.isAnyPrint,
                     selected: selecting ? isSelected(group) : nil,
                     spec: PrintSpec(item: item))
            if showLocation, group.items.contains(where: { $0.folder != nil || $0.deck != nil }) {
                Label(locations(group), systemImage: group.items.count == 1 && item.deck != nil ? "rectangle.stack" : "folder")
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
        }
    }

    @ViewBuilder
    private func listRow(_ group: ItemGroup) -> some View {
        let item = group.first
        HStack {
            if selecting {
                let on = isSelected(group)
                Image(systemName: on ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(on ? Theme.accent : Theme.secondaryText)
            }
            CardRow(cardId: item.cardId, name: item.cardName,
                    subtitle: subtitle(group), quantity: group.quantity,
                    trailing: priceText(item),
                    spec: PrintSpec(item: item))
        }
        .padding(.vertical, 6)
        .padding(.horizontal, 6)
    }

    private func subtitle(_ group: ItemGroup) -> String {
        let item = group.first
        var parts: [String] = []
        parts.append(item.isAnyPrint ? "Any print" : item.setCode)
        if !item.rarity.isEmpty { parts.append(item.rarity) }
        let conditions = Set(group.items.map(\.condition))
        if conditions.count == 1 { parts.append(CardCondition.short(for: item.condition)) }
        parts.append(CardLanguage.flag(for: item.language))
        if showLocation { parts.append(locations(group)) }
        return parts.joined(separator: " · ")
    }

    private func tap(_ group: ItemGroup) {
        if selecting {
            let uids = group.items.map(\.uid)
            if isSelected(group) { selection.subtract(uids) } else { selection.formUnion(uids) }
        } else if group.items.count == 1 {
            onTap(group.first)
        } else {
            openGroup = group
        }
    }
}

/// The stacks behind one grouped tile: where each is, how many, condition and price paid.
/// Stacks that differ only in where they are kept can be merged when they sit in the same place.
struct StackPickerSheet: View {
    let group: ItemGroup
    let onPick: (CollectionItem) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var context
    @State private var merged = false

    private var mergeable: [[CollectionItem]] {
        Dictionary(grouping: group.items.filter { $0.modelContext != nil }) { item in
            [item.folder?.uid.uuidString ?? "", item.deck?.uid.uuidString ?? "", item.condition,
             item.setCode.uppercased(), item.printing].joined(separator: "|")
        }
        .values.filter { $0.count > 1 }
    }

    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(group.items.filter { $0.modelContext != nil }) { item in
                        Button { onPick(item) } label: {
                            HStack(spacing: 12) {
                                PrintCardArt(cardId: item.cardId, spec: PrintSpec(item: item))
                                    .frame(width: 40)
                                VStack(alignment: .leading, spacing: 3) {
                                    Label(item.locationName, systemImage: item.deck != nil ? "rectangle.stack" : (item.folder != nil ? "folder" : "tray"))
                                        .font(.subheadline.weight(.semibold))
                                    Text(details(item))
                                        .font(.caption)
                                        .foregroundStyle(Theme.secondaryText)
                                }
                                Spacer()
                                Text("×\(item.quantity)")
                                    .font(.headline)
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityIdentifier("stack.\(item.locationName)")
                    }
                } footer: {
                    Text("Same print, kept as separate stacks. Tap one to edit, move or sell it.")
                }
                if !mergeable.isEmpty && !merged {
                    Section {
                        Button {
                            mergeStacks()
                        } label: {
                            Label("Merge stacks in the same place", systemImage: "square.stack.3d.down.right")
                        }
                        .accessibilityIdentifier("stack.merge")
                    } footer: {
                        Text("Stacks in the same folder or deck with the same condition become one; price paid is averaged.")
                    }
                }
            }
            .navigationTitle("\(group.first.cardName) · \(group.quantity)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "checkmark") }
                        .accessibilityIdentifier("stack.done")
                }
            }
        }
    }

    private func details(_ item: CollectionItem) -> String {
        var parts = [CardCondition.short(for: item.condition), item.printing]
        if let paid = item.pricePaid, paid > 0 { parts.append("paid " + String(format: "%.2f", paid) + item.paidSymbol) }
        if let date = item.dateBought { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        return parts.joined(separator: " · ")
    }

    private func mergeStacks() {
        var removed: [CollectionItem] = []
        for stacks in mergeable {
            let keep = stacks[0]
            let rest = Array(stacks.dropFirst())
            let total = stacks.reduce(0) { $0 + $1.quantity }
            let priced = stacks.filter { $0.pricePaid != nil }
            if !priced.isEmpty, Set(priced.map(\.paidSymbol)).count == 1 {
                let count = priced.reduce(0) { $0 + $1.quantity }
                let paidTotal = priced.reduce(0.0) { $0 + ($1.pricePaid ?? 0) * Double($1.quantity) }
                keep.pricePaid = (paidTotal / Double(max(count, 1)) * 100).rounded() / 100
                keep.paidCurrency = priced[0].paidCurrency
            }
            let dates = stacks.compactMap(\.dateBought)
            if let earliest = dates.min() { keep.dateBought = earliest }
            keep.quantity = total
            removed += rest
        }
        merged = true
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            for item in removed { context.delete(item) }
        }
    }
}

struct DisplayOptionsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("collectionSort") private var sort: ItemSort = .value
    @AppStorage("collectionAscending") private var ascending = false
    @AppStorage("collectionLayout") private var layout: ItemLayout = .grid
    @AppStorage("hideStored") private var hideStored = false
    @AppStorage("showLocation") private var showLocation = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Hide items in decks & folders", isOn: $hideStored)
                    Toggle("Show location", isOn: $showLocation)
                } footer: {
                    Text("Hiding shows only loose cards in the ALL view.")
                }
                Section("Sort") {
                    Picker("Order", selection: $ascending) {
                        Text("Ascending").tag(true)
                        Text("Descending").tag(false)
                    }
                    .pickerStyle(.segmented)
                    Picker("Sort by", selection: $sort) {
                        ForEach(ItemSort.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.inline)
                    .labelsHidden()
                }
                Section("Layout") {
                    Picker("Layout", selection: $layout) {
                        ForEach(ItemLayout.allCases) { Text($0.rawValue).tag($0) }
                    }
                    .pickerStyle(.segmented)
                }
            }
            .navigationTitle("Display")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button { dismiss() } label: { Image(systemName: "checkmark") }
                        .accessibilityIdentifier("display.done")
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}
