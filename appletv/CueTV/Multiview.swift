import AVKit
import SwiftUI

// Multiview on the Apple TV (Fire TV's Multiview): up to nine live
// channels at once, in six layouts (two, four, one big with three, six, one
// big with five, nine). The remote moves between them. The sound follows
// the highlight, or stays on one channel (Keep the sound here). Select one
// for: watch it full screen, change it, record what's on, take it out, the
// layout, whole pictures or filling the screen, and Scenes: the channels,
// layout and sound saved to open again in one press. The last Multiview is
// kept, so it opens as it was. Play/Pause opens the highlighted channel
// full screen; Back from there comes back here.
//
// Each channel is its own connection to the provider: a channel the
// provider won't add says so. Small tiles ask for small pictures, so many
// at once stay smooth.

struct MultiviewLayout: Identifiable {
    let id: String
    let name: String
    let rects: [CGRect] // fractions of the screen

    static let third: CGFloat = 1.0 / 3

    static func grid(_ cols: Int, _ rows: Int) -> [CGRect] {
        (0..<rows).flatMap { y in
            (0..<cols).map { x in
                CGRect(x: CGFloat(x) / CGFloat(cols), y: CGFloat(y) / CGFloat(rows), width: 1 / CGFloat(cols), height: 1 / CGFloat(rows))
            }
        }
    }

    static let all: [MultiviewLayout] = {
        let t = third
        return [
            MultiviewLayout(id: "two", name: "Two", rects: [CGRect(x: 0, y: 0.25, width: 0.5, height: 0.5), CGRect(x: 0.5, y: 0.25, width: 0.5, height: 0.5)]),
            MultiviewLayout(id: "four", name: "Four", rects: grid(2, 2)),
            MultiviewLayout(id: "big3", name: "One big, three small", rects: [
                CGRect(x: 0, y: 0, width: 2 * t, height: 1),
                CGRect(x: 2 * t, y: 0, width: t, height: t), CGRect(x: 2 * t, y: t, width: t, height: t), CGRect(x: 2 * t, y: 2 * t, width: t, height: t),
            ]),
            MultiviewLayout(id: "six", name: "Six", rects: grid(3, 2)),
            MultiviewLayout(id: "big5", name: "One big, five small", rects: [
                CGRect(x: 0, y: 0, width: 2 * t, height: 2 * t),
                CGRect(x: 2 * t, y: 0, width: t, height: t), CGRect(x: 2 * t, y: t, width: t, height: t),
                CGRect(x: 0, y: 2 * t, width: t, height: t), CGRect(x: t, y: 2 * t, width: t, height: t), CGRect(x: 2 * t, y: 2 * t, width: t, height: t),
            ]),
            MultiviewLayout(id: "nine", name: "Nine", rects: grid(3, 3)),
        ]
    }()

    static func named(_ id: String) -> MultiviewLayout { all.first { $0.id == id } ?? all[0] }
}

// A Multiview kept on this Apple TV: the last one, or one saved by name.
struct MultiviewScene: Codable, Hashable {
    var name: String
    var layout: String
    var slots: [String]
    var heard: Int
    var locked: Bool
    var fill: Bool

    private static let defaults = UserDefaults.standard

    static var saved: [MultiviewScene] {
        guard let d = defaults.data(forKey: "multiview.scenes") else { return [] }
        return (try? JSONDecoder().decode([MultiviewScene].self, from: d)) ?? []
    }

    static func save(_ s: MultiviewScene) {
        let list = Array(saved.filter { $0.name != s.name }.suffix(7)) + [s]
        defaults.set(try? JSONEncoder().encode(list), forKey: "multiview.scenes")
    }

    static func delete(_ name: String) {
        defaults.set(try? JSONEncoder().encode(saved.filter { $0.name != name }), forKey: "multiview.scenes")
    }

    static var last: MultiviewScene? {
        guard let d = defaults.data(forKey: "multiview.last") else { return nil }
        return try? JSONDecoder().decode(MultiviewScene.self, from: d)
    }

    static func keepLast(_ s: MultiviewScene) {
        defaults.set(try? JSONEncoder().encode(s), forKey: "multiview.last")
    }
}

// The players, one per tile, and what each says.
@MainActor
final class MultiviewModel: ObservableObject {
    static let most = 9

    @Published var layout = MultiviewLayout.all[0]
    @Published var slots = Array(repeating: "", count: MultiviewModel.most) // channel ids
    @Published var notes = Array(repeating: "", count: MultiviewModel.most)
    @Published var players: [AVPlayer?] = Array(repeating: nil, count: MultiviewModel.most)
    @Published var heard = 0
    @Published var locked = false
    @Published var fill = false

    private var watchers: [NSKeyValueObservation?] = Array(repeating: nil, count: MultiviewModel.most)
    private var tries: [Int] = Array(repeating: 0, count: MultiviewModel.most)
    var tileSize = CGSize(width: 960, height: 540)

    func scene(_ name: String) -> MultiviewScene {
        MultiviewScene(name: name, layout: layout.id, slots: Array(slots.prefix(layout.rects.count)), heard: heard, locked: locked, fill: fill)
    }

    func apply(_ s: MultiviewScene) {
        layout = MultiviewLayout.named(s.layout)
        slots = Array(repeating: "", count: MultiviewModel.most)
        for (k, id) in s.slots.prefix(layout.rects.count).enumerated() { slots[k] = id }
        heard = min(max(s.heard, 0), layout.rects.count - 1)
        locked = s.locked
        fill = s.fill
    }

    func sound() {
        for (k, p) in players.enumerated() { p?.isMuted = k != heard }
    }

    func start(_ k: Int, channel: Channel?, cue: Cue) {
        stop(k)
        guard let ch = channel else {
            notes[k] = ""
            return
        }
        notes[k] = "Tuning in…"
        let id = ch.id
        Task {
            do {
                let play = try await cue.play(id)
                guard slots[k] == id else { return }
                var urls: [URL] = []
                if let d = play.direct, let u = URL(string: d) { urls.append(u) }
                if let u = cue.url(play.url) { urls.append(u) }
                attempt(k, urls, id: id, cue: cue)
            } catch {
                if slots[k] == id { notes[k] = "\(ch.name) won't play right now." }
            }
        }
    }

    // Plays the first address; when it fails, the next. A channel that was
    // playing and drops is asked for again (three times) before it says so.
    private func attempt(_ k: Int, _ urls: [URL], id: String, cue: Cue) {
        guard let first = urls.first else {
            notes[k] = "This one won't play alongside the others: your provider may allow fewer at once."
            return
        }
        var options: [String: Any] = [:]
        if first.host == URL(string: cue.server)?.host {
            options[AVURLAssetHTTPCookiesKey] = HTTPCookieStorage.shared.cookies ?? []
            options["AVURLAssetHTTPHeaderFieldsKey"] = cue.headers
        }
        let item = AVPlayerItem(asset: AVURLAsset(url: first, options: options))
        // A small tile asks for a small picture.
        let scale = UIScreen.main.scale
        item.preferredMaximumResolution = CGSize(width: max(tileSize.width * scale, 640), height: max(tileSize.height * scale, 360))
        item.preferredForwardBufferDuration = 4
        let rest = Array(urls.dropFirst())
        watchers[k]?.invalidate()
        watchers[k] = item.observe(\.status, options: [.new]) { [weak self] item, _ in
            Task { @MainActor in
                guard let self, self.slots[k] == id else { return }
                switch item.status {
                case .readyToPlay:
                    self.notes[k] = ""
                    self.tries[k] = 0
                case .failed:
                    self.attempt(k, rest, id: id, cue: cue)
                default: break
                }
            }
        }
        let p = players[k] ?? AVPlayer()
        p.replaceCurrentItem(with: item)
        p.isMuted = k != heard
        p.automaticallyWaitsToMinimizeStalling = true
        players[k] = p
        p.play()
        NotificationCenter.default.addObserver(forName: AVPlayerItem.failedToPlayToEndTimeNotification, object: item, queue: .main) { [weak self] _ in
            Task { @MainActor in
                guard let self, self.slots[k] == id, self.tries[k] < 3 else { return }
                self.tries[k] += 1
                self.notes[k] = "Reconnecting…"
                try? await Task.sleep(for: .seconds(2 * self.tries[k]))
                if self.slots[k] == id { self.attempt(k, [first], id: id, cue: cue) }
            }
        }
    }

    func stop(_ k: Int) {
        watchers[k]?.invalidate()
        watchers[k] = nil
        players[k]?.pause()
        players[k]?.replaceCurrentItem(with: nil)
        players[k] = nil
    }

    func stopAll() {
        for k in 0..<MultiviewModel.most { stop(k) }
    }
}

@MainActor
struct MultiviewView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    let channels: [Channel]
    @StateObject private var mv = MultiviewModel()
    @FocusState private var focus: Int?
    @State private var menuFor: Int?
    @State private var picking: Int?
    @State private var choosingLayout = false
    @State private var scenes = false
    @State private var full: Channel?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(header)
                .font(.system(size: 24, weight: .medium)).foregroundStyle(Look.dim)
                .padding(.horizontal, 60).padding(.top, 30).padding(.bottom, 14)
            GeometryReader { geo in
                let areaW = min(geo.size.width, geo.size.height * 16 / 9)
                let areaH = areaW * 9 / 16
                let x0 = (geo.size.width - areaW) / 2
                let y0 = (geo.size.height - areaH) / 2
                ZStack(alignment: .topLeading) {
                    ForEach(Array(mv.layout.rects.enumerated()), id: \.offset) { k, r in
                        tile(k)
                            .frame(width: r.width * areaW - 8, height: r.height * areaH - 8)
                            .offset(x: x0 + r.minX * areaW + 4, y: y0 + r.minY * areaH + 4)
                    }
                }
                .onAppear { mv.tileSize = CGSize(width: areaW / 3, height: areaH / 3) }
            }
        }
        .background(Color.black.ignoresSafeArea())
        .onAppear(perform: open)
        .onDisappear {
            if mv.slots.contains(where: { !$0.isEmpty }) { MultiviewScene.keepLast(mv.scene("Last Multiview")) }
            mv.stopAll()
        }
        .onChange(of: focus) { _, k in
            guard let k, !mv.locked else { return }
            mv.heard = k
            mv.sound()
        }
        .onPlayPauseCommand {
            if let k = focus, let ch = channel(mv.slots[k]) { watchFull(ch) }
        }
        .confirmationDialog(menuTitle, isPresented: Binding(get: { menuFor != nil }, set: { if !$0 { menuFor = nil } }), titleVisibility: .visible) {
            if let k = menuFor { menu(k) }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Layout", isPresented: $choosingLayout, titleVisibility: .visible) {
            ForEach(MultiviewLayout.all) { l in
                Button((l.id == mv.layout.id ? "✓ " : "") + l.name) { setLayout(l) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .confirmationDialog("Scenes", isPresented: $scenes, titleVisibility: .visible) {
            Button("Save this as a scene") {
                let name = sceneName
                MultiviewScene.save(mv.scene(name))
                cue.say("Saved \"\(name)\". Scenes opens it again.")
            }
            ForEach(MultiviewScene.saved, id: \.self) { s in
                Button("Open \"\(s.name)\" (\(MultiviewLayout.named(s.layout).name))") { openScene(s) }
            }
            ForEach(MultiviewScene.saved, id: \.self) { s in
                Button("Delete \"\(s.name)\"", role: .destructive) { MultiviewScene.delete(s.name) }
            }
            Button("Cancel", role: .cancel) {}
        }
        .sheet(item: Binding(get: { picking.map { Slot(k: $0) } }, set: { picking = $0?.k })) { s in
            ChannelPicker(channels: channels.filter { !mv.slots.prefix(mv.layout.rects.count).contains($0.id) }) { ch in
                picking = nil
                mv.slots[s.k] = ch.id
                mv.start(s.k, channel: ch, cue: cue)
                if !mv.locked { mv.heard = s.k }
                mv.sound()
            }
        }
        .fullScreenCover(item: $full, onDismiss: startAll) { ch in
            PlayerScreen(channel: ch).environmentObject(cue)
        }
        .cueNotices()
    }

    private struct Slot: Identifiable { let k: Int; var id: Int { k } }

    // ---- A tile

    @ViewBuilder private func tile(_ k: Int) -> some View {
        let ch = channel(mv.slots[k])
        Button { if ch == nil { picking = k } else { menuFor = k } } label: {
            ZStack(alignment: .bottomLeading) {
                Color(rgb: 0x111216)
                if let p = mv.players[k] {
                    PlayerLayerView(player: p, fill: mv.fill)
                }
                if !mv.notes[k].isEmpty || ch == nil {
                    Text(ch == nil ? "＋\nAdd a channel" : mv.notes[k])
                        .font(.system(size: 22)).foregroundStyle(Color(rgb: 0xC7C8CC))
                        .multilineTextAlignment(.center).padding(20)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                if let ch {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ch.num > 0 ? "\(ch.num)  \(ch.name)" : ch.name).font(.system(size: 20, weight: .semibold))
                        if let now = ch.now { Text(now.title).font(.system(size: 18)).foregroundStyle(.white.opacity(0.8)) }
                    }
                    .lineLimit(1)
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(LinearGradient(colors: [.black.opacity(0.8), .clear], startPoint: .bottom, endPoint: .top))
                }
                if k == mv.heard && ch != nil && mv.layout.rects.count > 1 {
                    Text(mv.locked ? "🔊 kept" : "🔊")
                        .font(.system(size: 20, weight: .semibold))
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .clipped()
        }
        .buttonStyle(TileStyle(accent: cue.accentColor))
        .focused($focus, equals: k)
    }

    // ---- What a tile offers

    private var menuTitle: String { menuFor.flatMap { channel(mv.slots[$0])?.name } ?? "" }

    @ViewBuilder private func menu(_ k: Int) -> some View {
        if let ch = channel(mv.slots[k]) {
            Button("Watch \(ch.name) full screen") { watchFull(ch) }
            if !mv.notes[k].isEmpty { Button("Try it again") { mv.start(k, channel: ch, cue: cue) } }
            Button("Change channel") { picking = k }
            if mv.layout.rects.count > 1 {
                if mv.locked && mv.heard == k {
                    Button("Let the sound follow the highlight") {
                        mv.locked = false
                        if let f = focus { mv.heard = f }
                        mv.sound()
                    }
                } else {
                    Button("Keep the sound on \(ch.name)") {
                        mv.locked = true
                        mv.heard = k
                        mv.sound()
                    }
                }
            }
            if ch.now != nil { Button("Record what's on") { record(ch) } }
            if mv.layout.rects.count > 1 {
                Button("Take it out", role: .destructive) {
                    mv.slots[k] = ""
                    mv.start(k, channel: nil, cue: cue)
                }
            }
        }
        Button("Layout: \(mv.layout.name)…") { choosingLayout = true }
        Button(mv.fill ? "Show whole pictures" : "Fill the screen (crop the pictures)") { mv.fill.toggle() }
        Button("Scenes…") { scenes = true }
    }

    private var header: String {
        let sound = mv.locked ? "the sound stays on the one marked 🔊" : "the channel you're on has the sound"
        return "Multiview · \(mv.layout.name)   ·   \(sound)   ·   Select for more, Play for full screen"
    }

    private func channel(_ id: String) -> Channel? { id.isEmpty ? nil : channels.first { $0.id == id } }

    private var sceneName: String {
        let names = mv.slots.prefix(mv.layout.rects.count).compactMap { channel($0)?.name }
        switch names.count {
        case 0: return "Empty"
        case 1: return names[0]
        default: return "\(names[0]) + \(names.count - 1)"
        }
    }

    // ---- Opening, layouts, scenes

    private func open() {
        if let last = MultiviewScene.last {
            mv.apply(last)
        } else {
            // The favourites first, then the rest of the list.
            let start = (channels.filter(\.favorite) + channels.filter { !$0.favorite }).prefix(2)
            for (k, c) in start.enumerated() { mv.slots[k] = c.id }
        }
        startAll()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(200))
            focus = mv.heard
        }
    }

    private func startAll() {
        for k in 0..<mv.layout.rects.count { mv.start(k, channel: channel(mv.slots[k]), cue: cue) }
        mv.sound()
    }

    private func openScene(_ s: MultiviewScene) {
        mv.stopAll()
        mv.apply(s)
        startAll()
        focus = mv.heard
    }

    private func setLayout(_ l: MultiviewLayout) {
        guard l.id != mv.layout.id else { return }
        let before = mv.layout.rects.count
        for k in l.rects.count..<max(before, l.rects.count) { mv.stop(k) }
        // New places get the next channels not shown yet.
        if l.rects.count > before {
            var spare = channels.filter { !mv.slots.prefix(l.rects.count).contains($0.id) }.makeIterator()
            for k in before..<l.rects.count where mv.slots[k].isEmpty {
                if let c = spare.next() { mv.slots[k] = c.id }
            }
        }
        mv.layout = l
        if mv.heard >= l.rects.count { mv.heard = 0 }
        for k in before..<l.rects.count { mv.start(k, channel: channel(mv.slots[k]), cue: cue) }
        mv.sound()
        if l.rects.count > 4 { cue.say("\(l.rects.count) channels at once is a lot for some plans: a tile that won't start says so.") }
    }

    private func watchFull(_ ch: Channel) {
        mv.stopAll() // the connections back for the full-screen player
        full = ch
    }

    // Records the show on now on that channel, on the server.
    private func record(_ ch: Channel) {
        guard let now = ch.now else { return }
        Task {
            do {
                let clash = try await cue.record(channelId: ch.id, title: now.title, start: now.start, stop: now.stop)
                cue.say(clash.isEmpty ? "Recording \(now.title). It's in the Planner." : "Recording \(now.title). \(clash)")
            } catch {
                cue.say(error.localizedDescription)
            }
        }
    }
}

// A tile's frame: a thin line, and the profile's colour round the one the
// remote is on.
struct TileStyle: ButtonStyle {
    let accent: Color

    func makeBody(configuration: Configuration) -> some View { TileBody(configuration: configuration, accent: accent) }

    private struct TileBody: View {
        let configuration: ButtonStyleConfiguration
        let accent: Color
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .overlay(Rectangle().strokeBorder(focused ? accent : Color.white.opacity(0.14), lineWidth: focused ? 6 : 1))
                .animation(Look.settle, value: focused)
        }
    }
}

// A channel list to pick from (Multiview's Change channel).
@MainActor
struct ChannelPicker: View {
    let channels: [Channel]
    let pick: (Channel) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Pick a channel").font(.system(size: 48, weight: .bold))
            ScrollView(.vertical) {
                LazyVStack(alignment: .leading, spacing: 10) {
                    ForEach(channels) { c in
                        Button { pick(c) } label: {
                            HStack(spacing: 20) {
                                Text(c.num > 0 ? "\(c.num)  \(c.name)" : c.name).font(.system(size: 28, weight: .medium))
                                if let now = c.now { Text(now.title).font(.system(size: 22)).foregroundStyle(Look.dim) }
                            }
                            .lineLimit(1)
                        }
                        .buttonStyle(PlanRowStyle())
                    }
                }
                .padding(.vertical, 10)
            }
            .scrollClipDisabled()
        }
        .padding(60)
    }
}

// The picture of a player with no controls (AVPlayerLayer).
struct PlayerLayerView: UIViewRepresentable {
    let player: AVPlayer
    let fill: Bool

    final class LayerView: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
    }

    func makeUIView(context: Context) -> LayerView {
        let v = LayerView()
        v.backgroundColor = .black
        v.playerLayer.player = player
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
        return v
    }

    func updateUIView(_ v: LayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
        v.playerLayer.videoGravity = fill ? .resizeAspectFill : .resizeAspect
    }
}
