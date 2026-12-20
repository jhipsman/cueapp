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

    private let monitors = (0..<MultiviewModel.most).map { _ in PlayerMonitor() }
    private var tunes: [Task<Void, Never>?] = Array(repeating: nil, count: MultiviewModel.most)
    var tileSize = CGSize(width: 960, height: 540)

    func scene(_ name: String) -> MultiviewScene {
        MultiviewScene(name: name, layout: layout.id, slots: Array(slots.prefix(layout.rects.count)), heard: heard, locked: locked, fill: fill)
    }

    func apply(_ s: MultiviewScene, available: [String]) {
        layout = MultiviewLayout.named(s.layout)
        slots = Array(repeating: "", count: MultiviewModel.most)
        slots.replaceSubrange(layout.rects.indices, with: layout.channels(from: s.slots, available: available))
        (heard, locked) = layout.audio(in: slots, preferred: s.heard, locked: s.locked)
        fill = s.fill
    }

    func sound() {
        for (k, p) in players.enumerated() { p?.isMuted = k != heard }
    }

    func start(_ k: Int, channel: Channel?, cue: Cue, retry: Int = 0) {
        stop(k)
        guard layout.rects.indices.contains(k), let ch = channel, ch.hidden != true, ch.id == slots[k] else { return }
        notes[k] = retry == 0 ? "Tuning in…" : "Reconnecting…"
        let session = cue.sessionID
        tunes[k] = Task { [weak self] in
            do {
                if retry > 0 { try await Task.sleep(for: .seconds(2 * retry)) }
                guard !Task.isCancelled, session == cue.sessionID else { return }
                let play = try await cue.play(ch.id)
                guard !Task.isCancelled, let self, session == cue.sessionID, self.slots[k] == ch.id else { return }
                self.attempt(k, play.sources(server: cue.server), channel: ch, cue: cue, retry: retry)
            } catch {
                guard !Task.isCancelled, let self, session == cue.sessionID else { return }
                self.notes[k] = "\(ch.name) won't play right now."
            }
        }
    }

    private func attempt(_ k: Int, _ urls: [URL], channel: Channel, cue: Cue, retry: Int) {
        guard let first = urls.first else {
            notes[k] = "This one won't play alongside the others: your provider may allow fewer at once."
            return
        }
        let item = AVPlayerItem(asset: SystemPlayer.asset(first, cue: cue))
        // A small tile asks for a small picture.
        let scale = UIScreen.main.scale
        item.preferredMaximumResolution = CGSize(width: max(tileSize.width * scale, 640), height: max(tileSize.height * scale, 360))
        item.preferredForwardBufferDuration = 4
        let player = AVPlayer(playerItem: item)
        player.isMuted = k != heard
        players[k] = player
        let session = cue.sessionID
        monitors[k].start(player, item: item, live: true, ready: { [weak self] in
            self?.notes[k] = ""
        }) { [weak self, weak player] in
            guard let self, let player, self.players[k] === player else { return }
            let wasReady = self.notes[k].isEmpty
            self.stop(k)
            guard session == cue.sessionID, self.slots[k] == channel.id else { return }
            if urls.count > 1 {
                self.notes[k] = "Trying the relay…"
                self.attempt(k, Array(urls.dropFirst()), channel: channel, cue: cue, retry: retry)
            } else if wasReady && retry < 3 {
                // Fetch fresh URLs on a dropped stream. Stopping or replacing
                // a tile cancels both the backoff and the network request.
                self.start(k, channel: channel, cue: cue, retry: retry + 1)
            } else {
                self.notes[k] = "Channel unavailable. Select to retry."
            }
        }
        player.play()
    }

    func stop(_ k: Int) {
        tunes[k]?.cancel()
        tunes[k] = nil
        monitors[k].stop()
        players[k]?.pause()
        players[k]?.replaceCurrentItem(with: nil)
        players[k] = nil
        notes[k] = ""
    }

    func stopAll() {
        for k in 0..<MultiviewModel.most { stop(k) }
    }
}

@MainActor
struct MultiviewView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    let channels: [Channel]
    @State private var initialized = false
    @State private var visible = false
    @State private var running = false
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
        .onAppear {
            visible = true
            if !initialized {
                initialized = true
                open()
            }
            startAll()
        }
        .onDisappear {
            visible = false
            if mv.slots.contains(where: { !$0.isEmpty }) { MultiviewScene.keepLast(mv.scene("Last Multiview")) }
            stopAll()
        }
        .onChange(of: phase) { _, next in
            if next == .background { stopAll() }
            else if next == .active { startAll() }
        }
        .onChange(of: focus) { _, k in
            guard let k, mv.layout.rects.indices.contains(k), !mv.slots[k].isEmpty, !mv.locked else { return }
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
                if running { mv.start(s.k, channel: ch, cue: cue) }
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

    private func pickChannel(_ k: Int) {
        let shown = mv.slots.prefix(mv.layout.rects.count)
        guard channels.contains(where: { !shown.contains($0.id) }) else {
            cue.say("All available channels are already on screen.")
            return
        }
        picking = k
    }

    // ---- A tile

    @ViewBuilder private func tile(_ k: Int) -> some View {
        let ch = channel(mv.slots[k])
        Button { if ch == nil { pickChannel(k) } else { menuFor = k } } label: {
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
                        .accessibilityHidden(true)
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.7), in: Capsule())
                        .padding(10)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .clipped()
        }
        .buttonStyle(TileStyle(accent: cue.accentColor))
        .accessibilityIdentifier("multiview.tile.\(k)")
        .accessibilityValue(soundStatus(k))
        .focused($focus, equals: k)
    }

    private func soundStatus(_ k: Int) -> String {
        guard let player = mv.players[k], mv.notes[k].isEmpty else { return "" }
        if player.isMuted { return "Muted" }
        return mv.locked ? "Sound locked" : "Sound on"
    }

    // ---- What a tile offers

    private var menuTitle: String { menuFor.flatMap { channel(mv.slots[$0])?.name } ?? "" }

    @ViewBuilder private func menu(_ k: Int) -> some View {
        if let ch = channel(mv.slots[k]) {
            Button("Watch \(ch.name) full screen") { watchFull(ch) }
            if !mv.notes[k].isEmpty { Button("Try it again") { if running { mv.start(k, channel: ch, cue: cue) } } }
            Button("Change channel") { pickChannel(k) }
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
                    mv.stop(k)
                    if mv.heard == k {
                        mv.locked = false
                        mv.heard = mv.layout.rects.indices.first { !mv.slots[$0].isEmpty } ?? 0
                        mv.sound()
                    }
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
            mv.apply(last, available: channels.map(\.id))
        } else {
            // The favourites first, then the rest of the list.
            let ordered = (channels.filter(\.favorite) + channels.filter { !$0.favorite }).map(\.id)
            let tiles = mv.layout.rects.indices
            mv.slots.replaceSubrange(tiles, with: mv.layout.channels(from: [], available: ordered, adding: tiles))
        }
        focus = mv.heard
    }

    private func stopAll() {
        guard running else { return }
        running = false
        cue.auxiliaryPlayers -= 1
        mv.stopAll()
    }

    private func startAll() {
        guard !running, visible, phase == .active, full == nil else { return }
        running = true
        cue.auxiliaryPlayers += 1
        for k in 0..<mv.layout.rects.count { mv.start(k, channel: channel(mv.slots[k]), cue: cue) }
        mv.sound()
    }

    private func openScene(_ s: MultiviewScene) {
        stopAll()
        mv.apply(s, available: channels.map(\.id))
        startAll()
        focus = mv.heard
    }

    private func setLayout(_ l: MultiviewLayout) {
        guard l.id != mv.layout.id else { return }
        let changes = l.changes(from: mv.layout)
        for k in changes.removed { mv.stop(k) }
        if !changes.added.isEmpty {
            let ids = l.channels(from: mv.slots, available: channels.map(\.id), adding: changes.added)
            mv.slots.replaceSubrange(changes.added, with: ids[changes.added])
        }
        mv.layout = l
        (mv.heard, mv.locked) = l.audio(in: mv.slots, preferred: mv.heard, locked: mv.locked)
        if let focus, !l.rects.indices.contains(focus) { self.focus = mv.heard }
        for k in changes.added where running { mv.start(k, channel: channel(mv.slots[k]), cue: cue) }
        mv.sound()
        if l.rects.count > 4 { cue.say("\(l.rects.count) channels at once is a lot for some plans: a tile that won't start says so.") }
    }

    private func watchFull(_ ch: Channel) {
        stopAll() // the connections back for the full-screen player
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
