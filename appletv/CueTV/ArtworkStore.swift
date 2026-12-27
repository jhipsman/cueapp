import UIKit
import ImageIO

// Loading artwork, shared by the Apple TV and iPhone apps: one bounded
// queue of fetches, decoded at the size shown, kept in a small cache.

struct ArtworkRequest: Hashable {
    let url: URL
    let pixels: Int
    let session: UUID?

    init?(_ source: String?, edge: CGFloat, scale: CGFloat, card: Bool = false, session: UUID? = nil) {
        guard var address = source, !address.isEmpty, edge > 0, edge.isFinite else { return nil }
        // Allow for the focused card's lift. Round to avoid new requests for
        // small layout changes. A backdrop and a card can share a source URL.
        let target = min(edge * scale * 1.12, 2048)
        pixels = Int(ceil(target / 64)) * 64

        // Only Cue's standard TMDB cards have known alternate sizes.
        // Never change signed, custom, logo or full-screen artwork URLs.
        if card && !address.contains("?") && !address.contains("#") {
            let base = "https://image.tmdb.org/t/p/"
            if pixels <= 384 && address.hasPrefix(base + "w500/") {
                address = base + "w342/" + address.dropFirst((base + "w500/").count)
            } else if pixels <= 780 && address.hasPrefix(base + "w1280/") {
                address = base + "w780/" + address.dropFirst((base + "w1280/").count)
            }
        }
        guard let url = URL(string: address) else { return nil }
        self.url = url
        self.session = session
    }

    var key: NSString { "\(session?.uuidString ?? ""):\(pixels):\(url.absoluteString)" as NSString }
}

// NSCache is safe to read from any thread. Views read it while they draw,
// so a picture already decoded shows in the same frame, with no placeholder.
final class DecodedArtwork: @unchecked Sendable {
    let cache = NSCache<NSString, UIImage>()

    init() {
        // Room for a few screens of posters and backdrops at 4K (a 4K poster
        // is about 1.5 MB decoded), scaled to the device and capped.
        let share = Int(min(max(ProcessInfo.processInfo.physicalMemory / 24, 64 << 20), 192 << 20))
        cache.totalCostLimit = share
        cache.countLimit = 400
    }
}

// URLCache keeps encoded responses. This second cache lets a row scroll
// back into view without decoding the same posters again. One actor
// serializes ImageIO work away from the main actor, with up to four fetches.
actor ArtworkStore {
    static let shared = ArtworkStore()
    private static let ready = DecodedArtwork()

    // A picture already decoded at this size, without waiting.
    static func cached(_ request: ArtworkRequest?) -> UIImage? {
        guard let request else { return nil }
        return ready.cache.object(forKey: request.key)
    }

    private struct Load {
        let headers: [String: String]
        var viewers: [UUID: CheckedContinuation<UIImage?, Never>] = [:]
        var task: Task<Void, Never>?
    }

    private var decoded: NSCache<NSString, UIImage> { Self.ready.cache }
    private var loads: [ArtworkRequest: Load] = [:]
    private var waiting: [ArtworkRequest] = []
    private var active = 0

    private init() {}

    func image(_ request: ArtworkRequest, headers: [String: String] = [:]) async -> UIImage? {
        if let hit = decoded.object(forKey: request.key) { return hit }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else { continuation.resume(returning: nil); return }
                if loads[request] == nil {
                    loads[request] = Load(headers: headers)
                    // A new backdrop can arrive while posters are queued.
                    waiting.insert(request, at: request.pixels > 1024 ? 0 : waiting.count)
                }
                loads[request]?.viewers[id] = continuation
                startNext()
            }
        } onCancel: {
            Task { await self.leave(request, id) }
        }
    }

    private func leave(_ request: ArtworkRequest, _ id: UUID) {
        guard let viewer = loads[request]?.viewers.removeValue(forKey: id) else { return }
        viewer.resume(returning: nil)
        if loads[request]?.viewers.isEmpty == true {
            loads.removeValue(forKey: request)?.task?.cancel()
            waiting.removeAll { $0 == request }
        }
    }

    private func startNext() {
        while active < 4, !waiting.isEmpty {
            let request = waiting.removeFirst()
            guard let headers = loads[request]?.headers else { continue }
            active += 1
            loads[request]?.task = Task {
                let image = await fetch(request, headers: headers)
                active -= 1
                // A new viewer may already be waiting for the same URL.
                if !Task.isCancelled, let load = loads.removeValue(forKey: request) {
                    if let image, let cg = image.cgImage {
                        decoded.setObject(image, forKey: request.key, cost: cg.bytesPerRow * cg.height)
                    }
                    for viewer in load.viewers.values { viewer.resume(returning: image) }
                }
                startNext()
            }
        }
    }

    private func fetch(_ request: ArtworkRequest, headers: [String: String]) async -> UIImage? {
        var query = URLRequest(url: request.url, timeoutInterval: 15)
        if request.session != nil {
            query.cachePolicy = .reloadIgnoringLocalCacheData
            query.allHTTPHeaderFields = headers
        }
        guard !Task.isCancelled, let (data, response) = try? await URLSession.shared.data(for: query),
              !Task.isCancelled else { return nil }
        if let http = response as? HTTPURLResponse, http.statusCode != 200 { return nil }
        let sourceOptions = [kCGImageSourceShouldCache: false] as CFDictionary
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: request.pixels,
            kCGImageSourceShouldCacheImmediately: true
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, sourceOptions),
              let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else { return nil }
        return UIImage(cgImage: cg)
    }
}
