import SwiftUI
import SwiftData
import UIKit

struct WishlistView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query(sort: \WishlistItem.dateAdded, order: .reverse) private var wishlist: [WishlistItem]
    @Query private var items: [CollectionItem]

    @State private var gotIt: WishlistItem?
    @State private var showAdd = false
    @State private var copied = false

    var body: some View {
        NavigationStack {
            let ownership = OwnershipIndex(items: items)
            let total = wishlist.reduce(0.0) { sum, w in
                sum + (Pricing.price(card: card(for: w), setCode: w.setCode, rarity: w.rarity, source: priceSource) ?? 0) * Double(w.quantity)
            }
            List {
                if wishlist.isEmpty {
                    EmptyStateView(icon: "heart", title: "Wishlist is empty",
                                   message: "Open a deck and tap “Missing → Wishlist”, or tap the heart on any card.")
                        .listRowBackground(Color.clear)
                } else {
                    Section {
                        HStack {
                            VStack(alignment: .leading) {
                                Text("\(wishlist.reduce(0) { $0 + $1.quantity }) cards")
                                    .font(.headline)
                                Text("about \(Money.format(total, priceSource)) on \(priceSource.label)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            Button(copied ? "Copied" : "Copy list") {
                                UIPasteboard.general.string = wishlist.map { "\($0.quantity) \($0.cardName)" }.joined(separator: "\n")
                                copied = true
                            }
                            .buttonStyle(.bordered)
                        }
                    } footer: {
                        Text("The copied list (“1 Card Name” per line) can be pasted into Cardmarket Wants or TCGplayer Mass Entry.")
                    }
                    Section {
                        ForEach(wishlist) { w in
                            let owned = ownership.owned(w.nameKey)
                            let c = card(for: w)
                            HStack {
                                NavigationLink(value: CardRoute(cardId: c?.id ?? w.cardId)) {
                                    CardRow(cardId: c?.id ?? w.cardId, name: w.cardName,
                                            subtitle: subtitle(w, owned: owned),
                                            quantity: w.quantity,
                                            trailing: Money.format(Pricing.price(card: c, setCode: w.setCode, rarity: w.rarity, source: priceSource), priceSource))
                                }
                                Button {
                                    withAnimation { context.delete(w) }
                                    try? context.save()
                                } label: {
                                    Image(systemName: "heart.fill")
                                        .foregroundStyle(Theme.red)
                                        .padding(.leading, 6)
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("Remove from wishlist")
                            }
                            .contextMenu {
                                Button(role: .destructive) { context.delete(w); try? context.save() } label: { Label("Remove from wishlist", systemImage: "heart.slash") }
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { context.delete(w); try? context.save() } label: { Label("Remove", systemImage: "trash") }
                                Button { gotIt = w } label: { Label("Got it", systemImage: "checkmark") }
                                    .tint(Theme.green)
                            }
                            .swipeActions(edge: .leading) {
                                Button { w.quantity += 1; try? context.save() } label: { Label("+1", systemImage: "plus") }
                                    .tint(Theme.accent)
                                if w.quantity > 1 {
                                    Button { w.quantity -= 1; try? context.save() } label: { Label("-1", systemImage: "minus") }
                                }
                            }
                        }
                    } footer: {
                        Text("Tap the heart to remove a card. Swipe left for “Got it” (adds the card to your collection).")
                    }
                    let fulfilled = wishlist.filter { ownership.owned($0.nameKey) >= $0.quantity }
                    if !fulfilled.isEmpty {
                        Section {
                            Button("Remove \(fulfilled.count) cards you now own") {
                                for w in fulfilled { context.delete(w) }
                                try? context.save()
                            }
                        }
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .background(Theme.background)
            .navigationTitle("Wishlist")
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAdd = true } label: { Image(systemName: "plus") }
                }
            }
            .appDestinations()
            .sheet(item: $gotIt) { w in
                if let c = card(for: w) {
                    NavigationStack {
                        AddToCollectionSheet(card: c, initialQuantity: w.quantity) { added in
                            if added >= w.quantity {
                                context.delete(w)
                            } else {
                                w.quantity -= added
                            }
                            try? context.save()
                        }
                    }
                }
            }
            .sheet(isPresented: $showAdd) {
                CardSearchPicker(title: "Add to wishlist") { c in
                    CollectionActions.addToWishlist(cardId: c.id, name: c.name, quantity: 1, mode: .increment,
                                                    existing: wishlist, context: context)
                    try? context.save()
                }
            }
        }
    }

    private func card(for w: WishlistItem) -> CardInfo? {
        db.index.card(id: w.cardId) ?? db.index.card(named: w.cardName)
    }

    private func subtitle(_ w: WishlistItem, owned: Int) -> String {
        var parts: [String] = []
        if owned > 0 { parts.append("You own \(owned)") }
        if !w.sourceDeck.isEmpty { parts.append("for \(w.sourceDeck)") }
        if !w.setCode.isEmpty { parts.append(w.setCode) }
        return parts.isEmpty ? "Any print" : parts.joined(separator: " · ")
    }
}
