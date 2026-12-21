import AVFoundation
import SwiftUI

// The trailer feed on the Apple TV (Fire TV's TrailersActivity): one title
// after another, full screen, in a mix (For you, Comedy, Documentary…).
// Swipe or press up and down to flip; a clip that ends moves on by itself.
// Watch opens the title's page, ＋ puts it on My List, 👎 means Not
// interested. The mix and the title you were on are kept on this Apple TV.
//
// tvOS lets no app play YouTube inside it, so the Apple TV plays clips Cue
// cuts from each title instead (GET /api/watch/trailers/{mix}?clips=1). A
// title whose clip isn't made yet is passed over and comes back once it is;
// the clip after the one playing is loaded on a second player, so a flip
// starts at once.

struct TrailerMix: Decodable, Hashable, Identifiable, Sendable {
    let key: String
    let title: String
    let from: String
    let to: String
    var id: String { key }
}

struct TrailerItem: Decodable, Hashable, Identifiable, Sendable {
    let card: WatchCard
    let clip: String?
    let pending: Bool
    var inList: Bool
    var id: String { "\(card.kind)-\(card.tmdbId)" }

    enum CodingKeys: String, CodingKey { case clip, pending, inList }

    init(from decoder: Decoder) throws {
        card = try WatchCard(from: decoder)
        let c = try decoder.container(keyedBy: CodingKeys.self)
        clip = try c.decodeIfPresent(String.self, forKey: .clip)
        pending = try c.decodeIfPresent(Bool.self, forKey: .pending) ?? false
        inList = try c.decodeIfPresent(Bool.self, forKey: .inList) ?? false
    }
}

private struct TrailerMixes: Decodable, Sendable { let mixes: [TrailerMix] }
private struct TrailerFeedData: Decodable, Sendable { let items: [TrailerItem] }

extension Color {
    // "#RRGGBB", as the server gives the mixes' colours.
    init(hex: String) {
        var v: UInt64 = 0
        Scanner(string: hex.trimmingCharacters(in: CharacterSet(charactersIn: "#"))).scanHexInt64(&v)
        self.init(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
    }
}

@MainActor
struct TrailersView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    // Watch: the title to open once the feed has closed.
    var open: (WatchCard) -> Void = { _ in }

    @State private var mixes: [TrailerMix] = []
    @State private var mix = UserDefaults.standard.string(forKey: "trailers.mix") ?? "for-you"
    @State private var items: [TrailerItem] = []
    @State private var at = 0
    @State private var loading = true
    @State private var problem = ""
    @State private var picking = false
    @State private var note = ""
    @State private var showing = false // the clip's first frame is up
    @StateObject private var players = ClipPlayers()
    @FocusState private var watchFocused: Bool

    private var current: TrailerItem? { items.indices.contains(at) ? items[at] : nil }
    private var thisMix: TrailerMix? { mixes.first { $0.key == mix } }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.black.ignoresSafeArea()
            if let c = current {
                Artwork(url: c.card.backdropUrl, quiet: true)
                    .ignoresSafeArea()
                    .opacity(showing ? 0 : 1)
                    .animation(.easeOut(duration: 0.3), value: showing)
            }
            PlayerLayerView(player: players.front, fill: true)
                .ignoresSafeArea()
                .opacity(showing ? 1 : 0)
                .animation(.easeOut(duration: 0.3), value: showing)
            LinearGradient(stops: [.init(color: .clear, location: 0.45), .init(color: .black.opacity(0.9), location: 1)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)

            VStack(alignment: .leading, spacing: 18) {
                HStack(spacing: 14) {
                    Text((thisMix?.title ?? "Trailers").uppercased())
                        .font(.system(size: 22, weight: .bold)).tracking(2)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background(LinearGradient(colors: [Color(hex: thisMix?.from ?? "#333333"), Color(hex: thisMix?.to ?? "#000000")],
                                                   startPoint: .leading, endPoint: .trailing))
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    if !items.isEmpty {
                        Text("\(at + 1) of \(items.count)").font(.system(size: 22)).foregroundStyle(.white.opacity(0.7))
                    }
                }
                if let c = current {
                    Text(c.card.title).font(.system(size: 64, weight: .bold)).lineLimit(2)
                    Text(facts(c.card)).font(.system(size: 24, weight: .medium)).foregroundStyle(.white.opacity(0.8))
                    if let o = c.card.overview, !o.isEmpty {
                        Text(o).font(.system(size: 24)).foregroundStyle(.white.opacity(0.85)).lineLimit(2)
                            .frame(maxWidth: 1100, alignment: .leading)
                    }
                }
                HStack(spacing: 24) {
                    Button { if let c = current { dismiss(); open(c.card) } } label: { Label("Watch", systemImage: "play.fill") }
                        .buttonStyle(PillStyle(primary: true))
                        .focused($watchFocused)
                    Button { toggleList() } label: {
                        Label(current?.inList == true ? "On My List" : "My List", systemImage: current?.inList == true ? "checkmark" : "plus")
                    }
                    .buttonStyle(PillStyle())
                    Button { notInterested() } label: { Label("Not interested", systemImage: "hand.thumbsdown") }
                        .buttonStyle(PillStyle())
                    Button { picking = true } label: { Label(thisMix.map { "Mix: \($0.title)" } ?? "Mixes", systemImage: "square.stack") }
                        .buttonStyle(PillStyle())
                }
                .onMoveCommand { d in
                    if d == .down { flip(1) } else if d == .up { flip(-1) }
                }
                Text("Swipe up or down for more").font(.system(size: 20)).foregroundStyle(.white.opacity(0.55))
            }
            .padding(.leading, Look.gutter)
            .padding(.bottom, 60)

            if loading {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            } else if !problem.isEmpty {
                Text(problem).font(.system(size: 30)).padding(30)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 20))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            if !note.isEmpty {
                Text(note).font(.system(size: 24, weight: .semibold)).padding(.horizontal, 24).padding(.vertical, 14)
                    .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 14))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    .padding(50)
            }
        }
        .onPlayPauseCommand { players.toggle() }
        .onExitCommand { dismiss() }
        .confirmationDialog("Mixes", isPresented: $picking) {
            ForEach(mixes) { m in
                Button(m.title) { if m.key != mix { mix = m.key } }
            }
        }
        .task { mixes = (try? await cue.get("/api/watch/trailers") as TrailerMixes)?.mixes ?? [] }
        .task(id: mix) { await load() }
        .task(id: mix) { await keepAsking() }
        .onChange(of: current?.id) { _, _ in play() }
        .onReceive(NotificationCenter.default.publisher(for: .AVPlayerItemDidPlayToEndTime)) { n in
            if (n.object as? AVPlayerItem) === players.front.currentItem { flip(1) }
        }
        .onReceive(players.$firstFrame) { showing = $0 }
        .onDisappear { players.stop() }
        .onChange(of: note) { _, n in
            guard !n.isEmpty else { return }
            Task { try? await Task.sleep(for: .seconds(2.2)); if note == n { note = "" } }
        }
    }

    private func facts(_ c: WatchCard) -> String {
        var f: [String] = []
        if let r = c.rating, r > 0 { f.append(String(format: "★ %.1f", r)) }
        if let y = c.year { f.append(String(y)) }
        f.append(c.kind == "tv" ? "Series" : "Film")
        return f.joined(separator: "   ")
    }

    // The mix, opening on the title last seen in it (or the first ready one).
    private func load() async {
        loading = true
        problem = ""
        UserDefaults.standard.set(mix, forKey: "trailers.mix")
        do {
            let feed: TrailerFeedData = try await cue.get("/api/watch/trailers/\(mix)?clips=1")
            items = feed.items
            let saved = UserDefaults.standard.string(forKey: "trailers.at.\(mix)")
            at = items.firstIndex { $0.id == saved } ?? (items.firstIndex { $0.clip != nil } ?? 0)
            if items.isEmpty { problem = "No clips in this mix yet. Cue is making them; try again in a few minutes." }
        } catch is CancellationError {
            return
        } catch {
            problem = (error as? CueError)?.message ?? "Couldn't load the trailers."
        }
        loading = false
        play()
        watchFocused = true
    }

    // While the feed is open, Cue is asked again every few seconds: clips
    // made since come in, and the next ones keep being made.
    private func keepAsking() async {
        while !Task.isCancelled {
            try? await Task.sleep(for: .seconds(6))
            guard !Task.isCancelled, !loading else { continue }
            guard let feed: TrailerFeedData = try? await cue.get("/api/watch/trailers/\(mix)?clips=1&at=\(at)") else { continue }
            let byId = Dictionary(feed.items.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let before = current?.id
            items = items.compactMap { byId[$0.id] }
            if let b = before, let i = items.firstIndex(where: { $0.id == b }) { at = i }
            if current?.clip != nil && !showing { play() }
            players.preload(next(after: at).flatMap { url(for: $0) }, cue: cue)
        }
    }

    private func url(for item: TrailerItem) -> URL? { item.clip.flatMap { cue.url($0) } }

    // The next title whose clip is ready, going by steps of `by`.
    private func next(after i: Int, by: Int = 1) -> TrailerItem? {
        guard !items.isEmpty else { return nil }
        var j = i
        for _ in 0..<items.count {
            j = (j + by + items.count) % items.count
            if items[j].clip != nil { return items[j] }
        }
        return nil
    }

    private func flip(_ by: Int) {
        guard let n = next(after: at, by: by), let i = items.firstIndex(of: n) else { return }
        at = i
    }

    private func play() {
        guard let c = current else { return }
        UserDefaults.standard.set(c.id, forKey: "trailers.at.\(mix)")
        players.show(url(for: c), cue: cue)
        players.preload(next(after: at).flatMap { url(for: $0) }, cue: cue)
    }

    private func toggleList() {
        guard let c = current else { return }
        let on = !c.inList
        items[at].inList = on
        note = on ? "Added to My List" : "Taken off My List"
        Task { try? await cue.setInList(c.card.kind, c.card.tmdbId, on) }
    }

    private func notInterested() {
        guard let c = current else { return }
        Task { try? await cue.setThumb(c.card.kind, c.card.tmdbId, "down") }
        note = "You won't see \(c.card.title) again"
        items.remove(at: at)
        if !items.isEmpty { at = at % items.count }
        play()
    }
}

// The two players: the one on screen and the one with the next clip loaded.
@MainActor
final class ClipPlayers: ObservableObject {
    private(set) var front = AVPlayer()
    private var back = AVPlayer()
    private var backURL: URL?
    private var frontURL: URL?
    private var watch: NSKeyValueObservation?
    @Published var firstFrame = false

    func show(_ url: URL?, cue: Cue) {
        guard let url else {
            front.pause()
            firstFrame = false
            return
        }
        if url == frontURL { front.play(); return }
        firstFrame = false
        if url == backURL {
            swap(&front, &back)
            swap(&frontURL, &backURL)
            back.pause()
        } else {
            front.replaceCurrentItem(with: AVPlayerItem(asset: SystemPlayer.asset(url, cue: cue)))
            frontURL = url
        }
        objectWillChange.send()
        let p = front
        watch = p.observe(\.timeControlStatus, options: [.initial, .new]) { [weak self] player, _ in
            Task { @MainActor in
                if player.timeControlStatus == .playing, self?.front === player { self?.firstFrame = true }
            }
        }
        p.seek(to: .zero)
        p.play()
    }

    func preload(_ url: URL?, cue: Cue) {
        guard let url, url != backURL, url != frontURL else { return }
        back.pause()
        back.replaceCurrentItem(with: AVPlayerItem(asset: SystemPlayer.asset(url, cue: cue)))
        backURL = url
    }

    func toggle() {
        if front.timeControlStatus == .paused { front.play() } else { front.pause() }
    }

    func stop() {
        watch = nil
        front.pause()
        back.pause()
        front.replaceCurrentItem(with: nil)
        back.replaceCurrentItem(with: nil)
        frontURL = nil
        backURL = nil
    }
}
