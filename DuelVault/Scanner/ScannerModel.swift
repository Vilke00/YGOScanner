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
    /// Takes one full resolution photo when the set code can't be read from the video.
    @Published var stillCheckOn = UserDefaults.standard.object(forKey: "scanStillCheck") as? Bool ?? true {
        didSet { UserDefaults.standard.set(stillCheckOn, forKey: "scanStillCheck") }
    }
    /// Name of the card whose set code is being read (shown as a hint).
    @Published var readingCode: String?

    private(set) var isVisible = false
    private var index: CardIndex = .empty
    private var recognizer: CardRecognizer?
    private var lastAddedName: String?
    private var emptyFrames = 0
    private var pendingName: String?
    private var pendingCount = 0
    /// A card recognized by name but without a readable set code: wait a moment for a frame that shows the code.
    private var waitingForCode: (name: String, since: Date)?
    private static let codeWait: TimeInterval = 2.0
    /// Set code reads of the card in front of the camera, across frames.
    private struct CodeVote { var candidate: ScanCandidate; var count: Int; var strong: Bool }
    private var votes: [String: CodeVote] = [:]
    private var votesFor: String?
    private var stillCheckFor: String?
    private var stillCheckRunning = false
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
                readingCode = nil
                votes = [:]
                votesFor = nil
                stillCheckFor = nil
            }
            return
        }
        emptyFrames = 0
        // Same card still under the camera: wait until it's removed before counting it again,
        // but if a later frame reads its set code better, fill in / correct the print.
        if c.cardName == lastAddedName {
            upgradeLastPrint(with: c)
            return
        }
        recordVote(c)
        if c.confidence < 0.95 {
            if pendingName == c.cardName {
                pendingCount += 1
            } else {
                pendingName = c.cardName
                pendingCount = 1
            }
            if pendingCount < 2 { return }
        }

        // The print: one exact read of the set code, or the same near-read in two frames. Until then
        // give the camera a moment (and one sharp photo) before settling for a single near-read or Any print.
        var chosen = c
        if c.isRecognized {
            if let decided = decidedPrint(final: false) {
                chosen = Self.merge(c, print: decided)
            } else {
                let now = Date()
                if waitingForCode?.name != c.cardName { waitingForCode = (c.cardName, now) }
                let waited = now.timeIntervalSince(waitingForCode?.since ?? now)
                let limit = Self.codeWait + (stillCheckRunning ? 1.5 : 0)
                if waited < limit {
                    readingCode = c.cardName
                    if waited >= 0.4 { startStillCheck(for: c) }
                    return
                }
                if let best = decidedPrint(final: true) {
                    chosen = Self.merge(c, print: best)
                } else {
                    chosen = Self.anyPrint(c)
                }
            }
        }
        waitingForCode = nil
        readingCode = nil
        pendingName = nil
        lastAddedName = chosen.cardName
        if bulk {
            add(chosen)
        } else {
            pendingConfirm = chosen
            paused = true
        }
        if hapticsOn { UINotificationFeedbackGenerator().notificationOccurred(.success) }
    }

    private func recordVote(_ c: ScanCandidate) {
        if votesFor != c.cardName {
            votes = [:]
            votesFor = c.cardName
        }
        guard c.isRecognized, !c.isAnyPrint, c.printEvidence > .unread else { return }
        let key = c.setCode.uppercased() + "|" + c.rarity
        var v = votes[key] ?? CodeVote(candidate: c, count: 0, strong: false)
        v.count += 1
        if c.printEvidence == .strong, !v.strong {
            v.strong = true
            v.candidate = c
        }
        votes[key] = v
    }

    /// `final`: time is up, so a single near-read is accepted too (when it is the only one).
    private func decidedPrint(final: Bool) -> ScanCandidate? {
        let ranked = votes.values.sorted { ($0.strong ? 100 : 0) + $0.count > ($1.strong ? 100 : 0) + $1.count }
        guard let best = ranked.first else { return nil }
        if best.strong || best.count >= 2 { return best.candidate }
        if final, ranked.count == 1 { return best.candidate }
        return nil
    }

    private static func merge(_ c: ScanCandidate, print p: ScanCandidate) -> ScanCandidate {
        var out = c
        out.setCode = p.setCode
        out.setName = p.setName
        out.rarity = p.rarity
        out.rarityOptions = p.rarityOptions
        out.language = p.language
        out.printEvidence = p.printEvidence
        if p.method == .setCode { out.method = .setCode }
        out.printing = c.printing ?? p.printing
        return out
    }

    private static func anyPrint(_ c: ScanCandidate) -> ScanCandidate {
        var out = c
        out.setCode = ""
        out.setName = ""
        out.rarity = ""
        out.rarityOptions = []
        out.printEvidence = .unread
        return out
    }

    /// The video frame is too soft to read the tiny set code: take one full resolution photo of the
    /// card and read the code from that.
    private func startStillCheck(for c: ScanCandidate) {
        guard stillCheckOn, !stillCheckRunning, stillCheckFor != c.cardName, let recognizer else { return }
        stillCheckFor = c.cardName
        stillCheckRunning = true
        let guide = guideFrame
        let preview = previewFrame
        let probe = Self.anyPrint(c)
        Task {
            defer { stillCheckRunning = false }
            guard let photo = await camera.capturePhoto(fast: true) else { return }
            let result: ScanCandidate? = await Task.detached(priority: .userInitiated) { () -> ScanCandidate? in
                guard let cg = photo.uprightCGImage() else { return nil }
                let size = CGSize(width: cg.width, height: cg.height)
                let roi = ScannerModel.imageROI(guide: guide, preview: preview, imageSize: size, margin: 0.03)
                let rect = CGRect(x: roi.minX * size.width, y: roi.minY * size.height,
                                  width: roi.width * size.width, height: roi.height * size.height).integral
                guard rect.width > 50, rect.height > 50, let crop = cg.cropping(to: rect) else { return nil }
                var p = probe
                recognizer.refinePrint(&p, image: crop, orientation: .up, thorough: true)
                return p.isAnyPrint ? nil : p
            }.value
            guard var found = result else { return }
            found.confidence = max(found.confidence, 0.95)
            handleLive(found)
        }
    }

    /// The card was added as "Any print" (or with an uncertain print); a newer frame read its set code.
    private func upgradeLastPrint(with c: ScanCandidate) {
        guard let last = lastFound, last.cardId == c.cardId,
              let i = scanned.firstIndex(where: { $0.id == last.id }) else { return }
        if pendingConfirm?.id == last.id { return }
        let betterPrint = !c.isAnyPrint && (last.isAnyPrint ||
            (c.printEvidence == .strong && last.printEvidence < .strong && (c.setCode != last.setCode || c.rarity != last.rarity)))
        let newEdition = last.printing == nil && c.printing != nil
        guard betterPrint || newEdition else { return }
        var updated = betterPrint ? Self.merge(scanned[i], print: c) : scanned[i]
        if newEdition { updated.printing = c.printing }
        // Same print already in the list: merge into it.
        if let j = scanned.firstIndex(where: { $0.id != updated.id && $0.cardId == updated.cardId && $0.setCode == updated.setCode
            && $0.rarity == updated.rarity && $0.language == updated.language && $0.printing == updated.printing }) {
            scanned[j].quantity += updated.quantity
            lastFound = scanned[j]
            scanned.remove(at: i)
        } else {
            scanned[i] = updated
            lastFound = updated
        }
        if betterPrint, hapticsOn { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }

    /// Lets the same card be scanned again (e.g. another copy) without removing it from view.
    func scanAgain() {
        lastAddedName = nil
        pendingName = nil
        waitingForCode = nil
        stillCheckFor = nil
        votes = [:]
        votesFor = nil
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
                && $0.printing == c.printing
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
