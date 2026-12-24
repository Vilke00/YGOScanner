import SwiftUI
import SwiftData
import UniformTypeIdentifiers

struct SettingsView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("scanCondition") private var scanCondition = CardCondition.nearMint.rawValue
    @AppStorage("scanPrinting") private var scanPrinting = Printing.firstEdition.rawValue
    @AppStorage("scanLanguage") private var scanLanguage = "en"
    @AppStorage("scanHaptics") private var haptics = true
    @AppStorage(PrintImageStore.enabledKey) private var printImages = true
    @AppStorage(AutoBackup.enabledKey) private var autoBackup = true
    @AppStorage(AutoBackup.lastKey) private var lastBackupAt: Double = 0
    @AppStorage(AutoBackup.keepKey) private var backupKeep = AutoBackup.defaultKeep
    @Query private var items: [CollectionItem]
    @Query private var decks: [Deck]
    @Query private var folders: [Folder]
    @Query private var wishlist: [WishlistItem]

    @State private var showImport = false
    @State private var shareFile: ExportFile?
    @State private var showWipe = false
    @State private var backupMessage: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Picker("Prices from", selection: $priceSource) {
                        ForEach(PriceSource.allCases) { Text("\($0.label) (\($0.currencySymbol))").tag($0) }
                    }
                    .pickerStyle(.segmented)
                    if priceSource == .cardmarket {
                        LabeledContent("Cardmarket prices") {
                            if db.cardmarketLoading {
                                ProgressView()
                            } else {
                                Text(db.cardmarketDate.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Not loaded")
                            }
                        }
                        Button {
                            Task { await db.refreshCardmarket(force: true) }
                        } label: {
                            Label("Update Cardmarket prices", systemImage: "arrow.clockwise")
                        }
                        .disabled(db.cardmarketLoading || !db.isReady)
                        if let error = db.cardmarketError {
                            Text(error).font(.caption).foregroundStyle(Theme.red)
                        }
                    }
                } header: {
                    Text("Prices")
                } footer: {
                    Text(priceSource == .cardmarket
                         ? "Cardmarket (EUR): the Price Trend of the exact print (set code and rarity), from Cardmarket's public price guide, updated daily (about 18 MB, on Wi‑Fi). Any print shows the cheapest print. Edition and language don't change the price."
                         : "TCGplayer (USD): market price per print when the set code is known, from YGOPRODeck (updated daily).")
                }

                Section("Scanner defaults") {
                    Picker("Condition", selection: $scanCondition) {
                        ForEach(CardCondition.allCases) { Text($0.label).tag($0.rawValue) }
                    }
                    Picker("Edition", selection: $scanPrinting) {
                        ForEach(Printing.allCases) { Text($0.rawValue).tag($0.rawValue) }
                    }
                    Picker("Language", selection: $scanLanguage) {
                        ForEach(CardLanguage.allCases) { Text("\($0.flag) \($0.label)").tag($0.rawValue) }
                    }
                    Toggle("Vibrate on scan", isOn: $haptics)
                }

                Section {
                    Toggle("Show each card's own print", isOn: $printImages)
                        .accessibilityIdentifier("settings.printImages")
                } header: {
                    Text("Images")
                } footer: {
                    Text("Collection cards show a scan of the exact print you own (set, rarity, foil, edition, language) from Yugipedia when one exists. Each image is downloaded once and kept on the phone. Off: the standard image for every print.")
                }

                Section {
                    Button { showImport = true } label: {
                        Label("Import from Sorted (CSV)", systemImage: "square.and.arrow.down")
                    }
                    Button { exportSorted() } label: {
                        Label("Export to Sorted (CSV)", systemImage: "square.and.arrow.up")
                    }
                } header: {
                    Text("Sorted")
                } footer: {
                    Text("Uses the same columns as Sorted’s export, so files can go both ways. Folders and decks are kept; deck cards you don’t own are kept as placeholders.")
                }

                Section {
                    Toggle("Back up when leaving the app", isOn: $autoBackup)
                    Picker("Keep", selection: $backupKeep) {
                        ForEach(AutoBackup.keepChoices, id: \.self) { Text("Last \($0) backups").tag($0) }
                    }
                    LabeledContent("Last backup", value: lastBackupAt > 0
                                   ? Date(timeIntervalSince1970: lastBackupAt).formatted(date: .abbreviated, time: .shortened)
                                   : "Never")
                    Button { backupNow() } label: {
                        Label("Back up now", systemImage: "externaldrive.badge.checkmark")
                    }
                    .accessibilityIdentifier("settings.backupNow")
                    if lastBackupAt > 0, let csv = AutoBackup.latestCSV {
                        Button { shareFile = ExportFile(url: csv) } label: {
                            Label("Share latest backup (CSV)", systemImage: "square.and.arrow.up")
                        }
                    }
                    if let backupMessage {
                        Text(backupMessage).font(.footnote).foregroundStyle(.secondary)
                            .accessibilityIdentifier("settings.backupMessage")
                    }
                    NavigationLink { RecoveryView() } label: {
                        Label("Find lost collection", systemImage: "lifepreserver")
                    }
                    .accessibilityIdentifier("settings.recovery")
                    if StoreHealth.openError != nil {
                        Text("The saved collection couldn't be opened at launch. Open Find lost collection.")
                            .font(.footnote).foregroundStyle(Theme.red)
                    }
                } header: {
                    Text("Backup & recovery")
                } footer: {
                    Text(backupFooter)
                }

                Section {
                    LabeledContent("Cards", value: db.index.cards.count.formatted())
                    LabeledContent("Sets", value: db.index.sets.count.formatted())
                    LabeledContent("Updated", value: db.lastUpdated.map { $0.formatted(date: .abbreviated, time: .shortened) } ?? "Never")
                    Button {
                        Task { await db.refresh() }
                    } label: {
                        HStack {
                            Text("Update cards & prices now")
                            if db.isLoading { Spacer(); ProgressView() }
                        }
                    }
                    .disabled(db.isLoading)
                    if let e = db.errorText { Text(e).font(.footnote).foregroundStyle(Theme.red) }
                } header: {
                    Text("Card database")
                } footer: {
                    Text("Card data, images and prices: YGOPRODeck. The database refreshes automatically every 3 days.")
                }

                Section("Your data") {
                    LabeledContent("Stacks in collection", value: "\(items.count)")
                    LabeledContent("Cards", value: "\(items.reduce(0) { $0 + $1.quantity })")
                    LabeledContent("Folders / decks", value: "\(folders.count) / \(decks.count)")
                    LabeledContent("Wishlist", value: "\(wishlist.count)")
                    NavigationLink { SalesView() } label: { Label("Sales history", systemImage: "banknote") }
                    Button("Delete everything…", role: .destructive) { showWipe = true }
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .onChange(of: priceSource) { _, source in
                if source == .cardmarket { Task { await db.refreshCardmarket() } }
            }
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .accessibilityIdentifier("settings.done")
                }
            }
            .sheet(isPresented: $showImport) { SortedImportView() }
            .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
            .confirmationDialog("Delete your whole collection, all folders, decks and the wishlist?",
                                isPresented: $showWipe, titleVisibility: .visible) {
                Button("Delete everything", role: .destructive) { wipe() }
            }
        }
    }

    private func exportSorted() {
        let csv = SortedCSV.export(items: items, decks: decks, index: db.index, source: priceSource)
        let df = DateFormatter()
        df.dateFormat = "yyyy-MM-dd"
        shareFile = ExportFile.write(csv, name: "DuelVault-Sorted-\(df.string(from: Date())).csv")
    }

    private var backupFooter: String {
        let place = AutoBackup.outsideFolder != nil
            ? "Files → On My iPhone → LiveContainer → DuelVault Backups (outside the app's own data folder, so they stay if LiveContainer starts the app in a new one), and also in the app's Documents/Backups"
            : "Files → On My iPhone → DuelVault → Backups"
        return "Every time you leave the app and something changed, a new backup (database + Sorted CSV) is saved in \(place). Older ones are not overwritten: the newest \(backupKeep) are kept, plus always the one with the most cards. Find lost collection brings a backup back."
    }

    private func backupNow() {
        do {
            if let day = try AutoBackup.run(context: context, index: db.index, force: true) {
                backupMessage = "Saved: \(day.lastPathComponent)."
            } else {
                backupMessage = "Nothing to back up yet."
            }
        } catch let e {
            backupMessage = "Backup failed: \(e.localizedDescription)"
        }
    }

    private func wipe() {
        for i in items { context.delete(i) }
        for d in decks { context.delete(d) }
        for f in folders { context.delete(f) }
        for w in wishlist { context.delete(w) }
        try? context.delete(model: SaleRecord.self)
        try? context.save()
    }
}

/// Picks a Sorted CSV, previews it and imports it.
struct SortedImportView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss

    @State private var showPicker = false
    @State private var rows: [SortedCSV.Row] = []
    @State private var fileName = ""
    @State private var mode = 0
    @State private var folderName = "Sorted import"
    @State private var summary: String?
    @State private var error: String?
    @State private var importing = false
    @State private var replaceExisting = false
    @State private var confirmReplace = false
    @Query private var existingItems: [CollectionItem]
    @Query private var existingDecks: [Deck]
    @Query private var existingFolders: [Folder]

    private var existingCount: Int { existingItems.reduce(0) { $0 + $1.quantity } }

    var body: some View {
        NavigationStack {
            Form {
                if !db.isReady {
                    Section { DatabaseStatusBanner() }
                }
                Section {
                    Button { showPicker = true } label: {
                        Label(rows.isEmpty ? "Choose Sorted CSV file" : fileName, systemImage: "doc.text")
                    }
                } footer: {
                    Text("In Sorted: Collection → ⋯ → Export → Sorted (CSV). Save the file to Files, then pick it here.")
                }
                if !rows.isEmpty {
                    let folderNames = Set(rows.filter { $0.listType.lowercased() == "folder" }.map { $0.listName })
                    let deckNames = Set(rows.filter { $0.listType.lowercased() == "deck" }.map { $0.listName })
                    let owned = rows.filter { $0.isOwned }
                    Section("File") {
                        LabeledContent("Rows", value: "\(rows.count)")
                        LabeledContent("Cards you own", value: "\(owned.reduce(0) { $0 + $1.quantity })")
                        LabeledContent("Folders", value: folderNames.isEmpty ? "–" : folderNames.sorted().joined(separator: ", "))
                            .lineLimit(3)
                        LabeledContent("Decks", value: deckNames.isEmpty ? "–" : deckNames.sorted().joined(separator: ", "))
                    }
                    Section("Import as") {
                        Picker("Import as", selection: $mode) {
                            Text("Keep folders & decks").tag(0)
                            Text("Everything loose in collection").tag(1)
                            Text("Into one new folder").tag(2)
                        }
                        .pickerStyle(.inline)
                        .labelsHidden()
                        if mode == 2 {
                            TextField("Folder name", text: $folderName)
                        }
                    }
                    if existingCount > 0 {
                        Section {
                            Picker("You already have \(existingCount) cards", selection: $replaceExisting) {
                                Text("Add to what I have").tag(false)
                                Text("Replace my collection").tag(true)
                            }
                            .pickerStyle(.inline)
                            .accessibilityIdentifier("sortedimport.replace")
                        } header: {
                            Text("You already have \(existingCount) cards")
                        } footer: {
                            Text(replaceExisting
                                 ? "Deletes your current cards, folders and decks (\(existingFolders.count) folders, \(existingDecks.count) decks) and imports this file instead. Wishlist and sales history stay."
                                 : "Importing the same file again adds its cards a second time. Pick “Replace my collection” to refresh from a newer Sorted export.")
                        }
                    }
                    Section {
                        Button {
                            if replaceExisting && existingCount > 0 { confirmReplace = true } else { runImport() }
                        } label: {
                            HStack {
                                Text("Import \(owned.reduce(0) { $0 + $1.quantity }) cards").bold()
                                if importing { Spacer(); ProgressView() }
                            }
                        }
                        .disabled(!db.isReady || importing)
                    }
                }
                if let summary {
                    Section("Done") { Text(summary) }
                }
                if let error {
                    Section { Text(error).foregroundStyle(Theme.red) }
                }
            }
            .navigationTitle("Import from Sorted")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(summary == nil ? "Cancel" : "Close") { dismiss() } }
            }
            .confirmationDialog("Replace your \(existingCount) cards, \(existingFolders.count) folders and \(existingDecks.count) decks with this file?",
                                isPresented: $confirmReplace, titleVisibility: .visible) {
                Button("Replace and import", role: .destructive) { runImport() }
            }
            .fileImporter(isPresented: $showPicker, allowedContentTypes: [.commaSeparatedText, .plainText, .text, .data],
                          allowsMultipleSelection: false) { result in
                load(result)
            }
        }
    }

    private func load(_ result: Result<[URL], Error>) {
        error = nil
        summary = nil
        guard case .success(let urls) = result, let url = urls.first else { return }
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        guard let data = try? Data(contentsOf: url) else {
            error = "Couldn't read the file."
            return
        }
        let text = String(decoding: data, as: UTF8.self)
        let parsed = SortedCSV.parseRows(text)
        if parsed.isEmpty {
            error = "No cards found. Is this a Sorted CSV export?"
            return
        }
        rows = parsed
        fileName = url.lastPathComponent
    }

    private func runImport() {
        importing = true
        let target: SortedCSV.ImportTarget
        switch mode {
        case 1: target = .flatten
        case 2: target = .folder(folderName.isEmpty ? "Sorted import" : folderName)
        default: target = .keepStructure
        }
        do {
            if replaceExisting {
                for i in existingItems { context.delete(i) }
                for d in existingDecks { context.delete(d) }
                for f in existingFolders { context.delete(f) }
                try context.save()
            }
            let result = try SortedCSV.importRows(rows, target: target, index: db.index, context: context)
            summary = result.text
            rows = []
        } catch let e {
            error = e.localizedDescription
        }
        importing = false
    }
}
