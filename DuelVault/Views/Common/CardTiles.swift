import SwiftUI

/// Card image with quantity (bottom-left) and price (bottom-right), as in the reference app.
struct CardTile: View {
    let cardId: Int
    var quantity: Int? = nil
    var priceText: String? = nil
    var dimmed: Bool = false
    var anyPrint: Bool = false
    var selected: Bool? = nil
    /// The exact print, to show its own scan (foil, set) instead of the generic image.
    var spec: PrintSpec? = nil

    var body: some View {
        ZStack(alignment: .bottom) {
            PrintCardArt(cardId: cardId, spec: spec)
                .opacity(dimmed ? 0.35 : 1)
            HStack(spacing: 4) {
                if let quantity { Badge(text: "\(quantity)") }
                if anyPrint { Badge(text: "ANY", color: Theme.accent.opacity(0.85)) }
                Spacer(minLength: 0)
                if let priceText { Badge(text: priceText) }
            }
            .padding(4)
        }
        .overlay(alignment: .topTrailing) {
            if let selected {
                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(selected ? Theme.accent : .white)
                    .background(Circle().fill(.black.opacity(0.4)))
                    .padding(6)
            }
        }
    }
}

/// Folder / deck card with cropped artwork background.
struct ListCoverCard: View {
    let title: String
    let coverCardId: Int
    let count: Int
    let valueText: String
    var deltaText: String? = nil
    var deltaPositive: Bool = true
    var completion: (owned: Int, needed: Int)? = nil
    var isDeck: Bool = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack(alignment: .topLeading) {
                GeometryReader { geo in
                    CardImage(cardId: coverCardId, kind: .cropped, contentMode: .fill)
                        .frame(width: geo.size.width, height: geo.size.height)
                        .clipped()
                        .overlay(
                            LinearGradient(colors: [.black.opacity(0.85), .black.opacity(0.35)],
                                           startPoint: .leading, endPoint: .trailing)
                        )
                        // The filled art is wider than the card; without this its invisible
                        // overflow catches taps meant for the neighbouring card.
                        .allowsHitTesting(false)
                }
                .clipped()
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(title)
                            .font(.headline)
                            .lineLimit(1)
                        Spacer()
                        HStack(spacing: 3) {
                            Text("\(count)")
                            Image(systemName: isDeck ? "rectangle.stack.fill" : "rectangle.portrait.fill")
                        }
                        .font(.caption)
                        .foregroundStyle(.white.opacity(0.85))
                        .modifier(ReadableOnArt())
                    }
                    Spacer(minLength: 0)
                    Text("CURRENT")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(Theme.secondaryText)
                    HStack(alignment: .firstTextBaseline) {
                        Text(valueText)
                            .font(.title3.weight(.semibold))
                        Spacer()
                        if let deltaText {
                            Text(deltaText)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(deltaPositive ? Theme.green : Theme.red)
                                .modifier(ReadableOnArt())
                        }
                    }
                }
                .padding(14)
            }
            .frame(height: 118)

            if let completion {
                HStack {
                    let pct = completion.needed == 0 ? 0 : Int(Double(completion.owned) / Double(completion.needed) * 100)
                    Text("\(completion.owned)/\(completion.needed) (\(pct)%)")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(pct >= 100 ? Theme.green : Theme.gold)
                    Spacer()
                    ProgressView(value: Double(min(completion.owned, completion.needed)), total: Double(max(completion.needed, 1)))
                        .tint(pct >= 100 ? Theme.green : Theme.gold)
                        .frame(width: 110)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(Theme.surface)
            }
        }
        .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.stroke))
        .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
    }
}

/// Small dark pill so text stays readable on light card art.
private struct ReadableOnArt: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(.horizontal, 7)
            .padding(.vertical, 3)
            .background(Capsule().fill(.black.opacity(0.6)))
    }
}

/// Row used in list layouts.
struct CardRow: View {
    let cardId: Int
    let name: String
    let subtitle: String
    var quantity: Int? = nil
    var trailing: String? = nil
    var trailingColor: Color = .white
    var spec: PrintSpec? = nil

    var body: some View {
        HStack(spacing: 12) {
            PrintCardArt(cardId: cardId, spec: spec)
                .frame(width: 44)
            VStack(alignment: .leading, spacing: 3) {
                Text(name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            VStack(alignment: .trailing, spacing: 3) {
                if let trailing {
                    Text(trailing)
                        .font(.subheadline.monospacedDigit())
                        .foregroundStyle(trailingColor)
                }
                if let quantity {
                    Text("×\(quantity)")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(Theme.secondaryText)
                }
            }
        }
        .contentShape(Rectangle())
    }
}
