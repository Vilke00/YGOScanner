import SwiftUI
import SwiftData

/// Sell copies of a stack: records the sale and takes the cards out of the collection.
struct SellSheet: View {
    let item: CollectionItem
    /// Called with the recorded sale; the caller removes the cards.
    let onSold: (_ quantity: Int, _ pricePerCard: Double, _ buyer: String, _ date: Date) -> Void

    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket

    @State private var quantity = 1
    @State private var priceText = ""
    @State private var buyer = ""
    @State private var date = Date()

    private var price: Double? { Double(priceText.replacingOccurrences(of: ",", with: ".")) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 12) {
                        CardArt(cardId: item.cardId).frame(width: 54)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(item.cardName).font(.headline)
                            Text(item.isAnyPrint ? "Any print" : "\(item.setCode) · \(item.rarity)")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                            Text("You have \(item.quantity) · now \(Money.format(Pricing.price(for: item, index: db.index, source: priceSource), priceSource))")
                                .font(.caption)
                                .foregroundStyle(Theme.secondaryText)
                        }
                    }
                }
                Section {
                    Stepper("Sell: \(quantity)", value: $quantity, in: 1...max(1, item.quantity))
                        .accessibilityIdentifier("sell.quantity")
                    HStack {
                        Text("Price per card")
                        Spacer()
                        Text(priceSource.currencySymbol).foregroundStyle(Theme.secondaryText)
                        TextField("0.00", text: $priceText)
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(width: 90)
                            .accessibilityIdentifier("sell.price")
                    }
                    TextField("Buyer / note (optional)", text: $buyer)
                    DatePicker("Date", selection: $date, displayedComponents: .date)
                } footer: {
                    if let price {
                        let total = price * Double(quantity)
                        if let paid = item.paidPrice(in: priceSource) {
                            Text("Total \(Money.format(total, priceSource)) · profit \(Money.format(total - paid * Double(quantity), priceSource)) vs. what you paid")
                        } else {
                            Text("Total \(Money.format(total, priceSource))")
                        }
                    }
                }
            }
            .navigationTitle("Sell")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
            .safeAreaInset(edge: .bottom) {
                Button {
                    onSold(quantity, price ?? 0, buyer.trimmingCharacters(in: .whitespaces), date)
                    dismiss()
                } label: {
                    Text(quantity == item.quantity ? "Sell all \(quantity)" : "Sell \(quantity) of \(item.quantity)")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding()
                        .background(Capsule().fill(.white))
                        .foregroundStyle(.black)
                }
                .padding()
                .accessibilityIdentifier("sell.confirm")
            }
            .onAppear {
                quantity = 1
                let p = Pricing.price(for: item, index: db.index, source: priceSource)
                priceText = p.map { String(format: "%.2f", $0) } ?? ""
            }
        }
        .presentationDetents([.large])
    }
}

/// History of sold cards with totals.
struct SalesView: View {
    @Environment(\.modelContext) private var context
    @Environment(CardDatabase.self) private var db
    @Query(sort: \SaleRecord.date, order: .reverse) private var sales: [SaleRecord]
    @Query private var items: [CollectionItem]
    @State private var shareFile: ExportFile?

    var body: some View {
        List {
            if sales.isEmpty {
                EmptyStateView(icon: "banknote", title: "No sales yet",
                               message: "Open a card in your collection and tap “Sell…”. Sold cards leave the collection and show up here.")
                    .listRowBackground(Color.clear)
            } else {
                Section {
                    ForEach(totalsByCurrency, id: \.currency) { t in
                        VStack(alignment: .leading, spacing: 2) {
                            Text("\(pluralize(t.cards, "card")) sold · \(format(t.revenue, t.currency))")
                                .font(.headline)
                                .accessibilityIdentifier("sales.total")
                            if let profit = t.profit {
                                Text("Profit vs. paid: \(profit >= 0 ? "+" : "-")\(format(abs(profit), t.currency))")
                                    .font(.caption)
                                    .foregroundStyle(profit >= 0 ? Theme.green : Theme.red)
                            }
                        }
                    }
                }
                Section {
                    ForEach(sales) { s in
                        CardRow(cardId: s.cardId, name: s.cardName,
                                subtitle: subtitle(s), quantity: s.quantity,
                                trailing: format(s.total, s.currency))
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) { context.delete(s); try? context.save() } label: {
                                    Label("Delete", systemImage: "trash")
                                }
                                Button { undo(s) } label: { Label("Undo sale", systemImage: "arrow.uturn.backward") }
                                    .tint(Theme.orange)
                            }
                    }
                } footer: {
                    Text("Swipe left on a sale to undo it (the cards go back into your collection) or delete the record.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.background)
        .navigationTitle("Sales")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { shareFile = ExportFile.write(csv, name: "DuelVault-sales.csv") } label: {
                    Image(systemName: "square.and.arrow.up")
                }
                .disabled(sales.isEmpty)
            }
        }
        .sheet(item: $shareFile) { ActivityView(items: [$0.url]) }
    }

    private struct Totals {
        let currency: String
        let cards: Int
        let revenue: Double
        let profit: Double?
    }

    private var totalsByCurrency: [Totals] {
        Dictionary(grouping: sales, by: { $0.currency }).map { currency, list in
            let profits = list.compactMap { $0.profit }
            return Totals(currency: currency, cards: list.reduce(0) { $0 + $1.quantity },
                          revenue: list.reduce(0) { $0 + $1.total },
                          profit: profits.isEmpty ? nil : profits.reduce(0, +))
        }
        .sorted { $0.currency < $1.currency }
    }

    private func format(_ value: Double, _ currency: String) -> String {
        Money.format(value, currency == "$" ? .tcgplayer : .cardmarket)
    }

    private func subtitle(_ s: SaleRecord) -> String {
        var parts = [s.date.formatted(date: .abbreviated, time: .omitted)]
        parts.append(s.setCode.isEmpty ? "Any print" : s.setCode)
        parts.append("\(format(s.pricePerCard, s.currency)) each")
        if !s.buyer.isEmpty { parts.append(s.buyer) }
        return parts.joined(separator: " · ")
    }

    /// Puts the sold copies back into the collection (loose) and removes the record.
    private func undo(_ s: SaleRecord) {
        let draft = ItemDraft(cardId: s.cardId, cardName: s.cardName, setCode: s.setCode, setName: s.setName,
                              rarity: s.rarity, condition: s.condition, printing: s.printing, language: s.language,
                              quantity: s.quantity, pricePaid: s.paidPerCard, dateBought: nil,
                              paidCurrency: s.currency)
        CollectionActions.add(draft, folder: nil, deck: nil, existing: items, context: context)
        context.delete(s)
        try? context.save()
    }

    private var csv: String {
        let df = DateFormatter()
        df.locale = Locale(identifier: "en_US_POSIX")
        df.dateFormat = "yyyy-MM-dd"
        var rows = [["Date", "Quantity", "Card Name", "Set Code", "Rarity", "Condition", "Price Each", "Currency", "Paid Each", "Buyer"]
            .map(SortedCSV.escape).joined(separator: ",")]
        for s in sales {
            rows.append([
                df.string(from: s.date), String(s.quantity), s.cardName, s.setCode, s.rarity, s.condition,
                String(format: "%.2f", s.pricePerCard), s.currency,
                s.paidPerCard.map { String(format: "%.2f", $0) } ?? "", s.buyer
            ].map(SortedCSV.escape).joined(separator: ","))
        }
        return rows.joined(separator: "\n") + "\n"
    }
}
