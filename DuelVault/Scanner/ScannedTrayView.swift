import SwiftUI
import UIKit
import SwiftData

/// Review scanned cards, fix prints / unrecognized cards, then add them to the collection, a folder or a deck.
struct ScannedTrayView: View {
    @ObservedObject var model: ScannerModel

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("scanCondition") private var scanCondition = CardCondition.nearMint.rawValue
    @AppStorage("scanPrinting") private var scanPrinting = Printing.firstEdition.rawValue
    @Query private var items: [CollectionItem]

    @State private var selecting = false
    @State private var selection: Set<UUID> = []
    @State private var editingId: UUID?
    @State private var showDestination = false
    @State private var showDeleteAll = false
    @State private var resultText: String?

    private var targets: [ScanCandidate] {
        selecting ? model.scanned.filter { selection.contains($0.id) } : model.scanned
    }

    private var totalValue: Double {
        model.scanned.reduce(0) { sum, c in
            sum + (price(c) ?? 0) * Double(c.quantity)
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if model.scanned.isEmpty {
                    EmptyStateView(icon: "tray", title: "No cards yet", message: "Scan cards to see them here.",
                                   actionTitle: "Scan cards", action: { dismiss() })
                } else {
                    List {
                        let unknown = model.scanned.filter { !$0.isRecognized }.count
                        if unknown > 0 {
                            Section {
                                Label("\(unknown) card\(unknown == 1 ? "" : "s") couldn't be read. Tap to pick the right card.",
                                      systemImage: "exclamationmark.triangle.fill")
                                    .font(.footnote)
                                    .foregroundStyle(Theme.orange)
                            }
                        }
                        Section {
                            ForEach(model.scanned) { c in
                                row(c)
                                    .contentShape(Rectangle())
                                    .onTapGesture {
                                        if selecting {
                                            if selection.contains(c.id) { selection.remove(c.id) } else { selection.insert(c.id) }
                                        } else {
                                            editingId = c.id
                                        }
                                    }
                            }
                            .onDelete { offsets in model.scanned.remove(atOffsets: offsets) }
                        }
                    }
                    .listStyle(.plain)
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    if selecting {
                        Button(selection.count == model.scanned.count ? "Deselect All" : "Select All") {
                            selection = selection.count == model.scanned.count ? [] : Set(model.scanned.map { $0.id })
                        }
                    } else {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                    }
                }
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        Text(selecting ? "\(selection.count) Selected" : "\(model.scanned.reduce(0) { $0 + $1.quantity }) Cards")
                            .font(.headline)
                        if !selecting {
                            Text(Money.format(totalValue, priceSource)).font(.caption).foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(selecting ? "Done" : "Select") {
                        selecting.toggle()
                        selection = []
                    }
                    .disabled(model.scanned.isEmpty)
                }
            }
            .safeAreaInset(edge: .bottom) {
                if !model.scanned.isEmpty {
                    HStack(spacing: 12) {
                        Button {
                            showDeleteAll = true
                        } label: {
                            Label(selecting ? "Delete" : "Delete All", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Capsule().fill(Theme.red.opacity(0.9)))
                                .foregroundStyle(.white)
                        }
                        .disabled(selecting && selection.isEmpty)
                        Button {
                            showDestination = true
                        } label: {
                            Label("Add to", systemImage: "plus")
                                .frame(maxWidth: .infinity)
                                .padding()
                                .background(Capsule().fill(.white))
                                .foregroundStyle(.black)
                        }
                        .disabled(targets.filter { $0.isRecognized }.isEmpty)
                    }
                    .font(.headline)
                    .padding()
                    .background(.ultraThinMaterial)
                }
            }
            .sheet(isPresented: $showDestination) {
                DestinationPickerSheet(title: "Add \(targets.filter { $0.isRecognized }.reduce(0) { $0 + $1.quantity }) cards to…") { folder, deck in
                    addTargets(folder: folder, deck: deck)
                }
            }
            .sheet(item: Binding(get: { editingId.map { EditToken(id: $0) } }, set: { editingId = $0?.id })) { token in
                CandidateEditorSheet(model: model, candidateId: token.id)
            }
            .confirmationDialog(selecting ? "Delete \(selection.count) scanned cards?" : "Delete all scanned cards?",
                                isPresented: $showDeleteAll, titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    if selecting {
                        model.scanned.removeAll { selection.contains($0.id) }
                        selection = []
                    } else {
                        model.scanned.removeAll()
                        model.lastFound = nil
                    }
                }
            }
            .alert("Added", isPresented: Binding(get: { resultText != nil }, set: { if !$0 { resultText = nil } })) {
                Button("OK") {
                    if model.scanned.isEmpty { dismiss() }
                }
            } message: {
                Text(resultText ?? "")
            }
        }
    }

    private struct EditToken: Identifiable {
        let id: UUID
    }

    private func price(_ c: ScanCandidate) -> Double? {
        guard c.isRecognized else { return nil }
        return Pricing.price(card: db.index.card(id: c.cardId), setCode: c.setCode, rarity: c.rarity, source: priceSource)
    }

    @ViewBuilder
    private func row(_ c: ScanCandidate) -> some View {
        HStack(spacing: 12) {
            if selecting {
                Image(systemName: selection.contains(c.id) ? "checkmark.circle.fill" : "circle")
                    .foregroundStyle(selection.contains(c.id) ? Theme.accent : Theme.secondaryText)
                    .font(.title3)
            }
            ZStack(alignment: .bottomLeading) {
                if c.isRecognized {
                    CardArt(cardId: c.cardId)
                } else if let thumb = c.thumbnail {
                    Image(uiImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 4))
                } else {
                    CardArt(cardId: 0)
                }
                Badge(text: "\(c.quantity)").padding(2)
            }
            .frame(width: 50)

            VStack(alignment: .leading, spacing: 3) {
                Text(c.isRecognized ? c.cardName : "Not recognized – tap to identify")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(c.isRecognized ? Color.white : Theme.orange)
                    .lineLimit(2)
                if c.isRecognized {
                    HStack(spacing: 6) {
                        if c.isAnyPrint {
                            Badge(text: "ANY PRINT", color: Theme.accent.opacity(0.8))
                        } else {
                            Text(c.setCode).font(.caption.monospaced())
                            if c.rarity.isEmpty {
                                Badge(text: "RARITY?", color: Theme.orange.opacity(0.85))
                            } else {
                                Text(c.rarity).font(.caption).foregroundStyle(Theme.secondaryText).lineLimit(1)
                            }
                        }
                        if let printing = c.printing {
                            Text(Printing.short(for: printing)).font(.caption.weight(.semibold))
                        }
                        Text(CardLanguage.flag(for: c.language)).font(.caption)
                    }
                    Text("via \(c.method.rawValue.lowercased())")
                        .font(.caption2)
                        .foregroundStyle(Theme.secondaryText)
                }
            }
            Spacer()
            if c.isRecognized {
                Text(Money.format(price(c), priceSource))
                    .font(.subheadline.monospacedDigit())
            }
        }
        .padding(.vertical, 4)
    }

    private func addTargets(folder: Folder?, deck: Deck?) {
        let toAdd = targets.filter { $0.isRecognized }
        var count = 0
        var current = items
        for c in toAdd {
            let draft = ItemDraft(
                cardId: c.cardId, cardName: c.cardName, setCode: c.setCode, setName: c.setName, rarity: c.rarity,
                condition: scanCondition, printing: c.printing ?? scanPrinting, language: c.language, quantity: c.quantity,
                pricePaid: price(c), dateBought: Date(), paidCurrency: priceSource.currencySymbol
            )
            let item = CollectionActions.add(draft, folder: folder, deck: deck, existing: current, context: context)
            if !current.contains(where: { $0.uid == item.uid }) { current.append(item) }
            count += c.quantity
        }
        if let folder, folder.coverCardId == 0, let first = toAdd.first { folder.coverCardId = first.cardId }
        if let deck { deck.updatedAt = Date() }
        try? context.save()
        let ids = Set(toAdd.map { $0.id })
        model.scanned.removeAll { ids.contains($0.id) }
        if let last = model.lastFound, ids.contains(last.id) { model.lastFound = nil }
        selection = []
        selecting = false
        let place = deck?.name ?? folder?.name ?? "your collection"
        var text = "\(count) card\(count == 1 ? "" : "s") added to \(place)."
        let left = model.scanned.filter { !$0.isRecognized }.count
        if left > 0 { text += " \(left) unrecognized card\(left == 1 ? " is" : "s are") still in Scanned." }
        resultText = text
    }
}

/// Fix a scanned card: identify it, change the print (or Any print), rarity, language and quantity.
struct CandidateEditorSheet: View {
    @ObservedObject var model: ScannerModel
    let candidateId: UUID

    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [CardInfo] = []
    @State private var changingCard = false

    private var index: Int? { model.scanned.firstIndex { $0.id == candidateId } }

    var body: some View {
        NavigationStack {
            Group {
                if let i = index {
                    let c = model.scanned[i]
                    if !c.isRecognized || changingCard {
                        identify(c)
                    } else if let card = db.index.card(id: c.cardId) {
                        editor(i, card: card)
                    }
                } else {
                    Text("Removed").foregroundStyle(Theme.secondaryText)
                }
            }
            .navigationTitle("Scanned card")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private func identify(_ c: ScanCandidate) -> some View {
        List {
            if let thumb = c.thumbnail {
                HStack {
                    Spacer()
                    Image(uiImage: thumb)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(height: 180)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                    Spacer()
                }
                .listRowBackground(Color.clear)
            }
            ForEach(results) { card in
                Button {
                    guard let i = index else { return }
                    model.scanned[i].cardId = card.id
                    model.scanned[i].cardName = card.name
                    model.scanned[i].setCode = ""
                    model.scanned[i].setName = ""
                    model.scanned[i].rarity = ""
                    model.scanned[i].rarityOptions = []
                    model.scanned[i].method = .manual
                    changingCard = false
                } label: {
                    CardRow(cardId: card.id, name: card.name, subtitle: card.typeLine)
                }
                .buttonStyle(.plain)
            }
        }
        .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Which card is it?")
        .autocorrectionDisabled()
        .task(id: query) {
            try? await Task.sleep(nanoseconds: 150_000_000)
            if Task.isCancelled { return }
            results = query.isEmpty ? [] : db.index.search(query, limit: 60)
        }
    }

    private func editor(_ i: Int, card: CardInfo) -> some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    CardArt(cardId: card.id, kind: .full).frame(width: 90)
                    VStack(alignment: .leading, spacing: 6) {
                        Text(card.name).font(.headline)
                        Text(card.typeLine).font(.caption).foregroundStyle(Theme.secondaryText)
                        Button("Wrong card?") { changingCard = true; query = "" }
                            .font(.caption.bold())
                    }
                }
            }
            Section {
                PrintPicker(card: card,
                            setCode: Binding(get: { model.scanned[safe: i]?.setCode ?? "" },
                                             set: { if model.scanned.indices.contains(i) { model.scanned[i].setCode = $0 } }),
                            rarity: Binding(get: { model.scanned[safe: i]?.rarity ?? "" },
                                            set: { if model.scanned.indices.contains(i) { model.scanned[i].rarity = $0 } }),
                            setName: Binding(get: { model.scanned[safe: i]?.setName ?? "" },
                                             set: { if model.scanned.indices.contains(i) { model.scanned[i].setName = $0 } }))
            } header: {
                Text("Print")
            } footer: {
                Text("“Any print” is used when the set code couldn't be read. Pick the exact print if you know it.")
            }
            Section {
                Stepper("Quantity: \(model.scanned[safe: i]?.quantity ?? 1)",
                        value: Binding(get: { model.scanned[safe: i]?.quantity ?? 1 },
                                       set: { if model.scanned.indices.contains(i) { model.scanned[i].quantity = $0 } }),
                        in: 1...99)
                Picker("Edition", selection: Binding(get: { model.scanned[safe: i]?.printing ?? "" },
                                                     set: { if model.scanned.indices.contains(i) { model.scanned[i].printing = $0.isEmpty ? nil : $0 } })) {
                    Text("Scanner default").tag("")
                    ForEach(Printing.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Language", selection: Binding(get: { model.scanned[safe: i]?.language ?? "en" },
                                                      set: { if model.scanned.indices.contains(i) { model.scanned[i].language = $0 } })) {
                    ForEach(CardLanguage.allCases) { Text("\($0.flag) \($0.label)").tag($0.rawValue) }
                }
            }
            Section {
                Button("Remove from scanned", role: .destructive) {
                    let id = candidateId
                    dismiss()
                    model.scanned.removeAll { $0.id == id }
                }
            }
        }
    }
}

extension Array {
    subscript(safe index: Int) -> Element? {
        indices.contains(index) ? self[index] : nil
    }
}
