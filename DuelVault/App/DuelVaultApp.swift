import SwiftUI
import UIKit
import SwiftData

@main
struct DuelVaultApp: App {
    @State private var database = CardDatabase.shared

    init() {
        UITestSupport.prepareLaunch()
    }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(database)
                .preferredColorScheme(.dark)
        }
        .modelContainer(for: DataRecovery.modelTypes, inMemory: UITestSupport.isActive) { result in
            if case .failure(let error) = result {
                StoreHealth.openError = error.localizedDescription
            }
        }
    }
}

enum AppTab: Hashable {
    case home, collection, scan, search, wishlist
}

struct RootView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.scenePhase) private var scenePhase
    @State private var tab: AppTab = .home

    var body: some View {
        TabView(selection: $tab) {
            HomeView(tab: $tab)
                .tabItem { Label("Home", systemImage: "house.fill") }
                .tag(AppTab.home)
            CollectionView(tab: $tab)
                .tabItem { Label("Collection", systemImage: "folder.fill") }
                .tag(AppTab.collection)
            ScannerView()
                .tabItem { Label("Scan", systemImage: "eye") }
                .tag(AppTab.scan)
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
                .tag(AppTab.search)
            WishlistView()
                .tabItem { Label("Wishlist", systemImage: "heart.fill") }
                .tag(AppTab.wishlist)
        }
        .tint(.white)
        // Dragging any list or form down hides the keyboard; tapping outside a field does too.
        .scrollDismissesKeyboard(.interactively)
        .onAppear { KeyboardDismisser.shared.installOnAllWindows() }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            KeyboardDismisser.shared.installOnAllWindows()
        }
        .task { await db.bootstrap() }
        .onChange(of: db.index.builtAt) { _, _ in relink() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { AutoBackup.runOnLeave(context: context, index: db.index) }
        }
    }

    private func relink() {
        let items = (try? context.fetch(FetchDescriptor<CollectionItem>())) ?? []
        let entries = (try? context.fetch(FetchDescriptor<DeckEntry>())) ?? []
        let wishlist = (try? context.fetch(FetchDescriptor<WishlistItem>())) ?? []
        CollectionActions.relink(items: items, entries: entries, wishlist: wishlist, index: db.index)
        try? context.save()
        UITestSupport.seedIfNeeded(index: db.index, context: context)
    }
}

// MARK: - Navigation

struct CardRoute: Hashable {
    let cardId: Int
}

extension View {
    /// Destinations shared by every tab's NavigationStack.
    func appDestinations() -> some View {
        self
            .navigationDestination(for: CardRoute.self) { route in
                CardDetailView(cardId: route.cardId)
            }
            .navigationDestination(for: Folder.self) { folder in
                FolderDetailView(folder: folder)
            }
            .navigationDestination(for: Deck.self) { deck in
                DeckDetailView(deck: deck)
            }
    }
}
