import SwiftUI
import SwiftData
import UIKit

private enum CardDetailTab: String, CaseIterable, Identifiable {
    case details = "Details"
    case prices = "Prints"
    case collection = "Collection"
    var id: String { rawValue }
}

struct CardDetailView: View {
    let cardId: Int

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query private var items: [CollectionItem]
    @Query private var wishlist: [WishlistItem]
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]

    @State private var tab: CardDetailTab = .details
    @State private var addPrint: AddRequest?
    @State private var showAddToDeck = false
    @State private var editingItem: CollectionItem?
    @State private var toast: String?
    @State private var showWishlistOptions = false
    @State private var editingWish: WishlistItem?

    struct AddRequest: Identifiable {
        let id = UUID()
        let setCode: String
    }

    struct DeckUse: Identifiable {
        let deck: Deck
        let count: Int
        var id: UUID { deck.uid }
    }

    var body: some View {
        Group {
            if let card = db.index.card(id: cardId) {
                content(card)
            } else {
                EmptyStateView(icon: "hourglass", title: "Card not available",
                               message: db.isLoading ? "The card database is loading…" : "This card isn't in the database.")
            }
        }
        .background(Theme.background)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func content(_ card: CardInfo) -> some View {
        let owned = items.filter { $0.nameKey == NameKey.make(card.name) }
        return ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header(card)
                PillPicker(options: CardDetailTab.allCases, selection: $tab) { $0.rawValue }
                    .frame(maxWidth: .infinity)
                switch tab {
                case .details: details(card)
                case .prices: prints(card)
                case .collection: collection(card, owned: owned)
                }
            }
            .padding(.bottom, 30)
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.surfaceHigh))
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { addPrint = AddRequest(setCode: "") } label: { Image(systemName: "plus") }
                    .accessibilityIdentifier("card.add")
                Button {
                    if wishEntries(card).isEmpty {
                        CollectionActions.addToWishlist(cardId: card.id, name: card.name, quantity: 1, mode: .increment,
                                                        existing: wishlist, context: context)
                        try? context.save()
                        show("Added to wishlist")
                    } else {
                        showWishlistOptions = true
                    }
                } label: {
                    Image(systemName: wishEntries(card).isEmpty ? "heart" : "heart.fill")
                        .foregroundStyle(wishEntries(card).isEmpty ? Color.white : Theme.red)
                }
                .accessibilityIdentifier("card.wishlist")
                Menu {
                    Button { showAddToDeck = true } label: { Label("Add to deck…", systemImage: "rectangle.stack.badge.plus") }
                    Button { UIPasteboard.general.string = card.name; show("Name copied") } label: { Label("Copy name", systemImage: "doc.on.doc") }
                } label: { Image(systemName: "ellipsis") }
            }
        }
        .sheet(item: $addPrint) { req in
            NavigationStack { AddToCollectionSheet(card: card, initialSetCode: req.setCode) }
        }
        .sheet(isPresented: $showAddToDeck) { AddToDeckSheet(card: card) }
        .sheet(item: $editingItem) { ItemEditorSheet(item: $0) }
        .sheet(item: $editingWish) { WishlistItemSheet(item: $0) }
        .confirmationDialog(wishlistTitle(card), isPresented: $showWishlistOptions, titleVisibility: .visible) {
            let entries = wishEntries(card)
            let total = entries.reduce(0) { $0 + $1.quantity }
            Button("Add 1 more") {
                CollectionActions.addToWishlist(cardId: card.id, name: card.name, quantity: 1, mode: .increment,
                                                existing: wishlist, context: context)
                try? context.save()
                show("\(total + 1) on your wishlist")
            }
            if total > 1, let last = entries.last {
                Button("Remove 1 copy (\(total - 1) left)") {
                    if last.quantity > 1 { last.quantity -= 1 } else { context.delete(last) }
                    try? context.save()
                    show("\(total - 1) left on your wishlist")
                }
            }
            if let first = entries.first {
                Button("Choose set / edit…") { editingWish = first }
            }
            Button(total > 1 ? "Remove all \(total) from wishlist" : "Remove from wishlist", role: .destructive) {
                for w in entries { context.delete(w) }
                try? context.save()
                show("Removed from wishlist")
            }
        }
    }

    private func wishEntries(_ card: CardInfo) -> [WishlistItem] {
        let key = NameKey.make(card.name)
        return wishlist.filter { $0.nameKey == key }
    }

    private func wishlistTitle(_ card: CardInfo) -> String {
        let total = wishEntries(card).reduce(0) { $0 + $1.quantity }
        return "\(card.name): \(total) on your wishlist"
    }

    private func header(_ card: CardInfo) -> some View {
        ZStack(alignment: .bottomLeading) {
            CardImage(cardId: card.id, kind: .cropped, contentMode: .fill)
                .frame(height: 240)
                .frame(maxWidth: .infinity)
                .clipped()
                .allowsHitTesting(false)
                .blur(radius: 1.5)
                // Dark enough that the white name stays readable on light artwork.
                .overlay(LinearGradient(colors: [.black.opacity(0.25), .black.opacity(0.65), Theme.background],
                                        startPoint: .top, endPoint: .bottom))
            HStack(alignment: .bottom, spacing: 14) {
                CardArt(cardId: card.id, kind: .full)
                    .frame(width: 110)
                    .shadow(radius: 10)
                VStack(alignment: .leading, spacing: 4) {
                    Text(card.name)
                        .font(.title3.bold())
                        .fixedSize(horizontal: false, vertical: true)
                        .shadow(color: .black.opacity(0.8), radius: 3)
                    Text("[\(card.typeLine)]")
                        .font(.subheadline)
                        .foregroundStyle(.white.opacity(0.8))
                    if let stats = card.statsLine {
                        Text(stats).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                    HStack(spacing: 10) {
                        priceChip(db.index.cardmarket == nil ? "Cardmarket" : "Cardmarket from",
                                  Money.format(Pricing.price(card: card, setCode: "", rarity: "", source: .cardmarket, index: db.index), .cardmarket))
                        priceChip("TCGplayer", Money.format(card.tcgplayerPrice, .tcgplayer))
                    }
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal)
        }
        .padding(.bottom, 8)
    }

    private func priceChip(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption2).foregroundStyle(Theme.secondaryText)
            Text(value).font(.caption.weight(.semibold).monospacedDigit())
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 8).fill(Theme.surface))
    }

    private func details(_ card: CardInfo) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(card.desc)
                .font(.body)
                .textSelection(.enabled)
            VStack(alignment: .leading, spacing: 8) {
                if let a = card.attribute { infoRow("Attribute", a) }
                if let arch = card.archetype { infoRow("Archetype", arch) }
                infoRow("Passcode", String(format: "%08ld", card.id))
                infoRow("TCG status", card.banTCG ?? "Unlimited")
                infoRow("Prints", "\(card.prints.count)")
            }
            .padding()
            .cardSurface()
        }
        .padding(.horizontal)
    }

    private func infoRow(_ title: String, _ value: String) -> some View {
        HStack {
            Text(title).foregroundStyle(Theme.secondaryText)
            Spacer()
            Text(value).fontWeight(.medium)
        }
        .font(.subheadline)
    }

    private func prints(_ card: CardInfo) -> some View {
        VStack(spacing: 10) {
            Text(db.index.cardmarket == nil
                 ? "Cardmarket prices are still loading; until then CM shows the card's lowest price."
                 : "CM = Cardmarket Price Trend of that print. TCG = TCGplayer market price.")
                .font(.caption)
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal)
            ForEach(Array(card.prints.enumerated()), id: \.offset) { _, p in
                HStack(spacing: 12) {
                    CardArt(cardId: card.id).frame(width: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(p.setName).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("\(p.setCode) · \(p.rarity)").font(.caption).foregroundStyle(Theme.secondaryText)
                        HStack(spacing: 12) {
                            Text("CM " + Money.format(Pricing.price(card: card, setCode: p.setCode, rarity: p.rarity, source: .cardmarket, index: db.index), .cardmarket))
                            Text("TCG " + Money.format(p.price, .tcgplayer))
                        }
                        .font(.caption.monospacedDigit())
                    }
                    Spacer()
                    Button { addPrint = AddRequest(setCode: p.setCode + "|" + p.rarity) } label: {
                        Image(systemName: "plus.circle.fill").font(.title2)
                    }
                    .buttonStyle(.plain)
                }
                .padding(10)
                .cardSurface(cornerRadius: 12)
            }
        }
        .padding(.horizontal)
    }

    private func collection(_ card: CardInfo, owned: [CollectionItem]) -> some View {
        let total = owned.reduce(0) { $0 + $1.quantity }
        let key = NameKey.make(card.name)
        let usedIn: [DeckUse] = decks.compactMap { d in
            let n = d.entries.filter { $0.nameKey == key }.reduce(0) { $0 + $1.quantity }
            return n > 0 ? DeckUse(deck: d, count: n) : nil
        }
        return VStack(alignment: .leading, spacing: 12) {
            if owned.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "rectangle.portrait.slash").font(.largeTitle).foregroundStyle(Theme.secondaryText)
                    Text("Not in your collection")
                    Button { addPrint = AddRequest(setCode: "") } label: { Label("Add", systemImage: "plus") }
                        .buttonStyle(.borderedProminent)
                        .tint(.white)
                        .foregroundStyle(.black)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 30)
            } else {
                Text("You own \(total)")
                    .font(.headline)
                ForEach(owned) { item in
                    Button { editingItem = item } label: {
                        CardRow(cardId: item.cardId, name: item.isAnyPrint ? "Any print" : "\(item.setCode) · \(item.rarity)",
                                subtitle: "\(item.locationName) · \(CardCondition.short(for: item.condition)) · \(Printing.short(for: item.printing)) · \(CardLanguage.flag(for: item.language))",
                                quantity: item.quantity,
                                trailing: Money.format(Pricing.price(for: item, index: db.index, source: priceSource), priceSource),
                                spec: PrintSpec(item: item))
                    }
                    .buttonStyle(.plain)
                    .padding(10)
                    .cardSurface(cornerRadius: 12)
                }
            }
            if !usedIn.isEmpty {
                Text("Used in decks").font(.headline).padding(.top, 6)
                ForEach(usedIn) { use in
                    NavigationLink(value: use.deck) {
                        HStack {
                            Label(use.deck.name, systemImage: "rectangle.stack")
                            Spacer()
                            Text("needs \(use.count)").foregroundStyle(total >= use.count ? Theme.green : Theme.orange)
                        }
                        .padding(12)
                        .cardSurface(cornerRadius: 12)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal)
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { toast = nil }
        }
    }
}

/// Add a card to the collection. Push inside a NavigationStack.
/// `initialSetCode` may be "CODE|Rarity" to preselect an exact print.
struct AddToCollectionSheet: View {
    let card: CardInfo
    var presetFolder: Folder? = nil
    var presetDeck: Deck? = nil
    var initialSetCode: String = ""
    var initialQuantity: Int = 1
    var onAdded: ((Int) -> Void)? = nil

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("scanCondition") private var defaultCondition = CardCondition.nearMint.rawValue
    @AppStorage("scanPrinting") private var defaultPrinting = Printing.firstEdition.rawValue
    @AppStorage("scanLanguage") private var defaultLanguage = "en"
    @Query private var items: [CollectionItem]

    @State private var setCode = ""
    @State private var rarity = ""
    @State private var setName = ""
    @State private var condition = CardCondition.nearMint.rawValue
    @State private var printing = Printing.firstEdition.rawValue
    @State private var language = "en"
    @State private var quantity = 1
    @State private var priceText = ""
    @State private var date = Date()
    @State private var folder: Folder?
    @State private var deck: Deck?
    @State private var showDestination = false
    @State private var didSetup = false

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    CardArt(cardId: card.id).frame(width: 60)
                    VStack(alignment: .leading) {
                        Text(card.name).font(.headline)
                        Text(card.typeLine).font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
            Section("Printing") {
                PrintPicker(card: card, setCode: $setCode, rarity: $rarity, setName: $setName)
            }
            Section {
                Picker("Condition", selection: $condition) {
                    ForEach(CardCondition.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Edition", selection: $printing) {
                    ForEach(Printing.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Language", selection: $language) {
                    ForEach(CardLanguage.allCases) { Text("\($0.flag) \($0.label)").tag($0.rawValue) }
                }
            }
            Section {
                Stepper("Quantity: \(quantity)", value: $quantity, in: 1...99)
                HStack {
                    Text("Price per card")
                    Spacer()
                    Text(priceSource.currencySymbol).foregroundStyle(Theme.secondaryText)
                    TextField("0.00", text: $priceText)
                        .keyboardType(.decimalPad)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 90)
                }
                DatePicker("Date bought", selection: $date, displayedComponents: .date)
            }
            Section {
                Button { showDestination = true } label: {
                    HStack {
                        Text("Add to").foregroundStyle(.white)
                        Spacer()
                        Text(deck?.name ?? folder?.name ?? "Collection").foregroundStyle(Theme.secondaryText)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(Theme.secondaryText)
                    }
                }
            }
        }
        .navigationTitle("Add to collection")
        .navigationBarTitleDisplayMode(.inline)
        .safeAreaInset(edge: .bottom) {
            Button(action: save) {
                Text("Add to Collection")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Capsule().fill(.white))
                    .foregroundStyle(.black)
            }
            .padding()
            .accessibilityIdentifier("addsheet.save")
        }
        .sheet(isPresented: $showDestination) {
            DestinationPickerSheet(title: "Add to…") { f, d in
                folder = f
                deck = d
            }
        }
        .onAppear(perform: setup)
        .onChange(of: setCode) { _, _ in updatePrice() }
        .onChange(of: rarity) { _, _ in updatePrice() }
    }

    private func setup() {
        guard !didSetup else { return }
        didSetup = true
        condition = defaultCondition
        printing = defaultPrinting
        language = defaultLanguage
        folder = presetFolder
        deck = presetDeck
        quantity = max(1, initialQuantity)
        if !initialSetCode.isEmpty {
            let parts = initialSetCode.split(separator: "|", maxSplits: 1).map(String.init)
            let code = parts.first ?? ""
            let r = parts.count > 1 ? parts[1] : ""
            if let p = card.prints.first(where: { $0.setCode == code && (r.isEmpty || $0.rarity == r) }) {
                setCode = p.setCode
                rarity = p.rarity
                setName = p.setName
            }
        }
        updatePrice()
    }

    private func updatePrice() {
        let p = Pricing.price(card: card, setCode: setCode, rarity: rarity, source: priceSource)
        priceText = p.map { String(format: "%.2f", $0) } ?? ""
    }

    private func save() {
        let draft = ItemDraft(
            cardId: card.id, cardName: card.name, setCode: setCode, setName: setName, rarity: rarity,
            condition: condition, printing: printing, language: language, quantity: quantity,
            pricePaid: Double(priceText.replacingOccurrences(of: ",", with: ".")), dateBought: date,
            paidCurrency: priceSource.currencySymbol
        )
        CollectionActions.add(draft, folder: folder, deck: deck, existing: items, context: context)
        if let folder, folder.coverCardId == 0 { folder.coverCardId = card.id }
        try? context.save()
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        onAdded?(quantity)
        dismiss()
    }
}

/// Adds a card to a deck list (not the physical cards).
struct AddToDeckSheet: View {
    let card: CardInfo

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query(sort: \Deck.updatedAt, order: .reverse) private var decks: [Deck]
    @State private var selectedDeck: Deck?
    @State private var board: DeckBoard = .main
    @State private var quantity = 1
    @State private var newDeckName = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Deck") {
                    ForEach(decks) { d in
                        Button { selectedDeck = d } label: {
                            HStack {
                                Text(d.name).foregroundStyle(.white)
                                Spacer()
                                if selectedDeck?.uid == d.uid { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                            }
                        }
                    }
                    HStack {
                        TextField("New deck", text: $newDeckName)
                        Button("Create") {
                            let n = newDeckName.trimmingCharacters(in: .whitespaces)
                            guard !n.isEmpty else { return }
                            let d = Deck(name: n)
                            context.insert(d)
                            selectedDeck = d
                            newDeckName = ""
                        }
                    }
                }
                Section {
                    Picker("Board", selection: $board) {
                        ForEach(DeckBoard.allCases) { Text($0.rawValue).tag($0) }
                    }
                    Stepper("Copies: \(quantity)", value: $quantity, in: 1...3)
                }
            }
            .navigationTitle("Add \(card.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") { add() }.disabled(selectedDeck == nil)
                }
            }
            .onAppear { board = card.isExtraDeck ? .extra : .main }
        }
        .presentationDetents([.medium, .large])
    }

    private func add() {
        guard let deck = selectedDeck else { return }
        DeckEditing.add(card: card, to: deck, board: board, quantity: quantity, context: context)
        try? context.save()
        dismiss()
    }
}

enum DeckEditing {
    static func add(card: CardInfo, to deck: Deck, board: DeckBoard, quantity: Int, context: ModelContext) {
        let key = NameKey.make(card.name)
        if let e = deck.entries.first(where: { $0.nameKey == key && $0.board == board.rawValue }) {
            e.quantity += quantity
        } else {
            let e = DeckEntry(cardId: card.id, cardName: card.name, board: board, quantity: quantity,
                              sortIndex: (deck.entries.map { $0.sortIndex }.max() ?? 0) + 1)
            context.insert(e)
            e.deck = deck
        }
        if deck.coverCardId == 0 { deck.coverCardId = card.id }
        deck.updatedAt = Date()
    }
}
