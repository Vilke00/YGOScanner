import SwiftUI
import SwiftData
import UIKit

struct FolderDetailView: View {
    @Bindable var folder: Folder

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("collectionSort") private var sort: ItemSort = .value
    @AppStorage("collectionAscending") private var ascending = false
    @AppStorage("collectionLayout") private var layout: ItemLayout = .grid

    @State private var searchText = ""
    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var editingItem: CollectionItem?
    @State private var showRename = false
    @State private var newName = ""
    @State private var showDelete = false
    @State private var showMove = false
    @State private var showAddCard = false
    @State private var shareFile: ExportFile?
    @State private var showDisplay = false

    private var visible: [CollectionItem] {
        ItemSorter.sort(ItemSorter.filter(folder.items, text: searchText), by: sort, ascending: ascending,
                        index: db.index, source: priceSource)
    }

    var body: some View {
        let list = visible
        let value = Pricing.value(of: folder.items, index: db.index, source: priceSource)
        ScrollView {
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(pluralize(folder.cardCount, "card")) · \(Money.format(value, priceSource))")
                        .font(.footnote)
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                }
                .padding(.horizontal)
                if folder.items.isEmpty {
                    EmptyStateView(icon: "folder", title: "Empty folder",
                                   message: "Add cards from the scanner (Add to… → this folder), from search, or move cards here from your collection.",
                                   actionTitle: "Add a card", action: { showAddCard = true })
                } else {
                    ItemCollectionGrid(items: list, layout: layout, selecting: selecting, selection: $selection) { item in
                        editingItem = item
                    }
                    .padding(.horizontal, 10)
                }
            }
            .padding(.bottom, 20)
        }
        .background(Theme.background)
        .searchable(text: $searchText, prompt: "Search in \(folder.name)")
        .navigationTitle(folder.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showAddCard = true } label: { Image(systemName: "plus") }
                Menu {
                    Button { selecting.toggle(); selection = [] } label: { Label(selecting ? "Done selecting" : "Select", systemImage: "checklist") }
                    Button { showDisplay = true } label: { Label("Display", systemImage: "slider.horizontal.3") }
                    Button { newName = folder.name; showRename = true } label: { Label("Rename", systemImage: "pencil") }
                    Button { export() } label: { Label("Export (Sorted CSV)", systemImage: "square.and.arrow.up") }
                    Divider()
                    Button(role: .destructive) { showDelete = true } label: { Label("Delete folder", systemImage: "trash") }
                } label: { Image(systemName: "ellipsis.circle") }
                .accessibilityIdentifier("folder.menu")
            }
        }
        .safeAreaInset(edge: .bottom) {
            if selecting {
                HStack(spacing: 18) {
                    Text("\(selection.count) selected").font(.subheadline)
                    Spacer()
                    Button("Move") { showMove = true }.disabled(selection.isEmpty)
                    Button("Delete", role: .destructive) {
                        for item in folder.items where selection.contains(item.uid) { context.delete(item) }
                        try? context.save()
                        selection = []
                        selecting = false
                    }
                    .disabled(selection.isEmpty)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
        }
        .sheet(item: $editingItem) { ItemEditorSheet(item: $0) }
        .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
        .sheet(isPresented: $showDisplay) { DisplayOptionsSheet() }
        .sheet(isPresented: $showAddCard) {
            CardPickerSheet(title: "Add to \(folder.name)") { card in
                AddToCollectionSheet(card: card, presetFolder: folder)
            }
        }
        .sheet(isPresented: $showMove) {
            DestinationPickerSheet(title: "Move \(selection.count) to…") { f, d in
                CollectionActions.move(folder.items.filter { selection.contains($0.uid) }, toFolder: f, toDeck: d)
                try? context.save()
                selection = []
                selecting = false
            }
        }
        .alert("Rename folder", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Save") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { folder.name = n; try? context.save() }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Delete \(folder.name)?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete folder, keep cards in collection") {
                deleteFolder(keepCards: true)
            }
            Button("Delete folder and its cards", role: .destructive) {
                deleteFolder(keepCards: false)
            }
        }
    }

    /// Pops the screen first so nothing renders a deleted model.
    private func deleteFolder(keepCards: Bool) {
        let target = folder
        let ctx = context
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            for item in target.items {
                if keepCards { item.folder = nil } else { ctx.delete(item) }
            }
            ctx.delete(target)
            try? ctx.save()
        }
    }

    private func export() {
        let csv = SortedCSV.export(items: folder.items, decks: [], index: db.index, source: priceSource)
        shareFile = ExportFile.write(csv, name: "\(folder.name).csv")
    }
}

/// Edit one stack: quantity, print (or Any print), condition, edition, language, price paid, location.
struct ItemEditorSheet: View {
    @Bindable var item: CollectionItem

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @State private var showMove = false
    @State private var showSell = false
    @State private var soldOut = false
    @State private var paidText = ""
    @State private var initialPaidText = ""

    private var card: CardInfo? { Pricing.cardFor(item: item, index: db.index) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        CardArt(cardId: item.cardId, kind: .full)
                            .frame(width: 96)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.cardName).font(.headline)
                            Text(item.isAnyPrint ? "Any print" : "\(item.setCode) · \(item.rarity)")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text("Now: " + Money.format(Pricing.price(for: item, index: db.index, source: priceSource), priceSource))
                                .font(.subheadline)
                            Label(item.locationName, systemImage: item.deck != nil ? "rectangle.stack" : "folder")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            NavigationLink(value: CardRoute(cardId: item.cardId)) {
                                Text("Card details").font(.caption.bold())
                            }
                        }
                    }
                }
                Section("Copies") {
                    Stepper("Quantity: \(item.quantity)", value: $item.quantity, in: 1...999)
                        .accessibilityIdentifier("item.quantity")
                }
                if let card {
                    Section("Print") {
                        PrintPicker(card: card, setCode: $item.setCode, rarity: $item.rarity, setName: $item.setName)
                    }
                }
                Section("Details") {
                    Picker("Condition", selection: $item.condition) {
                        ForEach(CardCondition.allCases) { Text($0.label).tag($0.rawValue) }
                        if CardCondition(rawValue: item.condition) == nil { Text(item.condition).tag(item.condition) }
                    }
                    Picker("Edition", selection: $item.printing) {
                        ForEach(Printing.allCases) { Text($0.rawValue).tag($0.rawValue) }
                        if Printing(rawValue: item.printing) == nil { Text(item.printing).tag(item.printing) }
                    }
                    Picker("Language", selection: $item.language) {
                        ForEach(CardLanguage.allCases) { Text("\($0.flag) \($0.label)").tag($0.rawValue) }
                        if CardLanguage(rawValue: item.language) == nil { Text(item.language).tag(item.language) }
                    }
                    HStack {
                        Text("Price paid (each)")
                        Spacer()
                        Text(item.pricePaid == nil ? priceSource.currencySymbol : item.paidSymbol)
                            .foregroundStyle(Theme.secondaryText)
                        TextField("0.00", text: $paidText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            .onChange(of: paidText) { _, v in
                                // Only a real edit counts (not the value filled in when the sheet opens).
                                guard v != initialPaidText else { return }
                                item.pricePaid = Double(v.replacingOccurrences(of: ",", with: "."))
                                // A price typed now is in the currency shown for prices right now.
                                item.paidCurrency = priceSource.currencySymbol
                            }
                    }
                    DatePicker("Date bought", selection: Binding(
                        get: { item.dateBought ?? item.dateAdded },
                        set: { item.dateBought = $0 }), displayedComponents: .date)
                }
                Section {
                    Button { showMove = true } label: { Label("Move to…", systemImage: "folder") }
                        .accessibilityIdentifier("item.move")
                    Button { showSell = true } label: { Label("Sell…", systemImage: "banknote") }
                        .accessibilityIdentifier("item.sell")
                    Button(role: .destructive) { deleteItem() } label: { Label("Delete", systemImage: "trash") }
                        .accessibilityIdentifier("item.delete")
                }
            }
            .navigationTitle("Edit")
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { try? context.save(); dismiss() }
                        .accessibilityIdentifier("item.done")
                }
            }
            .onAppear {
                paidText = item.pricePaid.map { String(format: "%.2f", $0) } ?? ""
                initialPaidText = paidText
            }
            .sheet(isPresented: $showMove) {
                DestinationPickerSheet(title: "Move to…") { folder, deck in
                    CollectionActions.move([item], toFolder: folder, toDeck: deck)
                    try? context.save()
                }
            }
            .sheet(isPresented: $showSell, onDismiss: {
                // Selling every copy removes the stack; close this editor first.
                if soldOut { deleteItem() }
            }) {
                SellSheet(item: item) { quantity, price, buyer, date in
                    let sale = SaleRecord(item: item, quantity: quantity, pricePerCard: price,
                                          currency: priceSource.currencySymbol, buyer: buyer, date: date)
                    context.insert(sale)
                    if quantity >= item.quantity {
                        soldOut = true
                    } else {
                        item.quantity -= quantity
                    }
                    try? context.save()
                }
            }
        }
    }

    /// Pops the sheet first so nothing renders a deleted model.
    private func deleteItem() {
        let target = item
        let ctx = context
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 400_000_000)
            ctx.delete(target)
            try? ctx.save()
        }
    }
}

/// Lists a card's prints with an "Any print" option. Writes set code / rarity / set name.
struct PrintPicker: View {
    let card: CardInfo
    @Binding var setCode: String
    @Binding var rarity: String
    @Binding var setName: String
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                option(selected: setCode.isEmpty, title: "Any print", subtitle: "Print not important",
                       price: Pricing.price(card: card, setCode: "", rarity: "", source: priceSource)) {
                    setCode = ""; rarity = ""; setName = ""
                }
                .accessibilityIdentifier("print.any")
                ForEach(Array(card.prints.enumerated()), id: \.offset) { _, p in
                    option(selected: SetCode.key(setCode) == SetCode.key(p.setCode) && (rarity.isEmpty || rarity == p.rarity),
                           title: p.setCode, subtitle: "\(p.rarity)\n\(p.setName)",
                           price: Pricing.price(card: card, setCode: p.setCode, rarity: p.rarity, source: priceSource)) {
                        setCode = p.setCode; rarity = p.rarity; setName = p.setName
                    }
                    .accessibilityIdentifier("print.\(p.setCode)")
                }
            }
            .padding(.vertical, 4)
        }
    }

    private func option(selected: Bool, title: String, subtitle: String, price: Double?, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.caption.bold())
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                Text(Money.format(price, priceSource)).font(.caption.monospacedDigit())
            }
            .frame(width: 130, height: 96, alignment: .topLeading)
            .padding(10)
            .background(RoundedRectangle(cornerRadius: 12).fill(selected ? Theme.accent.opacity(0.3) : Theme.surfaceHigh))
            .overlay(RoundedRectangle(cornerRadius: 12).stroke(selected ? Theme.accent : Color.clear, lineWidth: 1.5))
        }
        .buttonStyle(.plain)
    }
}

/// Choose where cards go: loose collection, a folder (existing or new) or a deck.
struct DestinationPickerSheet: View {
    let title: String
    let onPick: (Folder?, Deck?) -> Void

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Folder.createdAt) private var folders: [Folder]
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @State private var newFolder = ""

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Button { pick(nil, nil) } label: {
                        Label("Collection (no folder)", systemImage: "tray.full")
                    }
                }
                Section("Folders") {
                    ForEach(folders) { f in
                        Button { pick(f, nil) } label: {
                            HStack {
                                Label(f.name, systemImage: "folder")
                                Spacer()
                                Text("\(f.cardCount)").foregroundStyle(Theme.secondaryText)
                            }
                        }
                    }
                    HStack {
                        TextField("New folder name", text: $newFolder)
                        Button("Create") {
                            let name = newFolder.trimmingCharacters(in: .whitespaces)
                            guard !name.isEmpty else { return }
                            let f = Folder(name: name)
                            context.insert(f)
                            pick(f, nil)
                        }
                        .disabled(newFolder.trimmingCharacters(in: .whitespaces).isEmpty)
                    }
                }
                if !decks.isEmpty {
                    Section {
                        ForEach(decks) { d in
                            Button { pick(nil, d) } label: {
                                Label(d.name, systemImage: "rectangle.stack")
                            }
                        }
                    } header: {
                        Text("Store in deck box")
                    } footer: {
                        Text("Cards stored in a deck still count as owned everywhere.")
                    }
                }
            }
            .foregroundStyle(.white)
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { dismiss() }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }

    private func pick(_ folder: Folder?, _ deck: Deck?) {
        onPick(folder, deck)
        dismiss()
    }
}
