import Foundation
import UIKit
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins

// MARK: - Results

struct ScanCandidate: Identifiable {
    /// How sure the print (set code) is: read exactly, or only close to one of the card's own codes.
    enum PrintEvidence: Int, Comparable {
        case unread = 0, weak, strong
        static func < (a: PrintEvidence, b: PrintEvidence) -> Bool { a.rawValue < b.rawValue }
    }

    enum Method: String {
        case setCode = "Set code"
        case passcode = "Passcode"
        case name = "Name"
        case manual = "Manual"
        case unknown = "Not recognized"
    }

    let id = UUID()
    var cardId: Int            // 0 = not recognized yet
    var cardName: String
    var setCode: String        // "" = Any print
    var setName: String
    var rarity: String         // "" = unknown rarity
    var rarityOptions: [String]
    var language: String
    var confidence: Double
    var method: Method
    var quantity: Int = 1
    var thumbnail: UIImage?
    var scannedAt = Date()
    var printEvidence: PrintEvidence = .unread
    /// "1st Edition" / "Limited" when that text was read on the card; nil = use the scanner default.
    var printing: String?

    var isRecognized: Bool { cardId > 0 }
    var isAnyPrint: Bool { setCode.isEmpty }

    static func unrecognized(thumbnail: UIImage?) -> ScanCandidate {
        ScanCandidate(cardId: 0, cardName: "Unknown card", setCode: "", setName: "", rarity: "", rarityOptions: [],
                      language: "en", confidence: 0, method: .unknown, thumbnail: thumbnail)
    }
}

struct MultiScanResult {
    var cards: [ScanCandidate]
    var regionsFound: Int
    var unrecognized: Int { cards.filter { !$0.isRecognized }.count }
}

enum ScanLayout: String, CaseIterable, Identifiable {
    case auto = "Auto"
    case g1x2 = "1×2"
    case g2x2 = "2×2"
    case g3x3 = "3×3"
    case g3x4 = "3×4"
    case g4x4 = "4×4"

    var id: String { rawValue }

    /// (columns, rows); nil for automatic detection.
    var grid: (cols: Int, rows: Int)? {
        switch self {
        case .auto: return nil
        case .g1x2: return (2, 1)
        case .g2x2: return (2, 2)
        case .g3x3: return (3, 3)
        case .g3x4: return (3, 4)
        case .g4x4: return (4, 4)
        }
    }

    var expectedCount: Int? { grid.map { $0.cols * $0.rows } }
}

// MARK: - OCR

struct OCRLine {
    let text: String
    let candidates: [String]
    /// Normalized, origin top-left.
    let box: CGRect

    var center: CGPoint { CGPoint(x: box.midX, y: box.midY) }
}

enum OCR {
    static let ciContext = CIContext(options: [.useSoftwareRenderer: false])

    /// `minimumTextHeight` is a fraction of the image height. Vision's default (1/32) would skip the
    /// small set code / passcode print, so card crops use ~1.2%.
    /// `customWords` (with language correction on) nudges the reader toward the given strings, e.g. the
    /// set codes the identified card actually has.
    static func recognize(_ image: CGImage, orientation: CGImagePropertyOrientation = .up, minimumTextHeight: Float = 0.012,
                          customWords: [String] = []) -> [OCRLine] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.usesLanguageCorrection = !customWords.isEmpty
        if !customWords.isEmpty { request.customWords = customWords }
        request.recognitionLanguages = ["en-US"]
        request.minimumTextHeight = minimumTextHeight
        let handler = VNImageRequestHandler(cgImage: image, orientation: orientation, options: [:])
        do {
            try handler.perform([request])
        } catch {
            return []
        }
        let observations = request.results ?? []
        return observations.compactMap { obs in
            let cands = obs.topCandidates(3).map { $0.string }
            guard let first = cands.first else { return nil }
            let bb = obs.boundingBox
            let box = CGRect(x: bb.minX, y: 1 - bb.maxY, width: bb.width, height: bb.height)
            return OCRLine(text: first, candidates: cands, box: box)
        }
    }
}

// MARK: - Recognizer

/// Identifies Yu-Gi-Oh! cards from images using on-device text recognition:
/// set code (e.g. "BETB-EN009") → exact print, 8-digit passcode → card, card name (fuzzy) → card.
/// When the exact print can't be determined the card is returned as "Any print".
final class CardRecognizer: @unchecked Sendable {
    let index: CardIndex
    let lockedSetPrefix: String?
    let defaultLanguage: String

    private static let codeRegex = try! NSRegularExpression(pattern: #"([A-Z0-9]{2,5})-([A-Z0-9]{3,7})"#)
    private static let passcodeRegex = try! NSRegularExpression(pattern: #"(?<!\d)(\d{8})(?!\d)"#)

    private let restriction: Set<Int>?

    init(index: CardIndex, lockedSetPrefix: String?, defaultLanguage: String) {
        self.index = index
        self.lockedSetPrefix = lockedSetPrefix
        self.defaultLanguage = defaultLanguage
        if let lock = lockedSetPrefix {
            var allowed = Set<Int>()
            for (i, c) in index.cards.enumerated() where c.prints.contains(where: { SetCode.prefix($0.setCode) == lock }) {
                allowed.insert(i)
            }
            restriction = allowed.isEmpty ? nil : allowed
        } else {
            restriction = nil
        }
    }

    // MARK: Single card

    /// The image should contain one card that roughly fills it.
    func identify(image: CGImage, tryRotations: Bool = true) -> ScanCandidate? {
        identifyDetailed(image: image, tryRotations: tryRotations).candidate
    }

    /// Also reports how many text lines were found, so empty binder pockets can be ignored.
    func identifyDetailed(image: CGImage, tryRotations: Bool = true) -> (candidate: ScanCandidate?, textLines: Int) {
        let portrait = image.height >= image.width
        let orientations: [CGImagePropertyOrientation] = portrait ? [.up, .down] : [.right, .left]
        var mostLines = 0
        for (i, o) in orientations.enumerated() {
            if i > 0 && !tryRotations { break }
            let lines = OCR.recognize(image, orientation: o)
            mostLines = max(mostLines, lines.count)
            if lines.isEmpty { continue }
            if var c = identify(lines: lines) {
                if c.printEvidence < .strong { refinePrint(&c, image: image, orientation: o) }
                return (c, lines.count)
            }
        }
        return (nil, mostLines)
    }

    /// Live camera frame: crops the guide region (normalized, top-left origin) and identifies.
    func identify(pixelBuffer: CVPixelBuffer, roi: CGRect) -> ScanCandidate? {
        let ci = CIImage(cvPixelBuffer: pixelBuffer)
        let w = ci.extent.width
        let h = ci.extent.height
        let r = CGRect(x: roi.minX * w, y: (1 - roi.maxY) * h, width: roi.width * w, height: roi.height * h)
            .intersection(ci.extent)
        guard !r.isEmpty, let cg = OCR.ciContext.createCGImage(ci, from: r) else { return nil }
        return identify(image: cg, tryRotations: false)
    }

    func identify(lines: [OCRLine]) -> ScanCandidate? {
        // 1. Set code → exact card + print.
        var codeRefs: [PrintRef] = []
        var codeLanguage: String?
        var scannedCode = ""
        outer: for line in lines {
            for cand in line.candidates {
                for code in Self.extractCodes(cand) {
                    let refs = index.resolveScannedCode(code)
                    if !refs.isEmpty {
                        codeRefs = refs
                        scannedCode = code
                        codeLanguage = SetCode.languagePart(code)
                        break outer
                    }
                }
            }
        }

        // 2. Passcode (bottom left of the card).
        var passcodeCard: CardInfo?
        for line in lines where passcodeCard == nil {
            for cand in line.candidates {
                if let id = Self.extractPasscode(cand), let card = index.card(id: id) {
                    passcodeCard = card
                    break
                }
            }
        }

        // 3. Name (top of the card).
        var nameMatch: CardIndex.NameMatch?
        let restrict = restriction
        let top = lines.filter { $0.box.minY < 0.2 && $0.text.count >= 3 }.sorted { $0.box.minY < $1.box.minY }
        for line in top.prefix(3) {
            for cand in line.candidates {
                if let m = index.bestNameMatch(cand, minScore: 0.78, restrictTo: restrict),
                   m.score > (nameMatch?.score ?? 0) {
                    nameMatch = m
                }
            }
            if (nameMatch?.score ?? 0) >= 0.97 { break }
        }
        if (nameMatch?.score ?? 0) < 0.85 && codeRefs.isEmpty && passcodeCard == nil {
            // Card not filling the frame: the name is usually the tallest text.
            let tallest = lines.filter { $0.text.count >= 4 }.sorted { $0.box.height > $1.box.height }.prefix(3)
            for line in tallest {
                if let m = index.bestNameMatch(line.text, minScore: 0.85, restrictTo: restrict),
                   m.score > (nameMatch?.score ?? 0) {
                    nameMatch = m
                }
            }
        }

        // 4. Combine.
        let cardIndex: Int
        var prints: [CardPrint] = []
        let method: ScanCandidate.Method
        let confidence: Double

        if let firstRef = codeRefs.first {
            let codeCard = firstRef.cardIndex
            if let nm = nameMatch, nm.index != codeCard, nm.score >= 0.9 {
                // OCR misread the code into another valid code; trust the name.
                cardIndex = nm.index
                prints = index.cards[nm.index].prints(matchingCode: scannedCode)
                method = .name
                confidence = nm.score
            } else {
                cardIndex = codeCard
                prints = codeRefs.filter { $0.cardIndex == codeCard }.map { index.print($0) }
                method = .setCode
                confidence = (nameMatch?.index == codeCard) ? 1.0 : 0.9
            }
        } else if let pc = passcodeCard, let i = index.cardIndex(named: pc.name) {
            cardIndex = i
            method = .passcode
            confidence = (nameMatch?.index == i) ? 1.0 : 0.88
        } else if let nm = nameMatch {
            cardIndex = nm.index
            method = .name
            confidence = nm.score
        } else {
            return nil
        }

        let card = index.cards[cardIndex]
        var evidence: ScanCandidate.PrintEvidence = prints.isEmpty ? .unread : .strong   // a code read exactly
        if prints.isEmpty, let found = Self.fuzzyPrint(of: card, in: lines) {
            prints = found.prints
            evidence = found.distance == 0 ? .strong : .weak
            if codeLanguage == nil { codeLanguage = SetCode.languagePart(found.code) }
        }
        if prints.isEmpty, let lock = lockedSetPrefix {
            let inSet = card.prints.filter { SetCode.prefix($0.setCode) == lock }
            let codes = Set(inSet.compactMap { SetCode.key($0.setCode) })
            if codes.count == 1 { prints = inSet; evidence = .strong }   // the user said which set
        }
        let rarityOptions = Array(NSOrderedSet(array: prints.map { $0.rarity }).compactMap { $0 as? String })
        let language = codeLanguage.flatMap { CardLanguage.fromSetCodeLanguage($0)?.rawValue } ?? defaultLanguage

        return ScanCandidate(
            cardId: card.id,
            cardName: card.name,
            setCode: prints.first?.setCode ?? "",
            setName: prints.first?.setName ?? "",
            rarity: rarityOptions.count == 1 ? rarityOptions[0] : "",
            rarityOptions: rarityOptions,
            language: language,
            confidence: confidence,
            method: method,
            printEvidence: prints.isEmpty ? .unread : evidence,
            printing: Self.edition(in: lines)
        )
    }

    // MARK: Print (set code) refinement

    /// Where the set code sits on a card, as fractions of the card's height, when the card's outline
    /// was found: just under the artwork (most cards, right side; Link monsters a bit further left)
    /// and at the bottom (Pendulum monsters).
    private static let straightBands: [ClosedRange<CGFloat>] = [0.695...0.775, 0.86...0.995]
    /// Same, when the card only roughly fills the crop.
    private static let looseBands: [ClosedRange<CGFloat>] = [0.64...0.80, 0.84...0.97]

    /// Reads the set code again from zoomed-in strips of the card. The code is tiny, so OCR on the
    /// whole card often misses it even when the name is read perfectly.
    ///
    /// The card's outline is found first and straightened, so the strip is cut where the code really is;
    /// each strip is read plainly and then with the card's own codes as hints. `thorough` (a still photo)
    /// also tries a contrast-boosted strip.
    func refinePrint(_ c: inout ScanCandidate, image: CGImage, orientation: CGImagePropertyOrientation, thorough: Bool = false) {
        guard c.isRecognized, let card = index.card(id: c.cardId) ?? index.card(named: c.cardName),
              card.prints.count > 0 else { return }
        var upright = CIImage(cgImage: image).oriented(orientation)
        upright = upright.transformed(by: CGAffineTransform(translationX: -upright.extent.minX, y: -upright.extent.minY))
        let hints = Self.codeHints(for: card, language: c.language)

        var attempts: [(image: CIImage, bands: [ClosedRange<CGFloat>])] = []
        if let straight = Self.straightenedCard(upright) { attempts.append((straight, Self.straightBands)) }
        if attempts.isEmpty || thorough { attempts.append((upright, Self.looseBands)) }

        var weak: (code: String, prints: [CardPrint])?
        for attempt in attempts {
            for band in attempt.bands {
                for variant in 0..<(thorough ? 3 : 2) {
                    guard let cg = Self.strip(of: attempt.image, band: band, enhanced: variant == 2) else { continue }
                    let lines = OCR.recognize(cg, minimumTextHeight: 0.05, customWords: variant == 1 ? hints : [])
                    if lines.isEmpty { break }   // nothing readable here: skip the other passes
                    if c.printing == nil { c.printing = Self.edition(in: lines) }
                    if let found = Self.exactPrint(of: card, in: lines, index: index) {
                        Self.apply(found.prints, code: found.code, to: &c, defaultLanguage: defaultLanguage)
                        c.printEvidence = .strong
                        return
                    }
                    if let found = Self.fuzzyPrint(of: card, in: lines) {
                        if found.distance == 0 {
                            Self.apply(found.prints, code: found.code, to: &c, defaultLanguage: defaultLanguage)
                            c.printEvidence = .strong
                            return
                        }
                        if weak == nil { weak = (found.code, found.prints) }
                    }
                }
            }
        }
        if let weak {
            Self.apply(weak.prints, code: weak.code, to: &c, defaultLanguage: defaultLanguage)
            c.printEvidence = .weak
        }
    }

    /// The card's own set codes in the reading language (and English), as OCR hints.
    static func codeHints(for card: CardInfo, language: String) -> [String] {
        let lang = CardLanguage(rawValue: language)?.setCodeLanguage ?? "EN"
        var out: [String] = []
        for p in card.prints {
            let code = p.setCode.uppercased()
            if !out.contains(code) { out.append(code) }
            if lang != "EN", SetCode.languagePart(code) == "EN" {
                let swapped = code.replacingOccurrences(of: "-EN", with: "-" + lang)
                if !out.contains(swapped) { out.append(swapped) }
            }
        }
        return Array(out.prefix(60))
    }

    /// Finds the card's outline and returns it straightened (perspective corrected, portrait).
    static func straightenedCard(_ upright: CIImage) -> CIImage? {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.58     // card is 59 × 86 mm (0.686)
        request.maximumAspectRatio = 0.80
        request.minimumSize = 0.4
        request.maximumObservations = 4
        request.minimumConfidence = 0.5
        request.quadratureTolerance = 25
        let handler = VNImageRequestHandler(ciImage: upright, options: [:])
        guard (try? handler.perform([request])) != nil else { return nil }
        func area(_ o: VNRectangleObservation) -> CGFloat { o.boundingBox.width * o.boundingBox.height }
        guard let obs = (request.results ?? []).max(by: { area($0) < area($1) }), area(obs) > 0.2 else { return nil }
        let w = upright.extent.width, h = upright.extent.height
        // Vision and Core Image both use a bottom-left origin.
        func p(_ v: CGPoint) -> CIVector { CIVector(x: v.x * w, y: v.y * h) }
        let corrected = upright.applyingFilter("CIPerspectiveCorrection", parameters: [
            "inputTopLeft": p(obs.topLeft), "inputTopRight": p(obs.topRight),
            "inputBottomLeft": p(obs.bottomLeft), "inputBottomRight": p(obs.bottomRight)
        ])
        let e = corrected.extent
        guard e.width > 80, e.height > e.width * 1.2, e.height < e.width * 1.75 else { return nil }
        return corrected.transformed(by: CGAffineTransform(translationX: -e.minX, y: -e.minY))
    }

    /// One horizontal strip of the card (fractions of its height from the top), enlarged so the set
    /// code is roughly 36 px tall.
    private static func strip(of card: CIImage, band: ClosedRange<CGFloat>, enhanced: Bool) -> CGImage? {
        let e = card.extent
        let rect = CGRect(x: e.minX, y: e.minY + e.height * (1 - band.upperBound),
                          width: e.width, height: e.height * (band.upperBound - band.lowerBound))
        var strip = card.cropped(to: rect).transformed(by: CGAffineTransform(translationX: -rect.minX, y: -rect.minY))
        let textHeight = e.height * 0.02
        let scale = max(1, min(4.0, 36 / max(textHeight, 1), 3000 / max(rect.width, 1)))
        if scale > 1.05 {
            strip = strip.applyingFilter("CILanczosScaleTransform", parameters: ["inputScale": scale, "inputAspectRatio": 1.0])
        }
        if enhanced {
            strip = strip
                .applyingFilter("CIColorControls", parameters: ["inputSaturation": 0, "inputContrast": 1.6, "inputBrightness": 0.02])
                .applyingFilter("CISharpenLuminance", parameters: ["inputSharpness": 0.7])
        }
        return OCR.ciContext.createCGImage(strip, from: strip.extent)
    }

    /// "1st Edition" / "Limited Edition" printed on the card. Unlimited prints have no text, so nil
    /// means "not read", not "Unlimited".
    static func edition(in lines: [OCRLine]) -> String? {
        for line in lines {
            for cand in line.candidates {
                let t = cand.lowercased().filter { $0.isLetter || $0.isNumber }
                guard t.count >= 8, t.count <= 26 else { continue }
                if fuzzyContains(t, "1stedition") || fuzzyContains(t, "istedition") { return Printing.firstEdition.rawValue }
                if fuzzyContains(t, "limitededition") { return Printing.limited.rawValue }
            }
        }
        return nil
    }

    private static func fuzzyContains(_ text: String, _ word: String) -> Bool {
        if text.contains(word) { return true }
        let t = Array(text.utf8), w = Array(word.utf8)
        guard t.count >= w.count - 1 else { return false }
        let limit = w.count >= 12 ? 2 : 1
        for start in 0...max(0, t.count - w.count + 1) {
            for len in [w.count - 1, w.count, w.count + 1] where start + len <= t.count && len > 0 {
                if CardIndex.levenshtein(Array(t[start..<start + len]), w, limit: limit) != nil { return true }
            }
        }
        return false
    }

    /// A set code read exactly (or through the OCR confusion table) that belongs to this card.
    private static func exactPrint(of card: CardInfo, in lines: [OCRLine], index: CardIndex) -> (code: String, prints: [CardPrint])? {
        for line in lines {
            for cand in line.candidates {
                for code in extractCodes(cand) {
                    let refs = index.resolveScannedCode(code).filter { index.cards[$0.cardIndex].id == card.id }
                    if let first = refs.first {
                        let p = index.print(first)
                        return (code, card.prints(matchingCode: p.setCode))
                    }
                }
            }
        }
        return nil
    }

    /// The card is already known (by name or passcode): compare everything that looks like a set code
    /// with this card's own prints only, so a half-read "MP22-EN25T" still finds MP22-EN257.
    static func fuzzyPrint(of card: CardInfo, in lines: [OCRLine]) -> (code: String, prints: [CardPrint], distance: Int)? {
        var keys: [String: [CardPrint]] = [:]
        for p in card.prints { if let k = SetCode.key(p.setCode) { keys[k, default: []].append(p) } }
        guard !keys.isEmpty else { return nil }
        var best: (code: String, key: String, distance: Int)?
        var tie = false
        for line in lines {
            for cand in line.candidates {
                for token in codeLikeTokens(cand) {
                    guard let tk = SetCode.key(token) else { continue }
                    let t = Array(tk.utf8)
                    for k in keys.keys {
                        let limit = k.count >= 8 ? 2 : 1
                        guard let d = CardIndex.levenshtein(t, Array(k.utf8), limit: limit) else { continue }
                        if best == nil || d < best!.distance {
                            best = (token, k, d); tie = false
                        } else if d == best!.distance && k != best!.key {
                            tie = true
                        }
                    }
                }
            }
        }
        guard let best, !tie, let prints = keys[best.key] else { return nil }
        return (best.code, prints, best.distance)
    }

    /// Words that could be a set code: "MP22-EN257", "MP22 EN257", "MP22-EN25T".
    private static func codeLikeTokens(_ text: String) -> [String] {
        var s = text.uppercased()
        for dash in ["—", "–", "−", "_", "‐", "‑", "~"] { s = s.replacingOccurrences(of: dash, with: "-") }
        s = s.replacingOccurrences(of: " -", with: "-").replacingOccurrences(of: "- ", with: "-")
        var out = extractCodes(s)
        let words = s.split(separator: " ").map { String($0.filter { $0.isLetter || $0.isNumber || $0 == "-" }) }
        for w in words where w.contains("-") && (6...13).contains(w.count) { out.append(w) }
        // "MP22 EN257" (dash not read)
        for i in 0..<max(0, words.count - 1) {
            let a = words[i], b = words[i + 1]
            if (2...5).contains(a.count), (3...7).contains(b.count), !a.contains("-"), !b.contains("-") {
                out.append(a + "-" + b)
            }
        }
        return out
    }

    private static func apply(_ prints: [CardPrint], code: String, to c: inout ScanCandidate, defaultLanguage: String) {
        guard let first = prints.first else { return }
        let rarities = Array(NSOrderedSet(array: prints.map { $0.rarity }).compactMap { $0 as? String })
        c.setCode = first.setCode
        c.setName = first.setName
        c.rarityOptions = rarities
        c.rarity = rarities.count == 1 ? rarities[0] : ""
        if let lang = SetCode.languagePart(code).flatMap({ CardLanguage.fromSetCodeLanguage($0)?.rawValue }) {
            c.language = lang
        }
    }

    static func extractCodes(_ text: String) -> [String] {
        var s = text.uppercased()
        for dash in ["—", "–", "−", "_", "‐", "‑"] { s = s.replacingOccurrences(of: dash, with: "-") }
        s = s.replacingOccurrences(of: " -", with: "-").replacingOccurrences(of: "- ", with: "-")
        let ns = s as NSString
        return codeRegex.matches(in: s, range: NSRange(location: 0, length: ns.length)).map { ns.substring(with: $0.range) }
    }

    static func extractPasscode(_ text: String) -> Int? {
        let ns = text as NSString
        guard let m = passcodeRegex.firstMatch(in: text, range: NSRange(location: 0, length: ns.length)) else { return nil }
        return Int(ns.substring(with: m.range(at: 1)))
    }

    // MARK: Multiple cards in one photo (binder page, 3×3 on a table, …)

    private struct Region {
        /// Corners in pixel coordinates, origin top-left.
        var topLeft: CGPoint
        var topRight: CGPoint
        var bottomRight: CGPoint
        var bottomLeft: CGPoint
        var isQuad: Bool

        var bounds: CGRect {
            let xs = [topLeft.x, topRight.x, bottomRight.x, bottomLeft.x]
            let ys = [topLeft.y, topRight.y, bottomRight.y, bottomLeft.y]
            return CGRect(x: xs.min()!, y: ys.min()!, width: xs.max()! - xs.min()!, height: ys.max()! - ys.min()!)
        }

        init(rect: CGRect) {
            topLeft = CGPoint(x: rect.minX, y: rect.minY)
            topRight = CGPoint(x: rect.maxX, y: rect.minY)
            bottomRight = CGPoint(x: rect.maxX, y: rect.maxY)
            bottomLeft = CGPoint(x: rect.minX, y: rect.maxY)
            isQuad = false
        }

        init(observation o: VNRectangleObservation, width: CGFloat, height: CGFloat) {
            func p(_ v: CGPoint) -> CGPoint { CGPoint(x: v.x * width, y: (1 - v.y) * height) }
            topLeft = p(o.topLeft)
            topRight = p(o.topRight)
            bottomRight = p(o.bottomRight)
            bottomLeft = p(o.bottomLeft)
            isQuad = true
        }
    }

    func scanMultiple(image: CGImage, layout: ScanLayout, progress: ((String) -> Void)? = nil) -> MultiScanResult {
        let W = CGFloat(image.width)
        let H = CGFloat(image.height)

        // 1. Find card regions.
        var regions: [Region]
        if let grid = layout.grid {
            regions = []
            let cw = W / CGFloat(grid.cols)
            let ch = H / CGFloat(grid.rows)
            for r in 0..<grid.rows {
                for c in 0..<grid.cols {
                    let cell = CGRect(x: CGFloat(c) * cw, y: CGFloat(r) * ch, width: cw, height: ch)
                    regions.append(Region(rect: cell.insetBy(dx: cw * 0.02, dy: ch * 0.02)))
                }
            }
        } else {
            progress?("Finding cards…")
            regions = detectCardRegions(image)
        }

        // 2. Identify each region (in parallel).
        progress?("Reading \(regions.count) card\(regions.count == 1 ? "" : "s")…")
        var results = [ScanCandidate?](repeating: nil, count: regions.count)
        var thumbs = [UIImage?](repeating: nil, count: regions.count)
        var textCounts = [Int](repeating: 0, count: regions.count)
        let lock = NSLock()
        DispatchQueue.concurrentPerform(iterations: regions.count) { i in
            guard let crop = self.crop(image, region: regions[i]) else { return }
            let thumb = Self.thumbnail(crop)
            let detailed = self.identifyDetailed(image: crop)
            lock.lock()
            results[i] = detailed.candidate
            thumbs[i] = thumb
            textCounts[i] = detailed.textLines
            lock.unlock()
        }

        // 3. Whole-image OCR: fills regions we couldn't read and (auto mode) finds cards the detector missed.
        progress?("Double-checking…")
        let allLines = OCR.recognize(image, minimumTextHeight: 0.004)
        var usedLine = [Bool](repeating: false, count: allLines.count)
        let regionBounds = regions.map { r -> CGRect in
            let b = r.bounds
            return CGRect(x: b.minX / W, y: b.minY / H, width: b.width / W, height: b.height / H)
        }
        for (li, line) in allLines.enumerated() {
            if regionBounds.contains(where: { $0.contains(line.center) }) { usedLine[li] = true }
        }
        for i in regions.indices where results[i] == nil {
            let rb = regionBounds[i]
            let inside = allLines.filter { rb.contains($0.center) }.map { l in
                OCRLine(text: l.text, candidates: l.candidates,
                        box: CGRect(x: (l.box.minX - rb.minX) / rb.width, y: (l.box.minY - rb.minY) / rb.height,
                                    width: l.box.width / rb.width, height: l.box.height / rb.height))
            }
            results[i] = identify(lines: inside)
        }

        var cards: [ScanCandidate] = []
        var regionsWithCards = 0
        for i in regions.indices {
            if var c = results[i] {
                c.thumbnail = thumbs[i]
                cards.append(c)
                regionsWithCards += 1
            } else if textCounts[i] >= 3 {
                // Looks like a card (has text) but couldn't be identified: keep it for manual review.
                cards.append(.unrecognized(thumbnail: thumbs[i]))
                regionsWithCards += 1
            }
            // Fewer than 3 text lines: empty pocket / background, skip.
        }

        if layout.grid == nil {
            let outside = allLines.enumerated().filter { !usedLine[$0.offset] }.map { $0.element }
            cards.append(contentsOf: cardsFromLooseLines(outside))
        }
        return MultiScanResult(cards: cards, regionsFound: regionsWithCards)
    }

    /// Groups loose OCR lines into cards: every set code is one card; names without a nearby code
    /// of the same card become "Any print" cards.
    private func cardsFromLooseLines(_ lines: [OCRLine]) -> [ScanCandidate] {
        struct Hit { var cardIndex: Int; var center: CGPoint; var candidate: ScanCandidate; var used = false }
        var codeHits: [Hit] = []
        var nameHits: [Hit] = []
        for line in lines {
            if let c = identifyCodeOnly(line) {
                if let i = index.cardIndex(named: c.cardName) {
                    codeHits.append(Hit(cardIndex: i, center: line.center, candidate: c))
                }
                continue
            }
            guard line.text.count >= 5, line.box.height > 0.008 else { continue }
            if let m = index.bestNameMatch(line.text, minScore: 0.9, restrictTo: restriction) {
                let card = index.cards[m.index]
                let c = ScanCandidate(cardId: card.id, cardName: card.name, setCode: "", setName: "", rarity: "",
                                      rarityOptions: [], language: defaultLanguage, confidence: m.score, method: .name)
                nameHits.append(Hit(cardIndex: m.index, center: line.center, candidate: c))
            }
        }
        // Pair each name with the closest code of the same card (the code sits below the name).
        for n in nameHits.indices {
            var best: Int?
            var bestDist = CGFloat.greatestFiniteMagnitude
            for c in codeHits.indices where !codeHits[c].used && codeHits[c].cardIndex == nameHits[n].cardIndex {
                let dx = codeHits[c].center.x - nameHits[n].center.x
                let dy = codeHits[c].center.y - nameHits[n].center.y
                let d = dx * dx + dy * dy
                if d < bestDist { bestDist = d; best = c }
            }
            if let b = best {
                codeHits[b].used = true
                nameHits[n].used = true
            }
        }
        return codeHits.map { $0.candidate } + nameHits.filter { !$0.used }.map { $0.candidate }
    }

    private func identifyCodeOnly(_ line: OCRLine) -> ScanCandidate? {
        for cand in line.candidates {
            for code in Self.extractCodes(cand) {
                let refs = index.resolveScannedCode(code)
                guard let first = refs.first else { continue }
                let card = index.cards[first.cardIndex]
                let prints = refs.filter { $0.cardIndex == first.cardIndex }.map { index.print($0) }
                let rarities = Array(NSOrderedSet(array: prints.map { $0.rarity }).compactMap { $0 as? String })
                let lang = SetCode.languagePart(code).flatMap { CardLanguage.fromSetCodeLanguage($0)?.rawValue } ?? defaultLanguage
                return ScanCandidate(cardId: card.id, cardName: card.name, setCode: prints.first?.setCode ?? "",
                                     setName: prints.first?.setName ?? "", rarity: rarities.count == 1 ? rarities[0] : "",
                                     rarityOptions: rarities, language: lang, confidence: 0.85, method: .setCode,
                                     printEvidence: .strong)
            }
        }
        return nil
    }

    private func detectCardRegions(_ image: CGImage) -> [Region] {
        let request = VNDetectRectanglesRequest()
        request.minimumAspectRatio = 0.55
        request.maximumAspectRatio = 0.85
        request.minimumSize = 0.12
        request.maximumObservations = 30
        request.minimumConfidence = 0.5
        request.quadratureTolerance = 25
        let handler = VNImageRequestHandler(cgImage: image, orientation: .up, options: [:])
        try? handler.perform([request])
        let W = CGFloat(image.width)
        let H = CGFloat(image.height)
        var regions = (request.results ?? []).map { Region(observation: $0, width: W, height: H) }

        // Largest first, drop rectangles nested in / overlapping a kept one (sleeve vs card vs inner frame).
        regions.sort { $0.bounds.width * $0.bounds.height > $1.bounds.width * $1.bounds.height }
        var kept: [Region] = []
        for r in regions {
            let b = r.bounds
            let overlaps = kept.contains { k in
                let inter = k.bounds.intersection(b)
                guard !inter.isNull else { return false }
                let interArea = inter.width * inter.height
                let minArea = min(b.width * b.height, k.bounds.width * k.bounds.height)
                return interArea / minArea > 0.4
            }
            if !overlaps { kept.append(r) }
        }
        // Cards on one page are about the same size: drop outliers.
        let areas = kept.map { $0.bounds.width * $0.bounds.height }.sorted()
        if areas.count >= 3 {
            let median = areas[areas.count / 2]
            kept = kept.filter { let a = $0.bounds.width * $0.bounds.height; return a > median * 0.45 && a < median * 2.2 }
        }
        // Reading order: rows top to bottom, then left to right.
        let rowHeight = (kept.map { $0.bounds.height }.min() ?? H) * 0.5
        kept.sort {
            let ay = $0.bounds.midY
            let by = $1.bounds.midY
            if abs(ay - by) > rowHeight { return ay < by }
            return $0.bounds.midX < $1.bounds.midX
        }
        return kept
    }

    private func crop(_ image: CGImage, region: Region) -> CGImage? {
        if !region.isQuad {
            return image.cropping(to: region.bounds.integral)
        }
        let H = CGFloat(image.height)
        func ci(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x, y: H - p.y) }
        let input = CIImage(cgImage: image)
        let filter = CIFilter.perspectiveCorrection()
        filter.inputImage = input
        filter.topLeft = ci(region.topLeft)
        filter.topRight = ci(region.topRight)
        filter.bottomRight = ci(region.bottomRight)
        filter.bottomLeft = ci(region.bottomLeft)
        guard let output = filter.outputImage else { return image.cropping(to: region.bounds.integral) }
        return OCR.ciContext.createCGImage(output, from: output.extent)
    }

    static func thumbnail(_ image: CGImage, maxSide: CGFloat = 260) -> UIImage {
        let ui = UIImage(cgImage: image)
        let scale = min(1, maxSide / max(ui.size.width, ui.size.height))
        let size = CGSize(width: ui.size.width * scale, height: ui.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            ui.draw(in: CGRect(origin: .zero, size: size))
        }
    }
}

extension UIImage {
    /// Returns an upright CGImage (camera photos carry EXIF orientation).
    func uprightCGImage(maxSide: CGFloat = 4032) -> CGImage? {
        let scale = min(1, maxSide / max(size.width, size.height))
        let target = CGSize(width: (size.width * scale).rounded(), height: (size.height * scale).rounded())
        if imageOrientation == .up, scale == 1, let cg = cgImage { return cg }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let img = UIGraphicsImageRenderer(size: target, format: format).image { _ in
            self.draw(in: CGRect(origin: .zero, size: target))
        }
        return img.cgImage
    }
}
