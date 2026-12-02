import SwiftUI
import SwiftData
import UIKit

struct DeckDetailView: View {
    @Bindable var deck: Deck

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query private var items: [CollectionItem]
    @Query private var wishlist: [WishlistItem]

    @State private var editingEntry: DeckEntry?
    @State private var showAddCard = false
    @State private var showImport = false
    @State private var showPull = false
    @State private var showRelease = false
    @State private var showRename = false
    @State private var showDelete = false
    @State private var newName = ""
    @State private var shareFile: ExportFile?
    @State private var toast: String?
    @State private var showMissing = false
    @State private var collapsedBoards: Set<String> = []

    let columns = [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)]

    var body: some View {
        let ownership = OwnershipIndex(items: items)
        let analysis = DeckAnalysis(deck: deck, ownership: ownership)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                summary(analysis)
                if deck.entries.isEmpty {
                    EmptyStateView(icon: "rectangle.stack.badge.plus", title: "Empty deck",
                                   message: "Import a deck list from the internet (YDK, ydke://, text list or link) or add cards one by one.",
                                   actionTitle: "Import deck list", action: { showImport = true })
                }
                ForEach(DeckBoard.allCases) { board in
                    let entries = deck.sortedEntries.filter { $0.boardValue == board }
                    if !entries.isEmpty {
                        boardSection(board, entries: entries, analysis: analysis)
                    }
                }
            }
            .padding(.bottom, 30)
        }
        .background(Theme.background)
        .navigationTitle(deck.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button { showAddCard = true } label: { Image(systemName: "plus") }
                menu(analysis)
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                Text(toast)
                    .font(.subheadline.weight(.semibold))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Capsule().fill(Theme.surfaceHigh))
                    .padding(.bottom, 20)
                    .transition(.opacity)
            }
        }
        .sheet(item: $editingEntry) { entry in
            DeckEntrySheet(entry: entry, deck: deck, holdings: ownership.holdings(entry.nameKey))
        }
        .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
        .sheet(isPresented: $showImport) { DeckImportView(targetDeck: deck) }
        .sheet(isPresented: $showMissing) { MissingCardsSheet(deck: deck, analysis: analysis) }
        .sheet(isPresented: $showAddCard) {
            CardPickerSheet(title: "Add to \(deck.name)") { card in
                AddCardToThisDeck(card: card, deck: deck)
            }
        }
        .confirmationDialog("Pull cards into \(deck.name)", isPresented: $showPull, titleVisibility: .visible) {
            Button("From collection & folders") { pull(includeOtherDecks: false) }
            Button("Also take from other decks") { pull(includeOtherDecks: true) }
        } message: {
            Text("Moves the copies this deck needs (any print) into the deck box. Your collection still counts them as owned.")
        }
        .confirmationDialog("Put all cards from \(deck.name) back into the collection?", isPresented: $showRelease, titleVisibility: .visible) {
            Button("Move back to collection") {
                CollectionActions.release(deck)
                try? context.save()
                show("Cards moved back to your collection")
            }
        }
        .confirmationDialog("Delete \(deck.name)?", isPresented: $showDelete, titleVisibility: .visible) {
            Button("Delete deck (cards go back to collection)", role: .destructive) { deleteDeck() }
        }
        .alert("Rename deck", isPresented: $showRename) {
            TextField("Name", text: $newName)
            Button("Save") {
                let n = newName.trimmingCharacters(in: .whitespaces)
                if !n.isEmpty { deck.name = n; try? context.save() }
            }
            Button("Cancel", role: .cancel) {}
        }
    }

    // MARK: Summary

    private func summary(_ a: DeckAnalysis) -> some View {
        let missingCost = a.missing.reduce(0.0) { sum, m in
            let card = db.index.card(id: m.cardId) ?? db.index.card(named: m.name)
            return sum + (Pricing.price(card: card, setCode: "", rarity: "", source: priceSource) ?? 0) * Double(m.missing)
        }
        let pct = Int((a.completion * 100).rounded())
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(a.totalCovered)/\(a.totalNeeded) owned")
                        .font(.title2.bold())
                        .accessibilityIdentifier("deck.owned")
                    Text("Main \(deck.count(in: .main)) · Extra \(deck.count(in: .extra)) · Side \(deck.count(in: .side))")
                        .font(.caption)
                        .foregroundStyle(Theme.secondaryText)
                }
                Spacer()
                Text("\(pct)%")
                    .font(.title2.bold())
                    .foregroundStyle(pct >= 100 ? Theme.green : Theme.gold)
            }
            ProgressView(value: a.completion)
                .tint(pct >= 100 ? Theme.green : Theme.gold)
            HStack(spacing: 14) {
                stat("In deck box", "\(a.coveredFromDeck)", Theme.green)
                stat("In collection", "\(a.totalCovered - a.coveredFromDeck - a.usesOtherDecks)", Theme.accent)
                stat("Other decks", "\(a.usesOtherDecks)", Theme.orange)
                stat("Missing", "\(a.missingCount)", Theme.red)
            }
            if a.missingCount > 0 {
                Text("Missing cards cost about \(Money.format(missingCost, priceSource))")
                    .font(.footnote)
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 10) {
                if a.totalCovered - a.coveredFromDeck > 0 {
                    actionButton("Pull from collection", icon: "arrow.down.to.line") { showPull = true }
                        .accessibilityIdentifier("deck.pull")
                }
                if a.missingCount > 0 {
                    actionButton("Missing → Wishlist", icon: "heart") {
                        let n = CollectionActions.addMissingToWishlist(a, deckName: deck.name, existing: wishlist, context: context)
                        try? context.save()
                        show("\(pluralize(n, "card")) on your wishlist")
                    }
                    actionButton("Missing list", icon: "list.bullet") { showMissing = true }
                        .accessibilityIdentifier("deck.missingList")
                }
            }
            .fixedSize(horizontal: false, vertical: true)
        }
        .padding()
        .cardSurface()
        .padding(.horizontal)
        .padding(.top, 8)
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(value).font(.headline.monospacedDigit()).foregroundStyle(color)
            Text(title).font(.caption2).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionButton(_ title: String, icon: String, action: @escaping () -> Void) -> some View {
        // Icon above a two-line title, so the full text fits even on small phones.
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.subheadline)
                Text(title)
                    .font(.caption.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.85)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 6)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Theme.surfaceHigh))
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    // MARK: Boards

    private func boardSection(_ board: DeckBoard, entries: [DeckEntry], analysis: DeckAnalysis) -> some View {
        let isCollapsed = collapsedBoards.contains(board.rawValue)
        let total = entries.reduce(0) { $0 + $1.quantity }
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isCollapsed {
                        collapsedBoards.remove(board.rawValue)
                    } else {
                        collapsedBoards.insert(board.rawValue)
                    }
                }
            } label: {
                HStack {
                    Image(systemName: "chevron.right")
                        .font(.subheadline.weight(.bold))
                        .rotationEffect(.degrees(isCollapsed ? 0 : 90))
                        .foregroundStyle(Theme.secondaryText)
                    Text(board.rawValue).font(.title3.bold())
                    Spacer()
                    Text("\(total)")
                        .font(.subheadline.monospacedDigit())
                        .padding(.horizontal, 10)
                        .padding(.vertical, 4)
                        .background(Capsule().stroke(Theme.stroke))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("board.\(board.rawValue)")
            .padding(.horizontal)
            if !isCollapsed {
                boardGrid(entries, analysis: analysis)
            }
        }
    }

    private func boardGrid(_ entries: [DeckEntry], analysis: DeckAnalysis) -> some View {
        LazyVGrid(columns: columns, spacing: 12) {
            ForEach(entries) { entry in
                Button { editingEntry = entry } label: {
                    DeckEntryTile(entry: entry, status: analysis.statuses[entry.uid] ?? EntryStatus())
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("entry.\(entry.cardName)")
            }
        }
        .padding(.horizontal, 10)
    }

    // MARK: Menu

    private func menu(_ analysis: DeckAnalysis) -> some View {
        Menu {
            Button { showImport = true } label: { Label("Import list into deck", systemImage: "square.and.arrow.down") }
            Button { showPull = true } label: { Label("Pull cards from collection", systemImage: "arrow.down.to.line") }
            Button {
                let n = CollectionActions.addMissingToWishlist(analysis, deckName: deck.name, existing: wishlist, context: context)
                try? context.save()
                show(n == 0 ? "Nothing missing" : "\(pluralize(n, "card")) on your wishlist")
            } label: { Label("Add missing to wishlist", systemImage: "heart") }
            Button { showMissing = true } label: { Label("Missing cards", systemImage: "list.bullet") }
            Button {
                withAnimation {
                    if collapsedBoards.isEmpty {
                        collapsedBoards = Set(DeckBoard.allCases.map(\.rawValue))
                    } else {
                        collapsedBoards.removeAll()
                    }
                }
            } label: {
                Label(collapsedBoards.isEmpty ? "Collapse all sections" : "Expand all sections",
                      systemImage: collapsedBoards.isEmpty ? "rectangle.compress.vertical" : "rectangle.expand.vertical")
            }
            Menu {
                Button { shareFile = ExportFile.write(DeckExporter.ydk(deck), name: "\(safeName).ydk") } label: { Label("YDK file", systemImage: "doc") }
                Button { UIPasteboard.general.string = DeckExporter.ydke(deck); show("ydke:// link copied") } label: { Label("Copy ydke:// link", systemImage: "link") }
                Button { UIPasteboard.general.string = DeckExporter.textList(deck); show("Deck list copied") } label: { Label("Copy list to clipboard", systemImage: "doc.on.doc") }
                Button {
                    let csv = SortedCSV.export(items: [], decks: [deck], index: db.index, source: priceSource)
                    shareFile = ExportFile.write(csv, name: "\(safeName).csv")
                } label: { Label("Sorted (CSV)", systemImage: "s.circle") }
            } label: { Label("Export", systemImage: "square.and.arrow.up") }
            Divider()
            Button { showRelease = true } label: { Label("Disassemble (cards back to collection)", systemImage: "rectangle.stack.badge.minus") }
                .disabled(deck.storedItems.isEmpty)
            Button { newName = deck.name; showRename = true } label: { Label("Rename", systemImage: "pencil") }
            Button(role: .destructive) { showDelete = true } label: { Label("Delete", systemImage: "trash") }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .accessibilityIdentifier("deck.menu")
    }

    private var safeName: String {
        deck.name.replacingOccurrences(of: "/", with: "-")
    }

    private func pull(includeOtherDecks: Bool) {
        let moved = CollectionActions.pull(into: deck, allItems: items, includeOtherDecks: includeOtherDecks, context: context)
        try? context.save()
        show(moved == 0 ? "Nothing to move" : "Moved \(pluralize(moved, "card")) into \(deck.name)")
    }

    private func deleteDeck() {
        let target = deck
        let ctx = context
        dismiss()
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            CollectionActions.release(target)
            ctx.delete(target)
            try? ctx.save()
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_800_000_000)
            withAnimation { toast = nil }
        }
    }
}

struct DeckEntryTile: View {
    let entry: DeckEntry
    let status: EntryStatus

    @Environment(CardDatabase.self) private var db
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket

    var body: some View {
        let card = db.index.card(id: entry.cardId) ?? db.index.card(named: entry.cardName)
        VStack(alignment: .leading, spacing: 4) {
            CardTile(cardId: card?.id ?? entry.cardId, quantity: entry.quantity,
                     priceText: Money.format(Pricing.price(card: card, setCode: "", rarity: "", source: priceSource), priceSource),
                     dimmed: status.covered == 0)
            statusLabel
        }
    }

    @ViewBuilder
    private var statusLabel: some View {
        if status.missing > 0 {
            Label("\(status.missing) Not Owned", systemImage: "xmark.circle.fill")
                .foregroundStyle(Theme.red)
                .font(.caption2.weight(.semibold))
        } else if status.fromOtherDecks > 0 {
            Label("\(status.fromOtherDecks) in other deck", systemImage: "rectangle.stack.fill")
                .foregroundStyle(Theme.orange)
                .font(.caption2.weight(.semibold))
        } else if status.fromCollection > 0 {
            Label("\(status.fromCollection) In Collection", systemImage: "folder.fill")
                .foregroundStyle(Theme.accent)
                .font(.caption2.weight(.semibold))
        } else {
            Label("In Deck", systemImage: "checkmark.circle.fill")
                .foregroundStyle(Theme.green)
                .font(.caption2.weight(.semibold))
        }
    }
}

/// Details for one deck slot: where the copies are, quantity, board, wishlist.
struct DeckEntrySheet: View {
    @Bindable var entry: DeckEntry
    let deck: Deck
    let holdings: CardHoldings

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @Query private var wishlist: [WishlistItem]

    var body: some View {
        let needed = deck.entries.filter { $0.nameKey == entry.nameKey }.reduce(0) { $0 + $1.quantity }
        let missing = max(0, needed - holdings.total)
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 14) {
                        CardArt(cardId: entry.cardId, kind: .full).frame(width: 90)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(entry.cardName).font(.headline)
                            Text("Deck needs \(needed) · you own \(holdings.total)")
                                .font(.subheadline)
                                .foregroundStyle(missing > 0 ? Theme.red : Theme.green)
                            NavigationLink(value: CardRoute(cardId: entry.cardId)) {
                                Text("Card details").font(.caption.bold())
                            }
                        }
                    }
                }
                Section("Where your copies are") {
                    let lines = holdings.locationLines()
                    if lines.isEmpty {
                        Text("You don't own this card").foregroundStyle(Theme.secondaryText)
                    }
                    ForEach(lines, id: \.self) { line in
                        Label(line, systemImage: line.contains("deck") ? "rectangle.stack" : "folder")
                    }
                }
                Section("In this deck") {
                    Stepper("Copies: \(entry.quantity)", value: $entry.quantity, in: 1...3)
                    Picker("Board", selection: $entry.board) {
                        ForEach(DeckBoard.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                }
                Section {
                    if missing > 0 {
                        Button {
                            CollectionActions.addToWishlist(cardId: entry.cardId, name: entry.cardName, quantity: missing,
                                                            sourceDeck: deck.name, setCode: entry.preferredSetCode,
                                                            setName: entry.preferredSetName, rarity: entry.preferredRarity,
                                                            mode: .atLeast, existing: wishlist, context: context)
                            try? context.save()
                            dismiss()
                        } label: { Label("Add \(missing) to wishlist", systemImage: "heart") }
                    }
                    Button(role: .destructive) {
                        let target = entry
                        let ctx = context
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            ctx.delete(target)
                            try? ctx.save()
                        }
                    } label: { Label("Remove from deck", systemImage: "trash") }
                }
            }
            .navigationTitle(entry.cardName)
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") {
                        deck.updatedAt = Date()
                        try? context.save()
                        dismiss()
                    }
                }
            }
        }
    }
}

/// Pushed from the card picker inside a deck.
struct AddCardToThisDeck: View {
    let card: CardInfo
    let deck: Deck

    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @State private var board: DeckBoard = .main
    @State private var quantity = 1

    var body: some View {
        Form {
            Section {
                HStack(spacing: 12) {
                    CardArt(cardId: card.id).frame(width: 60)
                    Text(card.name).font(.headline)
                }
            }
            Section {
                Picker("Board", selection: $board) {
                    ForEach(DeckBoard.allCases) { Text($0.rawValue).tag($0) }
                }
                Stepper("Copies: \(quantity)", value: $quantity, in: 1...3)
            }
            Section {
                Button("Add to \(deck.name)") {
                    DeckEditing.add(card: card, to: deck, board: board, quantity: quantity, context: context)
                    try? context.save()
                    dismiss()
                }
            }
        }
        .navigationTitle("Add card")
        .onAppear { board = card.isExtraDeck ? .extra : .main }
    }
}

struct MissingCardsSheet: View {
    let deck: Deck
    let analysis: DeckAnalysis

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query private var wishlist: [WishlistItem]
    @State private var shareText: ShareText?
    @State private var shareFile: ExportFile?
    @State private var toast: String?

    var body: some View {
        let lines = OrderExport.lines(from: analysis.missing, deckName: deck.name, index: db.index, source: priceSource)
        NavigationStack {
            List {
                if analysis.missing.isEmpty {
                    Text("You have every card for this deck 🎉")
                }
                ForEach(analysis.missing) { m in
                    let card = db.index.card(id: m.cardId) ?? db.index.card(named: m.name)
                    let price = Pricing.price(card: card, setCode: m.setCode, rarity: m.rarity, source: priceSource)
                    CardRow(cardId: card?.id ?? m.cardId, name: m.name,
                            subtitle: (m.setCode.isEmpty ? "Any print" : m.setCode) + " · each " + Money.format(price, priceSource),
                            quantity: m.missing,
                            trailing: Money.format((price ?? 0) * Double(m.missing), priceSource))
                }
            }
            .listStyle(.plain)
            .overlay(alignment: .bottom) { ToastView(text: toast) }
            .navigationTitle("Missing (\(analysis.missingCount))")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Menu {
                        Button {
                            shareText = ShareText(text: OrderExport.text(lines, title: "Missing for \(deck.name)", source: priceSource))
                        } label: { Label("Share order list", systemImage: "paperplane") }
                        Button {
                            shareFile = ExportFile.write(OrderExport.csv(lines, source: priceSource), name: "\(deck.name) missing.csv")
                        } label: { Label("Export CSV", systemImage: "tablecells") }
                        Button {
                            UIPasteboard.general.string = OrderExport.namesOnly(lines)
                            show("Names copied")
                        } label: { Label("Copy names only", systemImage: "doc.on.doc") }
                        Button {
                            let n = CollectionActions.addMissingToWishlist(analysis, deckName: deck.name, existing: wishlist, context: context)
                            try? context.save()
                            show("\(pluralize(n, "card")) on your wishlist")
                        } label: { Label("Add all to wishlist", systemImage: "heart") }
                    } label: { Label("Export", systemImage: "square.and.arrow.up") }
                    .disabled(analysis.missing.isEmpty)
                    .accessibilityIdentifier("missing.export")
                }
            }
            .sheet(item: $shareText) { ActivityView(items: [$0.text]) }
            .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
        }
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { toast = nil }
        }
    }
}
