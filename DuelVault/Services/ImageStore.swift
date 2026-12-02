import SwiftUI
import UIKit
import CryptoKit

enum CardImageKind {
    case small, full, cropped

    func url(for cardId: Int) -> URL {
        switch self {
        case .small: return URL(string: "https://images.ygoprodeck.com/images/cards_small/\(cardId).jpg")!
        case .full: return URL(string: "https://images.ygoprodeck.com/images/cards/\(cardId).jpg")!
        case .cropped: return URL(string: "https://images.ygoprodeck.com/images/cards_cropped/\(cardId).jpg")!
        }
    }
}

/// Thread-safe memory cache (NSCache is thread-safe).
final class MemoryImageCache: @unchecked Sendable {
    static let shared = MemoryImageCache()
    private let cache = NSCache<NSString, UIImage>()

    init() { cache.countLimit = 600 }

    func get(_ key: String) -> UIImage? { cache.object(forKey: key as NSString) }
    func set(_ key: String, _ image: UIImage) { cache.setObject(image, forKey: key as NSString) }
}

/// Spaces out network requests: YGOPRODeck blocks clients that exceed 20 requests per second.
actor RequestThrottle {
    static let shared = RequestThrottle()
    private var nextSlot = Date.distantPast
    private let interval: TimeInterval = 0.1   // max ~10 image downloads per second

    func waitForSlot() async {
        let now = Date()
        let slot = max(now, nextSlot)
        nextSlot = slot.addingTimeInterval(interval)
        let delay = slot.timeIntervalSince(now)
        if delay > 0 {
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
        }
    }
}

/// Downloads each card image once and keeps it on disk (YGOPRODeck asks apps to store images
/// locally instead of hotlinking them).
actor ImageStore {
    static let shared = ImageStore()

    private var inflight: [String: Task<UIImage?, Never>] = [:]
    private let directory: URL

    init() {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        var dir = base.appendingPathComponent("card-images", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? dir.setResourceValues(values)
        directory = dir
    }

    nonisolated static func key(for url: URL) -> String {
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    func image(for url: URL) async -> UIImage? {
        let key = Self.key(for: url)
        if let mem = MemoryImageCache.shared.get(key) { return mem }
        if let task = inflight[key] { return await task.value }

        let file = directory.appendingPathComponent(key + ".jpg")
        let task = Task<UIImage?, Never>.detached(priority: .utility) {
            if let data = try? Data(contentsOf: file), let img = UIImage(data: data) {
                return img.preparingForDisplay() ?? img
            }
            await RequestThrottle.shared.waitForSlot()
            guard let result = try? await URLSession.shared.data(from: url) else { return nil }
            let data = result.0
            guard (result.1 as? HTTPURLResponse)?.statusCode == 200,
                  let img = UIImage(data: data) else { return nil }
            try? data.write(to: file, options: .atomic)
            return img.preparingForDisplay() ?? img
        }
        inflight[key] = task
        let result = await task.value
        inflight[key] = nil
        if let result { MemoryImageCache.shared.set(key, result) }
        return result
    }
}

/// Card artwork view with disk + memory caching.
struct CardImage: View {
    let cardId: Int
    var kind: CardImageKind = .small
    var contentMode: ContentMode = .fit

    @State private var image: UIImage?

    init(cardId: Int, kind: CardImageKind = .small, contentMode: ContentMode = .fit) {
        self.cardId = cardId
        self.kind = kind
        self.contentMode = contentMode
        _image = State(initialValue: CardImage.cachedImage(cardId: cardId, kind: kind))
    }

    /// The image from memory; a large image falls back to the small one (usually already loaded by a grid)
    /// so a detail screen doesn't show an empty frame while the big file downloads.
    private static func cachedImage(cardId: Int, kind: CardImageKind) -> UIImage? {
        if let exact = MemoryImageCache.shared.get(ImageStore.key(for: kind.url(for: cardId))) { return exact }
        guard kind == .full else { return nil }
        return MemoryImageCache.shared.get(ImageStore.key(for: CardImageKind.small.url(for: cardId)))
    }

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                RoundedRectangle(cornerRadius: 4)
                    .fill(Color.white.opacity(0.06))
                    .overlay(
                        Image(systemName: "rectangle.portrait")
                            .font(.title3)
                            .foregroundStyle(.white.opacity(0.15))
                    )
            }
        }
        .task(id: cardId) {
            guard cardId > 0 else { image = nil; return }
            let url = kind.url(for: cardId)
            if let mem = MemoryImageCache.shared.get(ImageStore.key(for: url)) {
                image = mem
                return
            }
            image = CardImage.cachedImage(cardId: cardId, kind: kind)
            if let loaded = await ImageStore.shared.image(for: url) {
                image = loaded
            } else if image == nil, kind == .full {
                // Big image failed (offline, rate limit): show the small one rather than nothing.
                image = await ImageStore.shared.image(for: CardImageKind.small.url(for: cardId))
            }
        }
    }
}

/// Standard card-shaped image (421 x 614).
struct CardArt: View {
    let cardId: Int
    var kind: CardImageKind = .small

    var body: some View {
        CardImage(cardId: cardId, kind: kind, contentMode: .fill)
            .aspectRatio(421.0 / 614.0, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            .contentShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
    }
}
