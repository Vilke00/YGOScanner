import SwiftUI
import UIKit

enum Theme {
    static let background = Color(red: 0.055, green: 0.055, blue: 0.065)
    static let surface = Color(white: 0.12)
    static let surfaceHigh = Color(white: 0.17)
    static let stroke = Color.white.opacity(0.08)
    static let gold = Color(red: 0.86, green: 0.66, blue: 0.27)
    static let accent = Color(red: 0.27, green: 0.5, blue: 1.0)
    static let green = Color(red: 0.33, green: 0.8, blue: 0.45)
    static let red = Color(red: 0.95, green: 0.42, blue: 0.33)
    static let orange = Color(red: 1.0, green: 0.62, blue: 0.25)
    static let secondaryText = Color.white.opacity(0.55)

    static let goldGradient = LinearGradient(
        colors: [Color(red: 0.45, green: 0.33, blue: 0.12), Color(red: 0.2, green: 0.16, blue: 0.08)],
        startPoint: .leading, endPoint: .trailing)
}

/// Reads the global frame of a view.
struct FrameReader: ViewModifier {
    let onChange: (CGRect) -> Void

    func body(content: Content) -> some View {
        content.background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { onChange(proxy.frame(in: .global)) }
                    .onChange(of: proxy.frame(in: .global)) { _, newValue in onChange(newValue) }
            }
        )
    }
}

extension View {
    func readGlobalFrame(_ onChange: @escaping (CGRect) -> Void) -> some View {
        modifier(FrameReader(onChange: onChange))
    }

    func cardSurface(cornerRadius: CGFloat = 16) -> some View {
        background(Theme.surface, in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}

/// Pill-shaped segmented control like the reference app (ALL / FOLDERS / DECKS).
struct PillPicker<T: Hashable & Identifiable>: View {
    let options: [T]
    @Binding var selection: T
    let title: (T) -> String

    var body: some View {
        HStack(spacing: 4) {
            ForEach(options) { option in
                Button {
                    withAnimation(.snappy(duration: 0.2)) { selection = option }
                } label: {
                    Text(title(option))
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .foregroundStyle(selection == option ? Color.white : Theme.secondaryText)
                        .background(
                            Capsule().fill(selection == option ? Theme.surfaceHigh : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("segment.\(title(option))")
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.surface))
    }
}

struct EmptyStateView: View {
    let icon: String
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: icon)
                .font(.system(size: 44))
                .foregroundStyle(Theme.secondaryText)
            Text(title)
                .font(.title3.bold())
            Text(message)
                .font(.subheadline)
                .foregroundStyle(Theme.secondaryText)
                .multilineTextAlignment(.center)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(.borderedProminent)
                    .tint(.white)
                    .foregroundStyle(.black)
                    .padding(.top, 4)
            }
        }
        .padding(32)
        .frame(maxWidth: .infinity)
    }
}

struct Badge: View {
    let text: String
    var color: Color = .black.opacity(0.75)
    var foreground: Color = .white

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .foregroundStyle(foreground)
            .background(color, in: RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}

struct DatabaseStatusBanner: View {
    @Environment(CardDatabase.self) private var db

    var body: some View {
        if db.isLoading || db.errorText != nil {
            HStack(spacing: 10) {
                if db.isLoading { ProgressView().tint(.white) }
                else { Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Theme.orange) }
                Text(db.errorText ?? db.statusText)
                    .font(.footnote)
                    .foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                if db.errorText != nil {
                    Button("Retry") { Task { await db.refresh() } }
                        .font(.footnote.bold())
                }
            }
            .padding(12)
            .cardSurface(cornerRadius: 12)
            .padding(.horizontal)
        }
    }
}

/// Small helper so ShareLink / exporters can hand over text files.
struct ExportFile: Identifiable {
    let id = UUID()
    let url: URL

    static func write(_ text: String, name: String) -> ExportFile? {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
        do {
            try text.data(using: .utf8)?.write(to: url, options: .atomic)
            return ExportFile(url: url)
        } catch {
            return nil
        }
    }
}

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController, context: Context) {}
}

/// "1 card", "2 cards".
func pluralize(_ count: Int, _ singular: String, _ plural: String? = nil) -> String {
    "\(count) \(count == 1 ? singular : (plural ?? singular + "s"))"
}

/// Sheet for naming a deck or folder: a full-width, multi-line field instead of the tiny alert one.
struct NameEditorSheet: View {
    let title: String
    let initialName: String
    var actionTitle: String = "Save"
    let onSave: (String) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $name, axis: .vertical)
                        .font(.title3)
                        .lineLimit(1...4)
                        .padding(.vertical, 6)
                        .focused($focused)
                        .submitLabel(.done)
                        .onChange(of: name) { _, v in
                            // Return in a multi-line field means "done", not a new line.
                            if v.contains("\n") {
                                name = v.replacingOccurrences(of: "\n", with: "")
                                save()
                            }
                        }
                        .accessibilityIdentifier("nameEditor.field")
                }
            }
            .navigationTitle(title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(actionTitle) { save() }
                        .disabled(trimmed.isEmpty)
                        .accessibilityIdentifier("nameEditor.save")
                }
            }
            .onAppear {
                name = initialName
                focused = true
            }
        }
        .presentationDetents([.medium])
    }

    private func save() {
        guard !trimmed.isEmpty else { return }
        onSave(trimmed)
        dismiss()
    }
}
