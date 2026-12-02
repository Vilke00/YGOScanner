import SwiftUI
import SwiftData
import UIKit

/// Text handed to the share sheet (Messages, WhatsApp, Mail…).
struct ShareText: Identifiable {
    let id = UUID()
    let text: String
}

struct WishlistView: View {
    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @Query(sort: \WishlistItem.dateAdded, order: .reverse) private var wishlist: [WishlistItem]
    @Query private var items: [CollectionItem]

    @State private var gotIt: WishlistItem?
    @State private var editing: WishlistItem?
    @State private var showAdd = false
    @State private var shareText: ShareText?
    @State private var shareFile: ExportFile?
    @State private var toast: String?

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
                                Text(pluralize(wishlist.reduce(0) { $0 + $1.quantity }, "card"))
                                    .font(.headline)
                                    .accessibilityIdentifier("wishlist.count")
                                Text("about \(Money.format(total, priceSource)) on \(priceSource.label)")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            exportMenu
                        }
                    } footer: {
                        Text("Tap a card to pick the set you want, change the quantity or add a note. The order list includes the sets.")
                    }
                    Section {
                        ForEach(wishlist) { w in
                            row(w, owned: ownership.owned(w.nameKey))
                        }
                    } footer: {
                        Text("Tap the heart to remove (one copy or all). Swipe left for “Got it” (adds the card to your collection).")
                    }
                    let fulfilled = wishlist.filter { ownership.owned($0.nameKey) >= $0.quantity }
                    if !fulfilled.isEmpty {
                        Section {
                            Button("Remove \(fulfilled.count) \(fulfilled.count == 1 ? "card" : "cards") you now own") {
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
                        .accessibilityIdentifier("wishlist.add")
                }
            }
            .overlay(alignment: .bottom) { ToastView(text: toast) }
            .appDestinations()
            .sheet(item: $editing) { w in WishlistItemSheet(item: w) }
            .sheet(item: $shareText) { ActivityView(items: [$0.text]) }
            .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
            .sheet(item: $gotIt) { w in
                if let c = card(for: w) {
                    NavigationStack {
                        AddToCollectionSheet(card: c, initialSetCode: w.setCode.isEmpty ? "" : w.setCode + "|" + w.rarity,
                                             initialQuantity: w.quantity) { added in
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

    private func row(_ w: WishlistItem, owned: Int) -> some View {
        let c = card(for: w)
        return HStack {
            Button { editing = w } label: {
                CardRow(cardId: c?.id ?? w.cardId, name: w.cardName,
                        subtitle: subtitle(w, owned: owned),
                        quantity: w.quantity,
                        trailing: Money.format(Pricing.price(card: c, setCode: w.setCode, rarity: w.rarity, source: priceSource), priceSource))
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.white)
            .accessibilityIdentifier("wishlist.row.\(w.cardName)")
            removeControl(w)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) { remove(w) } label: { Label("Remove", systemImage: "trash") }
            Button { gotIt = w } label: { Label("Got it", systemImage: "checkmark") }
                .tint(Theme.green)
        }
        .swipeActions(edge: .leading) {
            Button { w.quantity += 1; try? context.save() } label: { Label("+1", systemImage: "plus") }
                .tint(Theme.accent)
            if w.quantity > 1 {
                Button { removeOne(w) } label: { Label("-1", systemImage: "minus") }
            }
        }
        .contextMenu {
            Button { editing = w } label: { Label("Edit (set, quantity, note)", systemImage: "pencil") }
            if w.quantity > 1 {
                Button { removeOne(w) } label: { Label("Remove 1 copy", systemImage: "minus.circle") }
            }
            Button(role: .destructive) { remove(w) } label: { Label("Remove from wishlist", systemImage: "heart.slash") }
        }
    }

    /// One tap removes a single card; with several copies a menu asks how many.
    @ViewBuilder
    private func removeControl(_ w: WishlistItem) -> some View {
        let heart = Image(systemName: "heart.fill")
            .foregroundStyle(Theme.red)
            .padding(.leading, 6)
            .padding(.vertical, 8)
        if w.quantity > 1 {
            Menu {
                Button { removeOne(w) } label: { Label("Remove 1 copy (\(w.quantity - 1) left)", systemImage: "minus.circle") }
                Button(role: .destructive) { remove(w) } label: { Label("Remove all \(w.quantity)", systemImage: "heart.slash") }
            } label: { heart }
            .buttonStyle(.borderless)
            .accessibilityIdentifier("wishlist.remove.\(w.cardName)")
        } else {
            Button { remove(w) } label: { heart }
                .buttonStyle(.borderless)
                .accessibilityIdentifier("wishlist.remove.\(w.cardName)")
        }
    }

    private var exportMenu: some View {
        Menu {
            Button { shareText = ShareText(text: OrderExport.text(orderLines, title: "Card order", source: priceSource)) } label: {
                Label("Share order list (with sets)", systemImage: "paperplane")
            }
            Button {
                shareFile = ExportFile.write(OrderExport.csv(orderLines, source: priceSource), name: "Wishlist-order.csv")
            } label: { Label("Export CSV (with sets)", systemImage: "tablecells") }
            Button {
                UIPasteboard.general.string = OrderExport.text(orderLines, title: "Card order", source: priceSource)
                show("Order list copied")
            } label: { Label("Copy order list", systemImage: "doc.on.doc") }
            Button {
                UIPasteboard.general.string = OrderExport.namesOnly(orderLines)
                show("Names copied")
            } label: { Label("Copy names only (Cardmarket / TCGplayer)", systemImage: "list.bullet") }
        } label: {
            Label("Export", systemImage: "square.and.arrow.up")
                .font(.subheadline.weight(.semibold))
        }
        .buttonStyle(.bordered)
        .accessibilityIdentifier("wishlist.export")
    }

    private var orderLines: [OrderLine] {
        OrderExport.lines(from: wishlist, index: db.index, source: priceSource)
    }

    private func removeOne(_ w: WishlistItem) {
        if w.quantity > 1 {
            w.quantity -= 1
        } else {
            context.delete(w)
        }
        try? context.save()
    }

    private func remove(_ w: WishlistItem) {
        withAnimation { context.delete(w) }
        try? context.save()
    }

    private func card(for w: WishlistItem) -> CardInfo? {
        db.index.card(id: w.cardId) ?? db.index.card(named: w.cardName)
    }

    private func subtitle(_ w: WishlistItem, owned: Int) -> String {
        var parts: [String] = []
        parts.append(w.setCode.isEmpty ? "Any print" : (w.rarity.isEmpty ? w.setCode : "\(w.setCode) · \(w.rarity)"))
        if owned > 0 { parts.append("you own \(owned)") }
        if !w.sourceDeck.isEmpty { parts.append("for \(w.sourceDeck)") }
        return parts.joined(separator: " · ")
    }

    private func show(_ text: String) {
        withAnimation { toast = text }
        Task {
            try? await Task.sleep(nanoseconds: 1_600_000_000)
            withAnimation { toast = nil }
        }
    }
}

/// Edit one wishlist card: which set you want, how many, a note for whoever orders it.
struct WishlistItemSheet: View {
    @Bindable var item: WishlistItem

    @Environment(CardDatabase.self) private var db
    @Environment(\.modelContext) private var context
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket

    var body: some View {
        let card = db.index.card(id: item.cardId) ?? db.index.card(named: item.cardName)
        NavigationStack {
            Form {
                Section {
                    HStack(alignment: .top, spacing: 14) {
                        CardArt(cardId: card?.id ?? item.cardId, kind: .full)
                            .frame(width: 90)
                        VStack(alignment: .leading, spacing: 6) {
                            Text(item.cardName).font(.headline)
                            Text(item.setCode.isEmpty ? "Any print" : "\(item.setCode) · \(item.rarity)")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text("~" + Money.format(Pricing.price(card: card, setCode: item.setCode, rarity: item.rarity, source: priceSource), priceSource) + " each")
                                .font(.subheadline)
                            if !item.sourceDeck.isEmpty {
                                Label(item.sourceDeck, systemImage: "rectangle.stack")
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            if let card {
                                NavigationLink(value: CardRoute(cardId: card.id)) {
                                    Text("Card details").font(.caption.bold())
                                }
                            }
                        }
                    }
                }
                Section("Copies") {
                    Stepper("Quantity: \(item.quantity)", value: $item.quantity, in: 1...99)
                        .accessibilityIdentifier("wishlistItem.quantity")
                }
                if let card {
                    Section {
                        PrintPicker(card: card, setCode: $item.setCode, rarity: $item.rarity, setName: $item.setName)
                    } header: {
                        Text("Set you want")
                    } footer: {
                        Text("“Any print” means the cheapest copy is fine. The chosen set is included when you share or export the order.")
                    }
                }
                Section("Note for the order") {
                    TextField("e.g. Near Mint only, English", text: $item.note, axis: .vertical)
                        .accessibilityIdentifier("wishlistItem.note")
                }
                Section {
                    Button(role: .destructive) {
                        let target = item
                        let ctx = context
                        dismiss()
                        Task { @MainActor in
                            try? await Task.sleep(nanoseconds: 400_000_000)
                            ctx.delete(target)
                            try? ctx.save()
                        }
                    } label: { Label("Remove from wishlist", systemImage: "heart.slash") }
                        .accessibilityIdentifier("wishlistItem.remove")
                }
            }
            .navigationTitle("Wishlist card")
            .navigationBarTitleDisplayMode(.inline)
            .appDestinations()
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { try? context.save(); dismiss() }
                        .accessibilityIdentifier("wishlistItem.done")
                }
            }
        }
    }
}

/// Small capsule message at the bottom of a screen.
struct ToastView: View {
    let text: String?

    var body: some View {
        if let text {
            Text(text)
                .font(.subheadline.weight(.semibold))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Capsule().fill(Theme.surfaceHigh))
                .padding(.bottom, 20)
                .transition(.opacity)
                .accessibilityIdentifier("toast")
        }
    }
}
