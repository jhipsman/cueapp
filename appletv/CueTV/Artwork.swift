import SwiftUI
import UIKit
import ImageIO

private struct ArtworkRequest: Hashable {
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

// URLCache keeps encoded responses. This small second cache lets a row
// scroll back into view without decoding the same posters again. One actor
// serializes ImageIO work away from the main actor, with up to four fetches.
private actor ArtworkStore {
    static let shared = ArtworkStore()

    private struct Load {
        let headers: [String: String]
        var viewers: [UUID: CheckedContinuation<UIImage?, Never>] = [:]
        var task: Task<Void, Never>?
    }

    private let decoded = NSCache<NSString, UIImage>()
    private var loads: [ArtworkRequest: Load] = [:]
    private var waiting: [ArtworkRequest] = []
    private var active = 0

    private init() {
        decoded.totalCostLimit = 48 << 20
        decoded.countLimit = 128
    }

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

// Guide rows and On Now share the same bounded queue as poster artwork.
// A private channel image belongs to one signed-in profile session.
@MainActor
struct Logo: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.displayScale) private var scale
    let channel: Channel
    @State private var loaded: (request: ArtworkRequest, image: UIImage)?

    var body: some View {
        let path = channel.logo.flatMap { $0.hasPrefix("/") ? cue.url($0)?.absoluteString : nil }
        let request = ArtworkRequest(path, edge: 120, scale: scale, session: cue.sessionID)
        ZStack {
            RoundedRectangle(cornerRadius: 10).fill(Color.white.opacity(0.08))
            if let loaded, loaded.request == request {
                Image(uiImage: loaded.image).resizable().scaledToFit().padding(8)
            } else {
                Text(String(channel.name.prefix(3)).uppercased()).font(.caption.weight(.heavy)).foregroundStyle(.white)
            }
        }
        .task(id: request) {
            guard let request, request.session == cue.sessionID else { loaded = nil; return }
            if let image = await ArtworkStore.shared.image(request, headers: cue.headers),
               !Task.isCancelled, request.session == cue.sessionID {
                loaded = (request, image)
            }
        }
        .onDisappear { loaded = nil }
    }
}

// A lazy stack can keep a disappeared card's state. Release its strong
// reference so only the cost-limited cache keeps offscreen pictures.
@MainActor
struct ArtworkImage<Content: View>: View {
    let url: String?
    let edge: CGFloat
    var card = false
    @ViewBuilder var content: (Image?) -> Content
    @Environment(\.displayScale) private var scale
    @Environment(\.accessibilityReduceMotion) private var still
    @State private var loaded: (request: ArtworkRequest, image: UIImage)?

    var body: some View {
        let request = ArtworkRequest(url, edge: edge, scale: scale, card: card)
        ZStack {
            if let loaded, loaded.request == request {
                content(Image(uiImage: loaded.image))
            } else {
                content(nil)
            }
        }
        .animation(still || card ? nil : .easeOut(duration: 0.18), value: loaded?.request)
        .task(id: request) {
            guard let request else { loaded = nil; return }
            guard request != loaded?.request else { return }
            loaded = nil
            if let image = await ArtworkStore.shared.image(request), !Task.isCancelled {
                loaded = (request, image)
            }
        }
        .onDisappear { loaded = nil }
    }
}

@MainActor
struct Artwork: View {
    let url: String?
    var label: String = ""
    var quiet = false // no placeholder while it loads (a backdrop)
    var card = false

    // AVKit's Up Next preview uses the same size, decoding queue and
    // cancellation rules as the artwork on the proposal card.
    static func upNextPreview(_ url: String?) async -> UIImage? {
        guard let request = ArtworkRequest(url, edge: 520, scale: 1) else { return nil }
        return await ArtworkStore.shared.image(request)
    }

    var body: some View {
        GeometryReader { g in
            ArtworkImage(url: url, edge: max(g.size.width, g.size.height), card: card) { image in
                if let image {
                    image.resizable().scaledToFill()
                } else if quiet {
                    Color.clear
                } else {
                    plate
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
    }

    private var plate: some View {
        ZStack {
            LinearGradient(colors: [Color.white.opacity(0.10), Color.white.opacity(0.04)], startPoint: .top, endPoint: .bottom)
            if !label.isEmpty {
                Text(label).font(.caption).multilineTextAlignment(.center).foregroundStyle(.secondary).padding(12)
            }
        }
    }
}

// Let tvOS find the next link before it scrolls. Only artwork near the
// screen should compete for the four download slots and decoded cache.
@MainActor
private struct PosterArtwork: View {
    let url: String?
    @State private var nearby = false

    var body: some View {
        let area = UIScreen.main.bounds.insetBy(dx: -512, dy: -460)
        Artwork(url: nearby ? url : nil, card: true)
            .onGeometryChange(for: Bool.self) { proxy in
                proxy.frame(in: .global).intersects(area)
            } action: { visible in
                nearby = visible
            }
    }
}

// A card as on Fire TV: the poster (or, wide, Continue Watching's picture)
// with rounded corners, lifting with a thin white edge when the highlight
// is on it; its name underneath, brightening and stepping down with it.
// Badges as the big streaming apps have them: what's new, a very well rated
// title's score, when one not out yet is coming.
@MainActor
struct PosterCard: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.accessibilityReduceMotion) private var still
    let card: WatchCard
    var wide = false
    // On Continue Watching and New Episodes: press and hold to take it off.
    var removable = false
    var releaseReminder = false
    // Rows share a focus binding. Standalone posters (grids, Top 10)
    // still own their own focus. Keep a single native link in both cases.
    var rowFocus: FocusState<String?>.Binding? = nil
    @FocusState private var localFocus: String?
    private var focus: FocusState<String?>.Binding { rowFocus ?? $localFocus }
    private var focused: Bool { focus.wrappedValue == card.id }
    @State private var logo: (id: String, url: String)?

    var body: some View {
        let w: CGFloat = wide ? 448 : 224
        let logoURL = card.logoUrl ?? (logo?.id == card.id ? logo?.url : nil)
        let h: CGFloat = wide ? 252 : 336
        // One focusable link owns both the artwork and caption. A short
        // Select opens the destination and a long press retains the menu.
        NavigationLink(value: card) {
            ZStack(alignment: .bottomLeading) {
                PosterArtwork(url: wide ? (card.backdropUrl ?? card.posterUrl) : card.posterUrl)
                    .frame(width: w, height: h)
                    .clipped()
                if wide {
                    LinearGradient(stops: [.init(color: .clear, location: 0.55), .init(color: .black.opacity(0.6), location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                    // A failed or slow logo must not hide the episode number.
                    ArtworkImage(url: focused ? logoURL : nil, edge: 260) { image in
                        if let image {
                            image.resizable().scaledToFit()
                                .frame(maxWidth: 260, maxHeight: 80, alignment: .bottomLeading)
                                .shadow(color: .black.opacity(0.5), radius: 8)
                                .padding(.leading, 20).padding(.bottom, 26)
                        } else if let s = card.season, let e = card.episode {
                            Chip(text: String(format: "S%02dE%02d", s, e))
                                .padding(.leading, 16).padding(.bottom, 20)
                        }
                    }
                }
                if let p = card.progress, p > 0 {
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.white.opacity(0.25))
                        Capsule().fill(cue.accentColor).frame(width: (w - 32) * min(p, 1))
                    }
                    .frame(height: 6)
                    .padding(.horizontal, 16).padding(.bottom, 10)
                }
                badges.frame(width: w, height: h, alignment: .top)
            }
            .frame(width: w, height: h)
            .background(Look.panel)
            .traceFrame(.posterImage, when: focused)
        }
        .buttonStyle(CaptionedCardStyle(scale: wide ? 1.09 : 1.11, caption: caption(width: w), poster: true))
        .accessibilityIdentifier(wide ? "poster.wide" : "poster.standard")
        .focused(focus, equals: card.id)
        .accessibilityLabel(Text(card.title + (card.episodeLine.isEmpty ? "" : ", " + card.episodeLine)))
        .contextMenu {
            if releaseReminder {
                Button {
                    Task { [session = cue.sessionID] in
                        _ = await cue.setRemind(card.kind, card.tmdbId, false, session: session)
                    }
                } label: {
                    Label("Dismiss Reminder", systemImage: "bell.slash")
                }
            }
            if removable {
                Button(role: .destructive) {
                    Task { try? await cue.hideFromContinue(card.kind, card.tmdbId) }
                } label: {
                    Label("Remove from Continue Watching", systemImage: "xmark.circle")
                }
            }
            Button {
                Task { try? await cue.setThumb(card.kind, card.tmdbId, "down") }
            } label: {
                Label("Not for Me", systemImage: "hand.thumbsdown")
            }
        }
        .zIndex(focused ? 1 : 0)
        .animation(still ? nil : Look.settle, value: focused)
        .onChange(of: focused) { _, isFocused in
            if isFocused {
                CueTrace.note(wide ? .wideFocus : .posterFocus)
            }
        }
        .task(id: wide && focused ? card.id : nil) {
            guard wide, focused, logoURL == nil else { return }
            // Skip titles passed over while holding down the remote.
            try? await Task.sleep(nanoseconds: 180_000_000)
            guard !Task.isCancelled else { return }
            let url = await cue.logo(card.kind, card.tmdbId)
            if !Task.isCancelled { logo = (card.id, url) }
        }
    }

    private func caption(width w: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(card.title)
                .font(.system(size: wide ? 24 : 22, weight: .medium))
                .foregroundStyle(.white)
                .lineLimit(1)
                .frame(width: w, alignment: .leading)
                .traceFrame(.posterTitle, when: focused)
                .padding(.top, 22)
                .opacity(focused ? 1 : 0.82)
                .offset(y: focused && !still ? 12 : 0)
            if wide, let ep = card.finishNudge ?? card.episodeTitle {
                Text(ep).font(.system(size: 20)).foregroundStyle(Look.dim).lineLimit(1)
                    .frame(width: w, alignment: .leading)
                    .traceFrame(.posterEpisode, when: focused)
                    .offset(y: focused && !still ? 12 : 0)
            }
        }
        // A film and an episode can share a lazy horizontal row. Reserve
        // the episode line so the next shelf never jumps under the remote.
        // Include the focused caption offset in the link's scroll bounds.
        .frame(width: w, height: wide ? 94 : 64, alignment: .topLeading)
    }

    private var badges: some View {
        VStack(alignment: .leading, spacing: 6) {
            if card.isNew == true {
                Chip(text: card.kind == "tv" ? "NEW EPISODE" : "NEW", bg: .white, fg: .black)
            } else if card.finishNudge != nil {
                Chip(text: "FINISH IT", bg: .white, fg: .black)
            } else if card.soon == true {
                Chip(text: card.outDate.map { "Streaming " + ComingSoonView.when($0) } ?? "COMING SOON", bg: .white.opacity(0.9), fg: .black)
            }
            if card.watched == true {
                // Seen already (a film series' films): a tick, not the score.
                Chip(text: "✓ WATCHED", bg: .white.opacity(0.9), fg: .black)
                    .frame(maxWidth: .infinity, alignment: .trailing)
            } else if !wide, let r = card.rating, r >= 8 {
                Chip(text: "★ " + String(format: "%.1f", r))
                    .frame(maxWidth: .infinity, alignment: .trailing)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
    }
}

// Lift only the image, keeping caption space in the link's layout.
struct CaptionedCardStyle<Caption: View>: ButtonStyle {
    let scale: CGFloat
    let caption: Caption
    var poster = false

    func makeBody(configuration: Configuration) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            LiftStyle(scale: scale).makeBody(configuration: configuration)
            caption
        }
        .contentShape(Rectangle())
        #if DEBUG
        .onChange(of: configuration.isPressed) { _, pressed in
            if poster && pressed { Task { @MainActor in CueTrace.note(.posterPressed) } }
        }
        #endif
    }
}

// A titled row that scrolls sideways.
@MainActor
struct CardRow: View {
    let title: String
    let items: [WatchCard]
    var wide = false
    var removable = false
    var releaseReminder = false
    var remembered: String? = nil
    var restore: String? = nil
    var onFocus: ((String) -> Void)? = nil
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @FocusState private var focused: String?
    @State private var last: String?

    private var range: Range<Int> {
        // A personal list may contain hundreds of movies. Keep more than
        // a screen of focus targets on both sides without constructing
        // every link. VoiceOver can traverse the entire accessibility tree.
        guard !voiceOver, items.count > ShelfPosition.windowSize else { return items.indices }
        let target = restore ?? focused ?? last ?? remembered
        let index = items.firstIndex { $0.id == target } ?? 0
        return ShelfPosition.window(around: index, count: items.count)
    }

    var body: some View {
        let range = self.range
        let step: CGFloat = wide ? 480 : 256
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.leading, Look.gutter + 4)
            ScrollViewReader { strip in
                ScrollView(.horizontal, showsIndicators: false) {
                    // LazyHStack can stop the focus engine at the last
                    // visible poster. Keep neighbouring native links alive.
                    HStack(alignment: .top, spacing: 32) {
                        ForEach(items[range]) { c in
                            PosterCard(card: c, wide: wide, removable: removable,
                                       releaseReminder: releaseReminder, rowFocus: $focused)
                                .id(c.id)
                        }
                    }
                    .padding(.leading, Look.gutter + CGFloat(range.lowerBound) * step)
                    .padding(.trailing, Look.gutter + CGFloat(items.count - range.upperBound) * step)
                    .padding(.top, 24)
                    .padding(.bottom, 28)
                }
                .scrollClipDisabled()
                .onChange(of: focused) { previous, next in
                    guard let next else { return }
                    // A vertical move can land on the geometrically nearest
                    // card, especially when returning from a one-card row.
                    // Never redirect a horizontal move or VoiceOver.
                    if previous == nil, !voiceOver, let target = restore ?? remembered ?? last,
                       target != next, items.contains(where: { $0.id == target }) {
                        strip.scrollTo(target)
                        focused = target
                        return
                    }
                    last = next
                    onFocus?(next)
                }
                .task(id: restore) {
                    // A newly created tab may remember a position far
                    // into My List even if a different row has focus.
                    if restore == nil, last == nil, let remembered, items.count > ShelfPosition.windowSize {
                        strip.scrollTo(remembered, anchor: .center)
                    }
                    guard let restore, items.contains(where: { $0.id == restore }) else { return }
                    if focused == restore { onFocus?(restore); return }
                    strip.scrollTo(restore)
                    await Task.yield()
                    guard !Task.isCancelled else { return }
                    focused = restore
                }
            }
        }
        .focusSection()
    }
}

// Show the title immediately. Reserve the same space while its logo loads
// so Play and the other controls stay put even on a slow connection.
@MainActor
struct TitleLogo: View {
    @EnvironmentObject var cue: Cue
    let kind: String
    let tmdbId: Int
    let title: String
    var known: String? = nil // "" when the server said there is none
    var size: CGFloat = 76
    var maxWidth: CGFloat = 760
    var maxHeight: CGFloat = 220
    @State private var logo: (id: String, url: String)?

    var body: some View {
        let id = "\(kind)-\(tmdbId)"
        let url = known ?? (logo?.id == id ? logo?.url : nil)
        ArtworkImage(url: url, edge: maxWidth) { image in
            if let image {
                image.resizable().scaledToFit()
                    .shadow(color: .black.opacity(0.5), radius: 16)
                    .accessibilityLabel(Text(title))
            } else {
                Text(title)
                    .font(.system(size: size, weight: .heavy))
                    .lineLimit(2)
                    .minimumScaleFactor(0.72)
                    .shadow(color: .black.opacity(0.5), radius: 12)
            }
        }
        .frame(width: maxWidth, height: known == "" ? nil : maxHeight, alignment: .bottomLeading)
        .task(id: known == nil ? id : nil) {
            guard known == nil else { return }
            let address = await cue.logo(kind, tmdbId)
            if !Task.isCancelled { logo = (id, address) }
        }
    }
}

// IMDb, Rotten Tomatoes and Metacritic, each with its own badge.
struct ScoresLine: View {
    let ratings: Ratings?

    var body: some View {
        HStack(spacing: 18) {
            if let s = ratings?.imdb { score("IMDb", s, Color(red: 0.96, green: 0.77, blue: 0.09), .black) }
            if let s = ratings?.rottenTomatoes { score("RT", s, Color(red: 0.98, green: 0.2, blue: 0.04), .white) }
            if let s = ratings?.metacritic { score("MC", s, Color(white: 0.25), .white) }
        }
    }

    private func score(_ badge: String, _ value: String, _ bg: Color, _ fg: Color) -> some View {
        HStack(spacing: 8) {
            Text(badge).font(.system(size: 18, weight: .black)).foregroundStyle(fg)
                .padding(.horizontal, 7).padding(.vertical, 2)
                .background(bg, in: RoundedRectangle(cornerRadius: 5))
            Text(value).font(.callout.weight(.bold))
        }
    }
}

// TintGlow: the main colour of a title's picture, glowing softly from the
// lower left of a banner, so every title brings its own mood.
struct TintGlow: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.accessibilityReduceMotion) private var still
    let kind: String
    let tmdbId: Int
    @State private var colour: Color?

    var body: some View {
        RadialGradient(colors: [(colour ?? .clear).opacity(0.45), .clear], center: .bottomLeading, startRadius: 0, endRadius: 1100)
            .blendMode(.screen)
            .allowsHitTesting(false)
            .animation(still ? nil : .easeInOut(duration: 0.8), value: colour)
            .task(id: "\(kind)-\(tmdbId)") {
                let next = await cue.colour(kind, tmdbId)
                if !Task.isCancelled { colour = next }
            }
    }
}
