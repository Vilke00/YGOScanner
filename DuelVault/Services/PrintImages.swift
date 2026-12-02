import SwiftUI
import UIKit
import ImageIO
import CryptoKit

/// Which physical print a card image should show.
struct PrintSpec: Hashable, Sendable {
    var cardName: String
    var setCode: String     // "MP22-EN257"
    var rarity: String      // "Prismatic Secret Rare"
    var printing: String    // "1st Edition" / "Unlimited" / "Limited"
    var language: String    // "en", "de", …

    init?(item: CollectionItem) {
        guard !item.setCode.isEmpty else { return nil }
        cardName = item.cardName
        setCode = item.setCode
        rarity = item.rarity
        printing = item.printing
        language = item.language
    }

    var cacheKey: String { [cardName, setCode.uppercased(), rarity, printing, language].joined(separator: "|") }
}

/// Scans of each print (set, rarity, edition, language) from Yugipedia, e.g.
/// `AshBlossomJoyousSpring-MACR-EN-ScR-1E.png`. YGOPRODeck only has one image per card, so foils and
/// different set printings look the same there.
///
/// Each print is looked up once (one API request), downloaded once, scaled down on the phone and kept on
/// disk; "not on Yugipedia" answers are remembered for two weeks.
actor PrintImageStore {
    static let shared = PrintImageStore()
    static let enabledKey = "printImages"

    private struct Lookup: Codable {
        var url: String     // "" = no image found
        var checked: Date
    }

    private let directory: URL
    private let indexFile: URL
    private var lookups: [String: Lookup] = [:]
    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private var nextRequest = Date.distantPast

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let dir = base.appendingPathComponent("print-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var d = dir
        try? d.setResourceValues(values)
        directory = dir
        indexFile = dir.appendingPathComponent("lookups.json")
        if let data = try? Data(contentsOf: indexFile),
           let saved = try? JSONDecoder().decode([String: Lookup].self, from: data) {
            lookups = saved
        }
    }

    nonisolated static func memoryKey(_ spec: PrintSpec) -> String { "print:" + spec.cacheKey }

    nonisolated private static func fileName(_ spec: PrintSpec) -> String {
        SHA256.hash(data: Data(spec.cacheKey.utf8)).map { String(format: "%02x", $0) }.joined() + ".jpg"
    }

    func image(for spec: PrintSpec) async -> UIImage? {
        let memKey = Self.memoryKey(spec)
        if let mem = MemoryImageCache.shared.get(memKey) { return mem }
        if let task = inflight[spec.cacheKey] { return await task.value }
        let task = Task<UIImage?, Never> { await self.load(spec) }
        inflight[spec.cacheKey] = task
        let result = await task.value
        inflight[spec.cacheKey] = nil
        if let result { MemoryImageCache.shared.set(memKey, result) }
        return result
    }

    private func load(_ spec: PrintSpec) async -> UIImage? {
        let file = directory.appendingPathComponent(Self.fileName(spec))
        if let data = try? Data(contentsOf: file), let img = UIImage(data: data) {
            return img.preparingForDisplay() ?? img
        }
        let urlString: String
        if let known = lookups[spec.cacheKey],
           !known.url.isEmpty || Date().timeIntervalSince(known.checked) < 14 * 86_400 {
            urlString = known.url
        } else {
            urlString = await lookUp(spec) ?? ""
            lookups[spec.cacheKey] = Lookup(url: urlString, checked: Date())
            saveLookups()
        }
        guard !urlString.isEmpty, let url = URL(string: urlString) else { return nil }
        await politePause()
        guard let (data, response) = try? await URLSession.shared.data(for: Self.request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let small = Self.downscale(data, maxPixel: 720) else { return nil }
        try? small.write(to: file, options: .atomic)
        guard let img = UIImage(data: small) else { return nil }
        return img.preparingForDisplay() ?? img
    }

    // MARK: Yugipedia lookup

    /// "Ash Blossom & Joyous Spring" → "AshBlossomJoyousSpring", "Maxx \"C\"" → "MaxxC".
    nonisolated static func wikiName(_ name: String) -> String {
        let folded = name.folding(options: [.diacriticInsensitive], locale: Locale(identifier: "en_US"))
        return String(folded.unicodeScalars.filter { $0.isASCII && CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }

    nonisolated static func rarityCode(_ rarity: String) -> String? {
        let map: [String: String] = [
            "common": "C", "short print": "SP", "super short print": "SSP", "rare": "R", "super rare": "SR",
            "ultra rare": "UR", "ultimate rare": "UtR", "secret rare": "ScR", "prismatic secret rare": "PScR",
            "starlight rare": "StR", "collector's rare": "CR", "collectors rare": "CR",
            "quarter century secret rare": "QCScR", "platinum secret rare": "PlScR", "ghost rare": "GR",
            "gold rare": "GUR", "premium gold rare": "PGR", "gold secret rare": "GScR", "ghost/gold rare": "GGR",
            "platinum rare": "PlR", "mosaic rare": "MSR", "shatterfoil rare": "SHR", "starfoil rare": "SFR",
            "ultra rare (pharaoh's rare)": "UR", "ultra parallel rare": "UPR", "super parallel rare": "SPR",
            "parallel rare": "PR", "duel terminal parallel common": "DNPR", "10000 secret rare": "10000ScR",
            "ultimate leo rare": "ULR", "starlight": "StR"
        ]
        return map[rarity.lowercased()]
    }

    nonisolated static func editionCode(_ printing: String) -> String {
        switch printing.lowercased() {
        case "unlimited": return "UE"
        case "limited": return "LE"
        default: return "1E"
        }
    }

    nonisolated static func languageCode(_ language: String) -> String {
        switch language.lowercased() {
        case "es", "sp": return "SP"
        case "ja", "jp": return "JP"
        case "ko", "kr": return "KR"
        default: return language.uppercased()
        }
    }

    /// One request lists every scan of the card in that set; the best match by language, rarity and
    /// edition wins.
    private func lookUp(_ spec: PrintSpec) async -> String? {
        let prefix = Self.wikiName(spec.cardName) + "-" + SetCode.prefix(spec.setCode) + "-"
        var comps = URLComponents(string: "https://yugipedia.com/api.php")!
        comps.queryItems = [
            .init(name: "action", value: "query"), .init(name: "generator", value: "allimages"),
            .init(name: "gaiprefix", value: prefix), .init(name: "gailimit", value: "50"),
            .init(name: "prop", value: "imageinfo"), .init(name: "iiprop", value: "url"),
            .init(name: "format", value: "json")
        ]
        guard let url = comps.url else { return nil }
        await politePause()
        guard let (data, response) = try? await URLSession.shared.data(for: Self.request(url)),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let pages = (json["query"] as? [String: Any])?["pages"] as? [String: Any] else { return nil }
        var files: [(name: String, url: String)] = []
        for case let page as [String: Any] in pages.values {
            guard let title = page["title"] as? String,
                  let info = (page["imageinfo"] as? [[String: Any]])?.first,
                  let u = info["url"] as? String else { continue }
            files.append((title.replacingOccurrences(of: "File:", with: ""), u))
        }
        return Self.bestFile(files, prefix: prefix, spec: spec)
    }

    nonisolated static func bestFile(_ files: [(name: String, url: String)], prefix: String, spec: PrintSpec) -> String? {
        let lang = languageCode(spec.language)
        let rarity = rarityCode(spec.rarity)
        let edition = editionCode(spec.printing)
        var best: (score: Int, url: String)?
        for f in files where f.name.hasPrefix(prefix) {
            var rest = String(f.name.dropFirst(prefix.count))
            if let dot = rest.lastIndex(of: ".") { rest = String(rest[..<dot]) }
            let parts = rest.split(separator: "-").map(String.init)
            // Proxies, video-game renders and bare artwork are not card scans.
            if parts.contains(where: { ["OP", "VG", "artwork", "NC"].contains($0) }) { continue }
            var score = 0
            if parts.first == lang { score += 8 } else if parts.first == "EN" { score += 4 } else { score -= 4 }
            if let rarity, parts.contains(rarity) { score += 5 } else if rarity != nil { score -= 3 }
            if parts.contains(edition) { score += 2 }
            score -= max(0, parts.count - 3)   // "-C", "-L" variants: prefer the plain scan
            if best == nil || score > best!.score { best = (score, f.url) }
        }
        return best?.url
    }

    nonisolated private static func request(_ url: URL) -> URLRequest {
        var r = URLRequest(url: url)
        r.setValue("DuelVault/1.0 (personal iOS card collection app)", forHTTPHeaderField: "User-Agent")
        r.timeoutInterval = 30
        return r
    }

    /// At most ~2 requests per second to Yugipedia.
    private func politePause() async {
        let now = Date()
        let slot = max(now, nextRequest)
        nextRequest = slot.addingTimeInterval(0.5)
        let delay = slot.timeIntervalSince(now)
        if delay > 0 { try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000)) }
    }

    private func saveLookups() {
        if let data = try? JSONEncoder().encode(lookups) { try? data.write(to: indexFile, options: .atomic) }
    }

    nonisolated static func downscale(_ data: Data, maxPixel: Int) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel
        ]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.85)
    }
}

/// Card image for a collection stack: shows the scan of that exact print when Yugipedia has one,
/// otherwise (and while loading) the normal YGOPRODeck image.
struct PrintCardArt: View {
    let cardId: Int
    let spec: PrintSpec?
    var kind: CardImageKind = .small

    @AppStorage(PrintImageStore.enabledKey) private var enabled = true
    @State private var printImage: UIImage?

    init(cardId: Int, spec: PrintSpec?, kind: CardImageKind = .small) {
        self.cardId = cardId
        self.spec = spec
        self.kind = kind
        _printImage = State(initialValue: spec.flatMap { MemoryImageCache.shared.get(PrintImageStore.memoryKey($0)) })
    }

    var body: some View {
        Group {
            if enabled, let printImage {
                Image(uiImage: printImage)
                    .resizable()
                    .aspectRatio(contentMode: .fill)
                    .aspectRatio(421.0 / 614.0, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            } else {
                CardArt(cardId: cardId, kind: kind)
            }
        }
        .task(id: enabled ? spec : nil) {
            guard enabled, let spec else { printImage = nil; return }
            printImage = await PrintImageStore.shared.image(for: spec)
        }
    }
}
