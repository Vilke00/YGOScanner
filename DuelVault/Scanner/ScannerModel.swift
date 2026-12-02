import SwiftUI
import UIKit

/// Lock protected state read from the camera queue.
final class LiveScanConfig: @unchecked Sendable {
    private let lock = NSLock()
    private var _recognizer: CardRecognizer?
    private var _guide: CGRect = .zero
    private var _preview: CGRect = .zero
    private var _enabled = false
    private var _busy = false
    private var _last = Date.distantPast

    func update(recognizer: CardRecognizer?) { lock.lock(); _recognizer = recognizer; lock.unlock() }
    func update(guide: CGRect, preview: CGRect) { lock.lock(); _guide = guide; _preview = preview; lock.unlock() }
    func setEnabled(_ on: Bool) { lock.lock(); _enabled = on; lock.unlock() }

    /// Returns what is needed to process a frame, or nil when busy / throttled / disabled.
    func begin(minInterval: TimeInterval) -> (CardRecognizer, CGRect, CGRect)? {
        lock.lock()
        defer { lock.unlock() }
        guard _enabled, !_busy, let r = _recognizer, Date().timeIntervalSince(_last) >= minInterval,
              _guide.width > 0, _preview.width > 0 else { return nil }
        _busy = true
        _last = Date()
        return (r, _guide, _preview)
    }

    func end() { lock.lock(); _busy = false; lock.unlock() }
}

@MainActor
final class ScannerModel: ObservableObject {
    enum Mode: String, CaseIterable, Identifiable {
        case single = "Single"
        case multi = "Multi"
        var id: String { rawValue }
    }

    let camera = CameraController()
    private let live = LiveScanConfig()

    @Published var mode: Mode = .single { didSet { live.setEnabled(mode == .single && !paused && isVisible) } }
    @Published var layout: ScanLayout = .auto
    @Published var bulk = true
    @Published var lockedSet: CardSetInfo? { didSet { rebuildRecognizer() } }
    @Published var scanned: [ScanCandidate] = []
    @Published var lastFound: ScanCandidate?
    @Published var pendingConfirm: ScanCandidate?
    @Published var paused = false { didSet { live.setEnabled(mode == .single && !paused && isVisible) } }
    @Published var isProcessing = false
    @Published var processingText = ""
    @Published var multiSummary: String?
    @Published var hapticsOn = UserDefaults.standard.object(forKey: "scanHaptics") as? Bool ?? true {
        didSet { UserDefaults.standard.set(hapticsOn, forKey: "scanHaptics") }
    }

    private(set) var isVisible = false
    private var index: CardIndex = .empty
    private var recognizer: CardRecognizer?
    private var lastAddedName: String?
    private var emptyFrames = 0
    private var pendingName: String?
    private var pendingCount = 0
    /// A card recognized by name but without a readable set code: wait a moment for a frame that shows the code.
    private var waitingForCode: (name: String, since: Date)?
    private static let codeWait: TimeInterval = 1.5
    private var guideFrame: CGRect = .zero
    private var previewFrame: CGRect = .zero

    var defaultLanguage: String { UserDefaults.standard.string(forKey: "scanLanguage") ?? "en" }

    init() {
        let live = self.live
        camera.onFrame = { [weak self] buffer in
            guard let job = live.begin(minInterval: 0.3) else { return }
            let recognizer = job.0
            let size = CGSize(width: CVPixelBufferGetWidth(buffer), height: CVPixelBufferGetHeight(buffer))
            let roi = ScannerModel.imageROI(guide: job.1, preview: job.2, imageSize: size, margin: 0.02)
            let result = recognizer.identify(pixelBuffer: buffer, roi: roi)
            Task { @MainActor in
                self?.handleLive(result)
                live.end()
            }
        }
    }

    // MARK: Lifecycle

    func appear(index: CardIndex) {
        isVisible = true
        self.index = index
        rebuildRecognizer()   // picks up changed scan settings (language) too
        camera.start()
        live.setEnabled(mode == .single && !paused)
    }

    func disappear() {
        isVisible = false
        live.setEnabled(false)
        camera.stop()
    }

    func updateIndex(_ index: CardIndex) {
        guard self.index !== index else { return }
        self.index = index
        rebuildRecognizer()
    }

    func updateGeometry(guide: CGRect, preview: CGRect) {
        guideFrame = guide
        previewFrame = preview
        live.update(guide: guide, preview: preview)
    }

    private func rebuildRecognizer() {
        guard !index.isEmpty else { recognizer = nil; live.update(recognizer: nil); return }
        let r = CardRecognizer(index: index, lockedSetPrefix: lockedSet.map { SetCode.prefix($0.code) }, defaultLanguage: defaultLanguage)
        recognizer = r
        live.update(recognizer: r)
    }

    // MARK: Single (live) scanning

    private func handleLive(_ candidate: ScanCandidate?) {
        guard mode == .single, !paused else { return }
        guard let c = candidate else {
            emptyFrames += 1
            if emptyFrames >= 3 {
                lastAddedName = nil
                pendingName = nil
                waitingForCode = nil
            }
            return
        }
        emptyFrames = 0
        // Same card still under the camera: wait until it's removed before counting it again,
        // but if a later frame finally reads its set code, fill in the print we didn't know.
        if c.cardName == lastAddedName {
            upgradeLastPrint(with: c)
            return
        }
        if c.confidence < 0.95 {
            if pendingName == c.cardName {
                pendingCount += 1
            } else {
                pendingName = c.cardName
                pendingCount = 1
            }
            if pendingCount < 2 { return }
        }
        // No set code yet: give the camera a moment to read it before falling back to "Any print".
        if c.isAnyPrint, c.isRecognized, lockedSet == nil {
            if let w = waitingForCode, w.name == c.cardName {
                if Date().timeIntervalSince(w.since) < Self.codeWait { return }
            } else {
                waitingForCode = (c.cardName, Date())
                return
            }
        }
        waitingForCode = nil
        pendingName = nil
        lastAddedName = c.cardName
        if bulk {
            add(c)
        } else {
            pendingConfirm = c
            paused = true
        }
        if hapticsOn { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    /// The card was added as "Any print"; a newer frame of the same card read its set code.
    private func upgradeLastPrint(with c: ScanCandidate) {
        guard !c.isAnyPrint, let last = lastFound, last.cardId == c.cardId, last.isAnyPrint,
              let i = scanned.firstIndex(where: { $0.id == last.id }) else { return }
        if pendingConfirm?.id == last.id { return }
        var updated = scanned[i]
        updated.setCode = c.setCode
        updated.setName = c.setName
        updated.rarity = c.rarity
        updated.rarityOptions = c.rarityOptions
        updated.language = c.language
        updated.method = c.method
        // Same print already in the list: merge into it.
        if let j = scanned.firstIndex(where: { $0.id != updated.id && $0.cardId == updated.cardId && $0.setCode == updated.setCode
            && $0.rarity == updated.rarity && $0.language == updated.language }) {
            scanned[j].quantity += updated.quantity
            lastFound = scanned[j]
            scanned.remove(at: i)
        } else {
            scanned[i] = updated
            lastFound = updated
        }
        if hapticsOn { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    /// Lets the same card be scanned again (e.g. another copy) without removing it from view.
    func scanAgain() {
        lastAddedName = nil
        pendingName = nil
        waitingForCode = nil
        paused = false
    }

    func confirmPending(_ add: Bool) {
        if add, let c = pendingConfirm { self.add(c) }
        pendingConfirm = nil
        paused = false
    }

    func add(_ c: ScanCandidate) {
        if c.isRecognized, let i = scanned.firstIndex(where: {
            $0.cardId == c.cardId && $0.setCode == c.setCode && $0.rarity == c.rarity && $0.language == c.language
        }) {
            scanned[i].quantity += c.quantity
            lastFound = scanned[i]
        } else {
            scanned.insert(c, at: 0)
            lastFound = c
        }
    }

    func incrementLast() {
        guard let last = lastFound, let i = scanned.firstIndex(where: { $0.id == last.id }) else { return }
        scanned[i].quantity += 1
        lastFound = scanned[i]
    }

    // MARK: Multi card scanning

    func captureMulti() async {
        guard !isProcessing else { return }
        isProcessing = true
        processingText = "Taking photo…"
        guard let photo = await camera.capturePhoto() else {
            isProcessing = false
            multiSummary = "Couldn't take a photo. Try again."
            return
        }
        if hapticsOn { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
        await processMulti(photo, useGuide: true)
    }

    func processMulti(_ photo: UIImage, useGuide: Bool) async {
        guard let recognizer else {
            multiSummary = "The card database is still loading."
            return
        }
        isProcessing = true
        processingText = "Preparing photo…"
        let guide = guideFrame
        let preview = previewFrame
        let layout = self.layout
        let result: MultiScanResult? = await Task.detached(priority: .userInitiated) { () -> MultiScanResult? in
            guard var cg = photo.uprightCGImage() else { return nil }
            if useGuide {
                let roi = ScannerModel.imageROI(guide: guide, preview: preview,
                                                imageSize: CGSize(width: cg.width, height: cg.height), margin: 0.03)
                let rect = CGRect(x: roi.minX * CGFloat(cg.width), y: roi.minY * CGFloat(cg.height),
                                  width: roi.width * CGFloat(cg.width), height: roi.height * CGFloat(cg.height)).integral
                if rect.width > 50, rect.height > 50, let cropped = cg.cropping(to: rect) { cg = cropped }
            }
            return recognizer.scanMultiple(image: cg, layout: layout) { text in
                Task { @MainActor in self.processingText = text }
            }
        }.value
        isProcessing = false
        guard let result else {
            multiSummary = "Couldn't read that photo."
            return
        }
        let recognized = result.cards.filter { $0.isRecognized }
        for c in result.cards.reversed() { add(c) }
        var text = "Found \(result.cards.count) card\(result.cards.count == 1 ? "" : "s")"
        if !recognized.isEmpty { text += " · \(recognized.count) recognized" }
        if result.unrecognized > 0 { text += " · \(result.unrecognized) need a quick look in Scanned" }
        let anyPrint = recognized.filter { $0.isAnyPrint }.count
        if anyPrint > 0 { text += " · \(anyPrint) saved as Any print" }
        if result.cards.isEmpty { text = "No cards found. Fill the frame with the cards and avoid glare." }
        multiSummary = text
        if hapticsOn { UINotificationFeedbackGenerator().notificationOccurred(result.cards.isEmpty ? .warning : .success) }
    }

    // MARK: Geometry

    /// Maps the on-screen guide frame to normalized image coordinates (top-left origin) for an
    /// aspect-fill preview.
    nonisolated static func imageROI(guide: CGRect, preview: CGRect, imageSize: CGSize, margin: CGFloat) -> CGRect {
        let unit = CGRect(x: 0, y: 0, width: 1, height: 1)
        guard preview.width > 0, preview.height > 0, imageSize.width > 0, imageSize.height > 0 else { return unit }
        let scale = max(preview.width / imageSize.width, preview.height / imageSize.height)
        let dw = imageSize.width * scale
        let dh = imageSize.height * scale
        let ox = preview.minX + (preview.width - dw) / 2
        let oy = preview.minY + (preview.height - dh) / 2
        let r = CGRect(x: (guide.minX - ox) / dw, y: (guide.minY - oy) / dh, width: guide.width / dw, height: guide.height / dh)
            .insetBy(dx: -margin, dy: -margin)
        let clipped = r.intersection(unit)
        return clipped.isNull ? unit : clipped
    }
}
