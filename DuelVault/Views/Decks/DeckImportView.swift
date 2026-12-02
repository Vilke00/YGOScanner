import SwiftUI
import SwiftData
import UniformTypeIdentifiers
import UIKit

/// Import a deck from the internet: paste (YDK, ydke://, text list), a .ydk/.txt/.csv file, or a link.
/// Shows straight away which cards you already own (any print) and which are missing.
struct DeckImportView: View {
    var targetDeck: Deck? = nil

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query private var items: [CollectionItem]
    @Query private var wishlist: [WishlistItem]

    @State private var text = ""
    @State private var link = ""
    @State private var parsed: ParsedDeck?
    @State private var name = ""
    @State private var error: String?
    @State private var loading = false
    @State private var showFile = false
    @State private var replaceExisting = true
    @State private var addMissingToWishlist = true
    @State private var pullIntoDeck = false
    @FocusState private var editorFocused: Bool

    var body: some View {
        NavigationStack {
            Group {
                if let parsed {
                    preview(parsed)
                } else {
                    input
                }
            }
            .navigationTitle(targetDeck == nil ? "Import deck" : "Import into \(targetDeck!.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(parsed == nil ? "Cancel" : "Back") {
                        if parsed == nil { dismiss() } else { parsed = nil }
                    }
                }
            }
            .fileImporter(isPresented: $showFile,
                          allowedContentTypes: [UTType(filenameExtension: "ydk") ?? .plainText, .plainText, .commaSeparatedText, .text, .data],
                          allowsMultipleSelection: false) { result in
                handleFile(result)
            }
        }
    }

    // MARK: Input

    private var input: some View {
        Form {
            if !db.isReady {
                Section { DatabaseStatusBanner() }
            }
            Section {
                nameField
            } header: {
                Text("Deck name")
            } footer: {
                Text(targetDeck == nil ? "Leave empty to use the name from the file or link." : "Change it to rename this deck.")
            }
            Section {
                TextEditor(text: $text)
                    .focused($editorFocused)
                    .accessibilityIdentifier("deckimport.text")
                    .frame(minHeight: 160)
                    .font(.system(.footnote, design: .monospaced))
                    .autocorrectionDisabled()
                    .textInputAutocapitalization(.never)
                HStack {
                    Button {
                        if let s = UIPasteboard.general.string { text = s }
                    } label: { Label("Paste", systemImage: "doc.on.clipboard") }
                    Spacer()
                    Button("Read list") { editorFocused = false; parseText() }
                        .accessibilityIdentifier("deckimport.read")
                        .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !db.isReady)
                        .bold()
                }
                .buttonStyle(.borderless)
            } header: {
                Text("Paste a deck")
            } footer: {
                Text("Works with YDK content, ydke:// links, and lists like “3 Ash Blossom & Joyous Spring” or “3x Ash Blossom”. Use headers Main / Extra / Side; Extra Deck monsters are sorted automatically.")
            }
            Section("Link") {
                TextField("https://ygoprodeck.com/deck/…", text: $link)
                    .keyboardType(.URL)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button {
                    Task { await fetchLink() }
                } label: {
                    HStack {
                        Text("Load from link")
                        if loading { Spacer(); ProgressView() }
                    }
                }
                .disabled(URL(string: link) == nil || link.isEmpty || loading || !db.isReady)
            }
            Section {
                Button { showFile = true } label: { Label("Choose .ydk / .txt / .csv file", systemImage: "doc") }
                    .disabled(!db.isReady)
            }
            if let error {
                Section { Text(error).foregroundStyle(Theme.red) }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button("Done") { editorFocused = false }
            }
        }
    }

    // MARK: Preview

    private func preview(_ deck: ParsedDeck) -> some View {
        let ownership = OwnershipIndex(items: items)
        var neededByKey: [String: Int] = [:]
        for c in deck.cards { neededByKey[NameKey.make(c.name), default: 0] += c.quantity }
        let missingTotal = neededByKey.reduce(0) { $0 + max(0, $1.value - ownership.owned($1.key)) }
        let ownedTotal = deck.total - missingTotal

        return List {
            Section("Deck name") {
                nameField
            }
            Section {
                if targetDeck != nil {
                    Toggle("Replace current list", isOn: $replaceExisting)
                }
                HStack {
                    stat("Cards", "\(deck.total)", .white)
                    stat("Owned", "\(ownedTotal)", Theme.green)
                    stat("Missing", "\(missingTotal)", missingTotal > 0 ? Theme.red : Theme.green)
                }
                Text("Main \(deck.count(.main)) · Extra \(deck.count(.extra)) · Side \(deck.count(.side))")
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                if missingTotal > 0 {
                    Toggle("Add missing cards to wishlist", isOn: $addMissingToWishlist)
                }
                Toggle("Pull owned cards into the deck box", isOn: $pullIntoDeck)
            } footer: {
                Text("Ownership ignores the print: any copy you own counts.")
            }
            if !deck.unresolved.isEmpty {
                Section("Not found in the card database") {
                    Text(deck.unresolved.joined(separator: ", "))
                        .font(.footnote)
                        .foregroundStyle(Theme.orange)
                }
            }
            ForEach(DeckBoard.allCases) { board in
                let cards = deck.cards.filter { $0.board == board }
                if !cards.isEmpty {
                    Section(board.rawValue) {
                        ForEach(cards) { c in
                            let key = NameKey.make(c.name)
                            let have = ownership.owned(key)
                            let need = neededByKey[key] ?? c.quantity
                            HStack(spacing: 10) {
                                CardArt(cardId: c.cardId).frame(width: 34)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("\(c.quantity)× \(c.name)").font(.subheadline)
                                    let h = ownership.holdings(key)
                                    Text(have == 0 ? "Not owned" : h.locationLines().joined(separator: " · "))
                                        .font(.caption2)
                                        .foregroundStyle(Theme.secondaryText)
                                        .lineLimit(2)
                                }
                                Spacer()
                                Image(systemName: have >= need ? "checkmark.circle.fill" : (have > 0 ? "circle.lefthalf.filled" : "xmark.circle.fill"))
                                    .foregroundStyle(have >= need ? Theme.green : (have > 0 ? Theme.orange : Theme.red))
                            }
                        }
                    }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            Button { create(deck) } label: {
                Text(targetDeck == nil ? "Create deck" : "Import into deck")
                    .font(.headline)
                    .frame(maxWidth: .infinity)
                    .padding()
                    .background(Capsule().fill(.white))
                    .foregroundStyle(.black)
            }
            .padding()
            .accessibilityIdentifier("deckimport.create")
        }
    }

    private var nameField: some View {
        HStack {
            TextField(targetDeck?.name ?? "e.g. Spellcaster slop", text: $name, axis: .vertical)
                .font(.title3.weight(.semibold))
                .lineLimit(1...3)
                .submitLabel(.done)
                .onChange(of: name) { _, v in
                    if v.contains("\n") { name = v.replacingOccurrences(of: "\n", with: "") }
                }
                .accessibilityIdentifier("deckimport.name")
            if !name.isEmpty {
                Button { name = "" } label: {
                    Image(systemName: "xmark.circle.fill").foregroundStyle(Theme.secondaryText)
                }
                .buttonStyle(.borderless)
                .accessibilityLabel("Clear name")
            }
        }
        .padding(.vertical, 4)
    }

    /// The name to use: what the user typed, else the file/link name, else the deck being imported into.
    private func finalName(_ parsed: ParsedDeck) -> String {
        let typed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        if !typed.isEmpty { return typed }
        if let targetDeck { return targetDeck.name }
        let fromFile = parsed.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return fromFile.isEmpty ? "Imported deck" : fromFile
    }

    private func stat(_ title: String, _ value: String, _ color: Color) -> some View {
        VStack {
            Text(value).font(.title3.bold()).foregroundStyle(color)
            Text(title).font(.caption).foregroundStyle(Theme.secondaryText)
        }
        .frame(maxWidth: .infinity)
    }

    // MARK: Actions

    private func parseText() {
        error = nil
        do {
            var d = try DeckParser.parse(text, index: db.index)
            if d.cards.isEmpty { throw DeckIOError.empty }
            if d.name.isEmpty { d.name = "Imported deck" }
            if name.trimmingCharacters(in: .whitespaces).isEmpty, targetDeck == nil { name = d.name }
            parsed = d
        } catch let e {
            error = e.localizedDescription
        }
    }

    private func fetchLink() async {
        guard let url = URL(string: link.trimmingCharacters(in: .whitespaces)) else { return }
        loading = true
        error = nil
        do {
            var d = try await DeckParser.fetch(url, index: db.index)
            if d.cards.isEmpty { throw DeckIOError.noDeckFound }
            if d.name.isEmpty { d.name = "Imported deck" }
            if name.trimmingCharacters(in: .whitespaces).isEmpty, targetDeck == nil { name = d.name }
            parsed = d
        } catch let e {
            error = e.localizedDescription
        }
        loading = false
    }

    private func handleFile(_ result: Result<[URL], Error>) {
        guard case .success(let urls) = result, let url = urls.first else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            error = "Couldn't read the file."
            return
        }
        text = String(decoding: data, as: UTF8.self)
        parseText()
        if parsed != nil, targetDeck == nil, name == "Imported deck" || name.isEmpty {
            name = url.deletingPathExtension().lastPathComponent
            parsed?.name = name
        }
    }

    private func create(_ parsed: ParsedDeck) {
        let deck: Deck
        if let targetDeck {
            deck = targetDeck
            deck.name = finalName(parsed)
            if replaceExisting {
                for e in deck.entries { context.delete(e) }
                deck.entries = []
            }
        } else {
            deck = Deck(name: finalName(parsed))
            context.insert(deck)
        }
        var order = (deck.entries.map { $0.sortIndex }.max() ?? 0) + 1
        for c in parsed.cards {
            let key = NameKey.make(c.name)
            if let existing = deck.entries.first(where: { $0.nameKey == key && $0.board == c.board.rawValue }) {
                existing.quantity += c.quantity
                continue
            }
            let e = DeckEntry(cardId: c.cardId, cardName: c.name, board: c.board, quantity: c.quantity, sortIndex: order)
            order += 1
            context.insert(e)
            e.deck = deck
            e.preferredSetCode = c.setCode
            if deck.coverCardId == 0, c.cardId > 0 { deck.coverCardId = c.cardId }
        }
        deck.updatedAt = Date()
        try? context.save()

        if pullIntoDeck {
            CollectionActions.pull(into: deck, allItems: items, includeOtherDecks: false, context: context)
        }
        if addMissingToWishlist {
            let analysis = DeckAnalysis(deck: deck, ownership: OwnershipIndex(items: items))
            CollectionActions.addMissingToWishlist(analysis, deckName: deck.name, existing: wishlist, context: context)
        }
        try? context.save()
        dismiss()
    }
}
