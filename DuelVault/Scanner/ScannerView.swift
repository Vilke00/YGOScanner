import SwiftUI
import PhotosUI
import UIKit

struct ScannerView: View {
    @StateObject private var model = ScannerModel()

    var body: some View {
        ScannerContent(model: model, camera: model.camera)
    }
}

private struct ScannerContent: View {
    @ObservedObject var model: ScannerModel
    @ObservedObject var camera: CameraController

    @Environment(CardDatabase.self) private var db
    @AppStorage(PriceSource.storageKey) private var priceSource: PriceSource = .cardmarket
    @AppStorage("scanCondition") private var scanCondition = CardCondition.nearMint.rawValue
    @AppStorage("scanPrinting") private var scanPrinting = Printing.firstEdition.rawValue
    @AppStorage("scanLanguage") private var scanLanguage = "en"

    @State private var previewFrame: CGRect = .zero
    @State private var guideFrame: CGRect = .zero
    @State private var showTray = false
    @State private var showLockSet = false
    @State private var showDefaults = false
    @State private var showSearch = false
    @State private var showTips = false
    @State private var photoItem: PhotosPickerItem?

    var body: some View {
        ZStack {
            CameraPreview(session: camera.session)
                .ignoresSafeArea()
                .readGlobalFrame { previewFrame = $0; pushGeometry() }

            GeometryReader { geo in
                let guide = guideRect(in: geo.size)
                ZStack {
                    // Dim everything outside the guide.
                    Path { p in
                        p.addRect(CGRect(x: -600, y: -600, width: geo.size.width + 1200, height: geo.size.height + 1200))
                        p.addRoundedRect(in: guide, cornerSize: CGSize(width: 16, height: 16))
                    }
                    .fill(Color.black.opacity(0.45), style: FillStyle(eoFill: true))
                    .allowsHitTesting(false)

                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white, lineWidth: 3)
                        .frame(width: guide.width, height: guide.height)
                        .readGlobalFrame { guideFrame = $0; pushGeometry() }
                        .position(x: guide.midX, y: guide.midY)
                        .allowsHitTesting(false)

                    if model.mode == .multi, let grid = model.layout.grid {
                        gridLines(guide: guide, cols: grid.cols, rows: grid.rows)
                    }
                }
            }
            .ignoresSafeArea(.keyboard)

            VStack(spacing: 0) {
                topBar
                if let name = model.readingCode, model.mode == .single {
                    readingCodeHint(name)
                }
                Spacer()
                HStack(alignment: .bottom) {
                    lastFoundView
                    Spacer()
                    sideControls
                }
                .padding(.horizontal, 14)
                bottomBar
            }

            if let pending = model.pendingConfirm {
                confirmPanel(pending)
            }
            if model.isProcessing {
                processingOverlay
            }
            if !camera.isAuthorized {
                permissionView
            }
        }
        .background(Color.black)
        .onAppear {
            model.appear(index: db.index)
        }
        .onDisappear { model.disappear() }
        .onChange(of: db.index.builtAt) { _, _ in model.updateIndex(db.index) }
        .onChange(of: model.mode) { _, _ in pushGeometry() }
        .onChange(of: model.layout) { _, _ in pushGeometry() }
        .onChange(of: photoItem) { _, item in
            guard let item else { return }
            Task {
                if let data = try? await item.loadTransferable(type: Data.self), let img = UIImage(data: data) {
                    await model.processMulti(img, useGuide: false)
                }
                photoItem = nil
            }
        }
        .sheet(isPresented: $showTray, onDismiss: { model.paused = false }) {
            ScannedTrayView(model: model)
                .onAppear { model.paused = true }
        }
        .sheet(isPresented: $showLockSet) {
            LockSetSheet(selection: $model.lockedSet)
        }
        .sheet(isPresented: $showDefaults) {
            ScanDefaultsSheet()
        }
        .sheet(isPresented: $showSearch, onDismiss: { model.paused = false }) {
            CardSearchPicker(title: "Add manually") { card in
                model.add(ScanCandidate(cardId: card.id, cardName: card.name, setCode: "", setName: "", rarity: "",
                                        rarityOptions: [], language: scanLanguage, confidence: 1, method: .manual))
            }
            .onAppear { model.paused = true }
        }
        .alert("Scanner tips", isPresented: $showTips) {
            Button("OK", role: .cancel) {}
        } message: {
            Text("• Single: hold one card inside the frame. With Bulk on, each new card is added automatically; take the card away before showing the next copy.\n• Multi: lay out up to 16 cards (e.g. 3×3) or photograph a binder page, then tap the shutter. Pick the grid that matches for best results.\n• The set code (e.g. BETB-EN009, under the picture) gives the exact print. Hold the card flat and still for a second while “Reading set code…” shows; with “Photo for set code” on, one sharp photo is taken if the video isn't clear enough. If the code can't be read the card is saved as Any print.\n• “1st Edition” / “Limited Edition” printed on the card is picked up too.\n• Avoid glare on foils; tilt the card slightly.")
        }
    }

    // MARK: Geometry

    private func guideRect(in size: CGSize) -> CGRect {
        let topReserve: CGFloat = 70
        let bottomReserve: CGFloat = 150
        let available = CGSize(width: size.width, height: max(200, size.height - topReserve - bottomReserve))
        let aspect: CGFloat
        let widthFactor: CGFloat
        switch model.mode {
        case .single:
            aspect = 59.0 / 86.0
            widthFactor = 0.64
        case .multi:
            if let g = model.layout.grid {
                aspect = (CGFloat(g.cols) * 59.0) / (CGFloat(g.rows) * 86.0)
            } else {
                aspect = 0.75
            }
            widthFactor = 0.94
        }
        var w = available.width * widthFactor
        var h = w / aspect
        if h > available.height {
            h = available.height
            w = h * aspect
        }
        return CGRect(x: (size.width - w) / 2, y: topReserve + (available.height - h) / 2, width: w, height: h)
    }

    private func pushGeometry() {
        model.updateGeometry(guide: guideFrame, preview: previewFrame)
    }

    private func gridLines(guide: CGRect, cols: Int, rows: Int) -> some View {
        Path { p in
            for c in 1..<max(cols, 1) {
                let x = guide.minX + guide.width * CGFloat(c) / CGFloat(cols)
                p.move(to: CGPoint(x: x, y: guide.minY))
                p.addLine(to: CGPoint(x: x, y: guide.maxY))
            }
            for r in 1..<max(rows, 1) {
                let y = guide.minY + guide.height * CGFloat(r) / CGFloat(rows)
                p.move(to: CGPoint(x: guide.minX, y: y))
                p.addLine(to: CGPoint(x: guide.maxX, y: y))
            }
        }
        .stroke(Color.white.opacity(0.55), style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
        .allowsHitTesting(false)
    }

    // MARK: Bars

    private var topBar: some View {
        HStack {
            PillPicker(options: ScannerModel.Mode.allCases, selection: $model.mode) { $0.rawValue }
            Spacer()
            Button { showSearch = true } label: {
                Image(systemName: "magnifyingglass")
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(.ultraThinMaterial))
            }
            Menu {
                Button { showTips = true } label: { Label("Scanner tips", systemImage: "info.circle") }
                Section("Camera zoom") {
                    ForEach(camera.zoomOptions, id: \.self) { z in
                        Button {
                            camera.setZoom(z)
                        } label: {
                            if camera.currentZoom == z {
                                Label(zoomLabel(z), systemImage: "checkmark")
                            } else {
                                Text(zoomLabel(z))
                            }
                        }
                    }
                }
                Button { camera.setTorch(!camera.torchOn) } label: {
                    Label(camera.torchOn ? "Flashlight off" : "Flashlight on", systemImage: "flashlight.on.fill")
                }
                Toggle("Vibration", isOn: $model.hapticsOn)
                Toggle("Photo for set code", isOn: $model.stillCheckOn)
            } label: {
                Image(systemName: "ellipsis")
                    .frame(width: 42, height: 42)
                    .background(Circle().fill(.ultraThinMaterial))
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 14)
        .padding(.top, 6)
    }

    private func readingCodeHint(_ name: String) -> some View {
        HStack(spacing: 8) {
            ProgressView().tint(.white).controlSize(.small)
            VStack(alignment: .leading, spacing: 1) {
                Text(name).font(.caption.weight(.semibold)).lineLimit(1)
                Text("Reading set code… hold the card still").font(.caption2).foregroundStyle(.white.opacity(0.8))
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Capsule().fill(.ultraThinMaterial))
        .padding(.top, 8)
        .accessibilityIdentifier("scanner.readingCode")
    }

    private func zoomLabel(_ z: Double) -> String {
        z < 1 ? "0.5× Ultra Wide" : (z == 1 ? "1× Main" : "\(Int(z))×")
    }

    private var sideControls: some View {
        VStack(spacing: 14) {
            sideButton(icon: "tray.and.arrow.down", title: "Scanned", badge: model.scanned.isEmpty ? nil : "\(model.scanned.reduce(0) { $0 + $1.quantity })") {
                showTray = true
            }
            sideButton(icon: model.lockedSet == nil ? "lock.open" : "lock.fill",
                       title: model.lockedSet.map { SetCode.prefix($0.code) } ?? "Lock set",
                       highlighted: model.lockedSet != nil) {
                showLockSet = true
            }
            if model.mode == .single {
                sideButton(icon: model.bulk ? "square.stack.3d.down.forward.fill" : "square.stack.3d.down.forward",
                           title: model.bulk ? "Bulk on" : "Bulk off", highlighted: model.bulk) {
                    model.bulk.toggle()
                }
            } else {
                Menu {
                    Picker("Layout", selection: $model.layout) {
                        ForEach(ScanLayout.allCases) { Text($0.rawValue).tag($0) }
                    }
                } label: {
                    sideLabel(icon: "square.grid.3x3", title: model.layout.rawValue, highlighted: true, badge: nil)
                }
            }
            sideButton(icon: camera.torchOn ? "flashlight.on.fill" : "flashlight.off.fill",
                       title: "Light", highlighted: camera.torchOn) {
                camera.setTorch(!camera.torchOn)
            }
        }
        .padding(.bottom, 10)
    }

    private func sideButton(icon: String, title: String, badge: String? = nil, highlighted: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            sideLabel(icon: icon, title: title, highlighted: highlighted, badge: badge)
        }
        .buttonStyle(.plain)
    }

    private func sideLabel(icon: String, title: String, highlighted: Bool, badge: String?) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon)
                .font(.system(size: 17, weight: .semibold))
                .frame(width: 44, height: 44)
                .background(Circle().fill(highlighted ? AnyShapeStyle(Color.white.opacity(0.9)) : AnyShapeStyle(.ultraThinMaterial)))
                .foregroundStyle(highlighted ? Color.black : Color.white)
                .overlay(alignment: .topTrailing) {
                    if let badge {
                        Text(badge)
                            .font(.caption2.bold())
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(Capsule().fill(Theme.red))
                            .offset(x: 6, y: -4)
                    }
                }
            Text(title)
                .font(.caption2)
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .lineLimit(1)
        }
        .frame(width: 64)
    }

    @ViewBuilder
    private var lastFoundView: some View {
        if let summary = model.multiSummary, model.mode == .multi {
            Button { showTray = true } label: {
                Text(summary)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.leading)
                    .padding(10)
                    .frame(maxWidth: 220, alignment: .leading)
                    .background(RoundedRectangle(cornerRadius: 12).fill(.ultraThinMaterial))
            }
            .buttonStyle(.plain)
            .padding(.bottom, 10)
        } else if let last = model.lastFound, model.mode == .single {
            HStack(alignment: .bottom, spacing: 8) {
                Button { showTray = true } label: {
                    CardTile(cardId: last.cardId, quantity: last.quantity,
                             priceText: Money.format(Pricing.price(card: db.index.card(id: last.cardId), setCode: last.setCode, rarity: last.rarity, source: priceSource), priceSource),
                             anyPrint: last.isAnyPrint)
                        .frame(width: 92)
                }
                .buttonStyle(.plain)
                VStack(alignment: .leading, spacing: 6) {
                    Text(last.cardName)
                        .font(.caption.weight(.semibold))
                        .lineLimit(2)
                    Text(last.isAnyPrint ? "Any print" : "\(last.setCode)\(last.rarity.isEmpty ? "" : " · " + last.rarity)")
                        .font(.caption2)
                        .foregroundStyle(.white.opacity(0.75))
                    HStack(spacing: 6) {
                        Button { model.incrementLast() } label: {
                            Text("+1").font(.caption.bold()).padding(.horizontal, 10).padding(.vertical, 5)
                                .background(Capsule().fill(.white)).foregroundStyle(.black)
                        }
                        Button { model.scanAgain() } label: {
                            Image(systemName: "arrow.clockwise").font(.caption.bold()).padding(6)
                                .background(Circle().fill(.ultraThinMaterial))
                        }
                    }
                }
                .frame(maxWidth: 130, alignment: .leading)
                .shadow(radius: 3)
            }
            .padding(.bottom, 10)
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 10) {
            if model.mode == .multi {
                HStack(spacing: 40) {
                    PhotosPicker(selection: $photoItem, matching: .images) {
                        Image(systemName: "photo.on.rectangle")
                            .font(.title3)
                            .frame(width: 50, height: 50)
                            .background(Circle().fill(.ultraThinMaterial))
                    }
                    Button {
                        Task { await model.captureMulti() }
                    } label: {
                        ZStack {
                            Circle().fill(.white).frame(width: 70, height: 70)
                            Circle().stroke(.white, lineWidth: 3).frame(width: 82, height: 82)
                        }
                    }
                    .disabled(model.isProcessing || !db.isReady)
                    Color.clear.frame(width: 50, height: 50)
                }
                .foregroundStyle(.white)
            }
            Button { showDefaults = true } label: {
                HStack {
                    Image(systemName: "circle.hexagongrid.fill").foregroundStyle(Theme.gold)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Yu-Gi-Oh!").font(.subheadline.weight(.semibold))
                        Text("\(Printing.short(for: scanPrinting)) · \(CardCondition.short(for: scanCondition)) · \(CardLanguage.flag(for: scanLanguage))\(model.lockedSet.map { " · " + SetCode.prefix($0.code) } ?? "")")
                            .font(.caption)
                            .foregroundStyle(.white.opacity(0.7))
                    }
                    Spacer()
                    if !db.isReady {
                        ProgressView().tint(.white)
                        Text("Loading cards…").font(.caption)
                    } else {
                        Image(systemName: "slider.horizontal.3")
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(RoundedRectangle(cornerRadius: 18).fill(Theme.goldGradient).opacity(0.92))
            }
            .buttonStyle(.plain)
            .foregroundStyle(.white)
            .padding(.horizontal, 14)
            .padding(.bottom, 8)
        }
    }

    // MARK: Overlays

    private func confirmPanel(_ c: ScanCandidate) -> some View {
        VStack {
            Spacer()
            HStack(spacing: 14) {
                CardArt(cardId: c.cardId, kind: .small).frame(width: 80)
                VStack(alignment: .leading, spacing: 6) {
                    Text(c.cardName).font(.headline)
                    Text(c.isAnyPrint ? "Any print" : "\(c.setCode) \(c.rarity)")
                        .font(.caption).foregroundStyle(Theme.secondaryText)
                    Text(Money.format(Pricing.price(card: db.index.card(id: c.cardId), setCode: c.setCode, rarity: c.rarity, source: priceSource), priceSource))
                        .font(.subheadline.monospacedDigit())
                    HStack {
                        Button("Skip") { model.confirmPending(false) }
                            .buttonStyle(.bordered)
                        Button("Add") { model.confirmPending(true) }
                            .buttonStyle(.borderedProminent)
                            .tint(.white)
                            .foregroundStyle(.black)
                    }
                }
                Spacer()
            }
            .padding()
            .background(RoundedRectangle(cornerRadius: 20).fill(.regularMaterial))
            .padding()
            .padding(.bottom, 80)
        }
    }

    private var processingOverlay: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large).tint(.white)
            Text(model.processingText).font(.subheadline.weight(.semibold))
        }
        .padding(24)
        .background(RoundedRectangle(cornerRadius: 18).fill(.regularMaterial))
    }

    @ViewBuilder
    private var permissionView: some View {
        if camera.isDenied {
            VStack(spacing: 14) {
                Image(systemName: "camera.fill").font(.largeTitle)
                Text("Camera access is off").font(.headline)
                Text("Allow camera access in Settings to scan cards. You can still pick photos in Multi mode.")
                    .font(.subheadline)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(Theme.secondaryText)
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(30)
            .background(RoundedRectangle(cornerRadius: 20).fill(.regularMaterial))
            .padding(30)
        }
    }
}

/// Default condition / edition / language applied to scanned cards.
struct ScanDefaultsSheet: View {
    @Environment(\.dismiss) private var dismiss
    @AppStorage("scanCondition") private var scanCondition = CardCondition.nearMint.rawValue
    @AppStorage("scanPrinting") private var scanPrinting = Printing.firstEdition.rawValue
    @AppStorage("scanLanguage") private var scanLanguage = "en"

    var body: some View {
        NavigationStack {
            Form {
                Picker("Condition", selection: $scanCondition) {
                    ForEach(CardCondition.allCases) { Text($0.label).tag($0.rawValue) }
                }
                Picker("Edition", selection: $scanPrinting) {
                    ForEach(Printing.allCases) { Text($0.rawValue).tag($0.rawValue) }
                }
                Picker("Language", selection: $scanLanguage) {
                    ForEach(CardLanguage.allCases) { Text("\($0.flag) \($0.label)").tag($0.rawValue) }
                }
            }
            .navigationTitle("Scan settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .presentationDetents([.medium])
    }
}

/// Restrict name matching to one set (helps when scanning a fresh booster box).
struct LockSetSheet: View {
    @Binding var selection: CardSetInfo?
    @Environment(CardDatabase.self) private var db
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""

    var body: some View {
        NavigationStack {
            List {
                if selection != nil {
                    Button("Unlock (all sets)") {
                        selection = nil
                        dismiss()
                    }
                    .foregroundStyle(Theme.red)
                }
                ForEach(filtered) { set in
                    Button {
                        selection = set
                        dismiss()
                    } label: {
                        HStack {
                            VStack(alignment: .leading) {
                                Text(set.name).foregroundStyle(.white)
                                Text([SetCode.prefix(set.code), set.date].compactMap { $0 }.joined(separator: " · "))
                                    .font(.caption)
                                    .foregroundStyle(Theme.secondaryText)
                            }
                            Spacer()
                            if selection?.code == set.code { Image(systemName: "checkmark").foregroundStyle(Theme.accent) }
                        }
                    }
                }
            }
            .listStyle(.plain)
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Search…")
            .navigationTitle("Lock Set")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } }
            }
        }
    }

    private var filtered: [CardSetInfo] {
        guard !query.isEmpty else { return db.index.sets }
        return db.index.sets.filter { $0.name.localizedCaseInsensitiveContains(query) || $0.code.localizedCaseInsensitiveContains(query) }
    }
}
