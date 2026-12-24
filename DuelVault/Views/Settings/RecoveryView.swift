import SwiftUI
import SwiftData

/// "Find lost collection": lists older copies of the database found on the phone and restores one.
struct RecoveryView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Query private var items: [CollectionItem]
    @Query private var decks: [Deck]
    @Query private var folders: [Folder]
    @Query private var wishlist: [WishlistItem]

    @State private var scanning = false
    @State private var scanned = false
    @State private var found: [DataRecovery.Found] = []
    @State private var pending: DataRecovery.Found?
    @State private var askMerge = false
    @State private var confirmRestore = false
    @State private var summary: String?
    @State private var error: String?
    @State private var cached: [DataRecovery.CachedPrint] = []
    @State private var confirmCached = false
    @State private var storeInfo = ""

    private var currentCards: Int { items.reduce(0) { $0 + $1.quantity } }
    private var hasData: Bool { !items.isEmpty || !decks.isEmpty || !wishlist.isEmpty }

    var body: some View {
        Form {
            if let openError = StoreHealth.openError {
                Section {
                    Text("The saved collection couldn't be opened when the app started: \(openError)")
                        .foregroundStyle(Theme.red)
                }
            }
            Section {
                LabeledContent("In the app now", value: "\(pluralize(currentCards, "card")), \(pluralize(folders.count, "folder")), \(pluralize(decks.count, "deck"))")
                if !storeInfo.isEmpty {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Database file").font(.caption).foregroundStyle(.secondary)
                        Text(storeInfo).font(.caption2.monospaced()).textSelection(.enabled)
                    }
                }
            } footer: {
                Text("Looks for older copies of DuelVault's database on this phone: other data folders of this app (LiveContainer keeps one per container and can start a new, empty one after a reinstall) and the automatic backups. They are only read, never changed.")
            }

            if let summary {
                Section("Restored") {
                    Text(summary).accessibilityIdentifier("recovery.summary")
                }
            }
            if let error {
                Section { Text(error).foregroundStyle(Theme.red) }
            }

            if scanning {
                Section {
                    HStack(spacing: 10) {
                        ProgressView()
                        Text("Looking for copies…").foregroundStyle(.secondary)
                    }
                }
            } else if scanned && found.isEmpty {
                Section {
                    Text("No other copy found.").bold()
                        .accessibilityIdentifier("recovery.none")
                } footer: {
                    Text("If you use LiveContainer: long-press DuelVault there and check its settings for another data folder or container. In the Files app, On My iPhone → LiveContainer → Data → Application has one folder per app container; a DuelVault database is Library/Application Support/default.store. You can also import your last Sorted CSV export (Settings → Import from Sorted).")
                }
            }

            ForEach(Array(found.enumerated()), id: \.element.id) { index, copy in
                Section {
                    foundRow(copy, index: index)
                    if copy.error == nil {
                        Button {
                            pending = copy
                            if hasData { askMerge = true } else { confirmRestore = true }
                        } label: {
                            Label("Restore this copy", systemImage: "arrow.uturn.backward.circle.fill").bold()
                        }
                        .accessibilityIdentifier("recovery.restore.\(index)")
                    }
                } header: {
                    Text(title(for: copy))
                }
            }

            if !scanning && !missingCached.isEmpty {
                Section {
                    Text("\(pluralize(missingCached.count, "print")) you had in the collection aren't in the app now.")
                        .accessibilityIdentifier("recovery.cached")
                    DisclosureGroup("Show them") {
                        ForEach(missingCached, id: \.key) { p in
                            VStack(alignment: .leading, spacing: 1) {
                                Text(p.cardName).font(.subheadline)
                                Text([p.setCode, p.rarity, p.printing, p.language.uppercased()].filter { !$0.isEmpty }.joined(separator: " · "))
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    Button { confirmCached = true } label: {
                        Label("Add them to a new folder", systemImage: "folder.badge.plus")
                    }
                    .disabled(!db.isReady)
                } header: {
                    Text("From the image cache")
                } footer: {
                    Text("The app keeps the images of the prints it showed in your collection, so it knows which prints you had, but not how many or in which folder. Use this after restoring a database or re-importing your Sorted export, to get back cards added since. One copy of each is added.")
                }
            }

            if scanned && !scanning {
                Section {
                    Button { Task { await scan() } } label: {
                        Label("Search again", systemImage: "arrow.clockwise")
                    }
                }
            }
        }
        .navigationTitle("Find lost collection")
        .navigationBarTitleDisplayMode(.inline)
        .task { if !scanned { await scan() } }
        .confirmationDialog("You have \(pluralize(currentCards, "card")) in the app now. What should happen to them?",
                            isPresented: $askMerge, titleVisibility: .visible, presenting: pending) { copy in
            Button("Add the found cards to them") { restore(copy, replace: false) }
            Button("Replace them with the found copy", role: .destructive) { restore(copy, replace: true) }
        }
        .confirmationDialog("Restore \(pluralize(pending?.cards ?? 0, "card")) from this copy?",
                            isPresented: $confirmRestore, titleVisibility: .visible, presenting: pending) { copy in
            Button("Restore") { restore(copy, replace: false) }
        }
        .confirmationDialog("Add one copy of each of these \(pluralize(missingCached.count, "print")) to a new folder?",
                            isPresented: $confirmCached, titleVisibility: .visible) {
            Button("Add \(pluralize(missingCached.count, "card"))") { addCached() }
        }
    }

    /// Prints from the image cache that no stack in the app matches.
    private var missingCached: [DataRecovery.CachedPrint] {
        guard !cached.isEmpty else { return [] }
        let have = Set(items.map { DataRecovery.printKey($0.cardName, $0.setCode, $0.rarity, $0.printing, $0.language) })
        return cached.filter { !have.contains($0.key) }
    }

    private func addCached() {
        error = nil
        do {
            summary = try DataRecovery.addCachedPrints(missingCached, index: db.index, into: context)
        } catch let e {
            error = "Couldn't add: \(e.localizedDescription)"
        }
    }

    private func title(for copy: DataRecovery.Found) -> String {
        switch copy.kind {
        case .otherFolder: return "Another data folder"
        case .currentFolder: return "This app's database file"
        case .backup: return "Automatic backup"
        }
    }

    @ViewBuilder
    private func foundRow(_ copy: DataRecovery.Found, index: Int) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let e = copy.error {
                Text("Found, but it can't be opened: \(e)").foregroundStyle(Theme.red)
            } else {
                Text("\(pluralize(copy.cards, "card")) (\(pluralize(copy.stacks, "stack")))")
                    .font(.headline)
                    .accessibilityIdentifier("recovery.cards.\(index)")
                Text(details(copy)).font(.subheadline).foregroundStyle(.secondary)
                if !copy.names.isEmpty {
                    Text(copy.names.joined(separator: ", ")).font(.caption).foregroundStyle(.secondary).lineLimit(3)
                }
            }
            if let date = copy.modified {
                Text("Last changed \(date.formatted(date: .abbreviated, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Text(copy.shortPath).font(.caption2.monospaced()).foregroundStyle(.tertiary).lineLimit(2)
        }
        .padding(.vertical, 2)
    }

    private func details(_ copy: DataRecovery.Found) -> String {
        var parts = [pluralize(copy.folders, "folder"), pluralize(copy.decks, "deck")]
        if copy.wishlist > 0 { parts.append("\(copy.wishlist) on the wishlist") }
        if copy.sales > 0 { parts.append(pluralize(copy.sales, "sale")) }
        return parts.joined(separator: " · ")
    }

    private func scan() async {
        scanning = true
        error = nil
        try? context.save()
        let store = context.container.configurations.first?.url
        storeInfo = DataRecovery.describeStore(store)
        found = await DataRecovery.scan(currentStore: store, currentStacks: items.count, currentCards: currentCards)
        cached = await DataRecovery.cachedPrints()
        scanning = false
        scanned = true
    }

    private func restore(_ copy: DataRecovery.Found, replace: Bool) {
        error = nil
        do {
            // Keep what the app has now before it is replaced.
            if replace { try? AutoBackup.run(context: context, index: db.index, force: true) }
            summary = try DataRecovery.restore(copy, replace: replace, into: context)
            found.removeAll { $0.id == copy.id }
        } catch let e {
            error = "Couldn't restore: \(e.localizedDescription)"
        }
        pending = nil
    }
}
