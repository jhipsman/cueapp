import AVKit
import SwiftUI
import UIKit

// The player's screen: the picture, and Cue's controls over it when you
// tap. Close and the title along the top with AirPlay, picture in picture
// and More; back 10, play and forward 10 in the middle; the timeline along
// the bottom with Episodes, Audio & Subtitles and Next Episode. Skip Intro
// shows by itself. Double-tap a side to go back or forward 10 seconds,
// pinch to fill the screen, swipe down to close. Live channels show LIVE
// and the channel buttons instead of the timeline.

@MainActor
struct PlayerScreen: View {
    @ObservedObject var playback: PhonePlayback
    @StateObject private var pip = PictureInPicture()
    @State private var shown = true
    @State private var hide: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var sheet: PlayerSheet?
    @State private var flash: (left: Bool, id: Int)?
    @State private var pull: CGFloat = 0

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            VideoSurface(player: playback.player, fill: playback.fill, pip: pip)
                .ignoresSafeArea()
                .offset(y: pull)
            touches
            if let flash {
                Image(systemName: flash.left ? "gobackward.10" : "goforward.10")
                    .font(.system(size: 34, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 90, height: 90)
                    .background(Circle().fill(.black.opacity(0.35)))
                    .frame(maxWidth: .infinity, alignment: flash.left ? .leading : .trailing)
                    .padding(.horizontal, 60)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
            if shown && playback.problem.isEmpty {
                controls.transition(.opacity)
            }
            if !shown, let prompt = playback.timeline.prompt(playback.skips) {
                VStack {
                    Spacer()
                    HStack { Spacer(); skipButton(prompt.label) }
                }
                .padding(24)
            }
            status
        }
        .foregroundStyle(.white)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .animation(.easeOut(duration: 0.2), value: shown)
        .onAppear {
            Orientation.player(true)
            wake()
        }
        .onDisappear {
            Orientation.player(false)
            pip.stop()
            PlayerHost.shared.finish()
        }
        .onChange(of: playback.playing) { _, on in if on { wake() } else { stayAwake() } }
        .sheet(item: $sheet) { which in
            Group {
                switch which {
                case .tracks: TracksSheet(playback: playback)
                case .episodes: EpisodesSheet(playback: playback) { sheet = nil }
                case .channels: ChannelsSheet(playback: playback) { sheet = nil }
                }
            }
            .presentationDetents([.medium, .large])
            .presentationBackground(.ultraThinMaterial)
            .preferredColorScheme(.dark)
        }
    }

    // ---- Touches on the picture ----

    private var touches: some View {
        GeometryReader { g in
            Color.clear
                .contentShape(Rectangle())
                .onTapGesture(count: 2, coordinateSpace: .local) { at in
                    guard !playback.isLive else { return }
                    let left = at.x < g.size.width / 2
                    playback.skip(left ? -10 : 10)
                    let id = (flash?.id ?? 0) + 1
                    withAnimation(.easeOut(duration: 0.12)) { flash = (left, id) }
                    Task {
                        try? await Task.sleep(for: .milliseconds(600))
                        if flash?.id == id { withAnimation { flash = nil } }
                    }
                }
                .onTapGesture {
                    if shown { shown = false } else { wake() }
                }
                .gesture(
                    MagnifyGesture().onEnded { v in
                        withAnimation(.cueSettle(0.3)) { playback.fill = v.magnification > 1 }
                    }
                )
                .simultaneousGesture(
                    DragGesture(minimumDistance: 30)
                        .onChanged { v in if v.translation.height > 0, abs(v.translation.height) > abs(v.translation.width) { pull = v.translation.height * 0.5 } }
                        .onEnded { v in
                            if v.translation.height > 140, abs(v.translation.height) > abs(v.translation.width) {
                                close()
                            } else {
                                withAnimation(.cueSettle(0.3)) { pull = 0 }
                            }
                        }
                )
        }
        .ignoresSafeArea()
    }

    // ---- The controls ----

    private var controls: some View {
        ZStack {
            LinearGradient(colors: [.black.opacity(0.7), .clear, .clear, .black.opacity(0.75)], startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            VStack(spacing: 0) {
                topBar
                Spacer()
                middle
                Spacer()
                bottomBar
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 12)
        }
    }

    private var topBar: some View {
        HStack(spacing: 14) {
            iconButton("chevron.down", "Close") { close() }
            VStack(alignment: .leading, spacing: 2) {
                Text(playback.heading).font(CueType.display(17, 650)).lineLimit(1)
                if !playback.subheading.isEmpty {
                    Text(playback.subheading).font(CueType.body(13)).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                }
            }
            Spacer()
            AirPlayButton().frame(width: 40, height: 40)
            if pip.possible {
                iconButton("pip.enter", "Picture in Picture") { pip.start() }
            }
            Menu {
                if !playback.isLive {
                    Picker("Speed", selection: $playback.speed) {
                        ForEach([0.5, 0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { s in
                            Text(s == 1 ? "Normal speed" : "\(s.formatted())×").tag(s)
                        }
                    }
                    .pickerStyle(.menu)
                }
                Button { playback.fill.toggle() } label: {
                    Label(playback.fill ? "Fit to Screen" : "Fill Screen", systemImage: playback.fill ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right")
                }
                if playback.options > 1 {
                    Button { playback.otherVersion() } label: {
                        Label("Other Version (\(playback.option) of \(playback.options))", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                if !playback.quality.isEmpty {
                    Text(playback.quality)
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 18, weight: .semibold))
                    .frame(width: 40, height: 40)
                    .background(Circle().fill(.white.opacity(0.14)))
            }
        }
    }

    @ViewBuilder
    private var middle: some View {
        HStack(spacing: 52) {
            if playback.isLive {
                iconButton("chevron.up", "Previous channel", size: 52) {
                    if let ch = playback.neighbour(-1) { playback.tune(to: ch) }
                }
                .opacity(playback.channels.count > 1 ? 1 : 0)
            } else {
                iconButton("gobackward.10", "Back 10 seconds", size: 56) { playback.skip(-10); wake() }
            }
            Button { playback.togglePlay(); wake() } label: {
                ZStack {
                    if playback.buffering && playback.player != nil {
                        ProgressView().tint(.white).controlSize(.large)
                    } else {
                        Image(systemName: playback.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 34, weight: .bold))
                    }
                }
                .frame(width: 78, height: 78)
                .background(Circle().fill(.white.opacity(0.16)))
                .overlay(Circle().strokeBorder(.white.opacity(0.25)))
            }
            .buttonStyle(PressStyle())
            .accessibilityLabel(playback.playing ? "Pause" : "Play")
            if playback.isLive {
                iconButton("chevron.down", "Next channel", size: 52) {
                    if let ch = playback.neighbour(1) { playback.tune(to: ch) }
                }
                .opacity(playback.channels.count > 1 ? 1 : 0)
            } else {
                iconButton("goforward.10", "Forward 10 seconds", size: 56) { playback.skip(10); wake() }
            }
        }
    }

    private var bottomBar: some View {
        VStack(spacing: 12) {
            HStack(spacing: 10) {
                if playback.isLive {
                    HStack(spacing: 5) {
                        Circle().fill(.white).frame(width: 6, height: 6)
                        Text("LIVE").font(CueType.body(12, 800))
                    }
                    .padding(.horizontal, 9)
                    .frame(height: 24)
                    .background(Color.cueLive, in: Capsule())
                    Spacer()
                    if playback.channels.count > 1 {
                        pill("Channels", "list.bullet") { sheet = .channels }
                    }
                } else {
                    Spacer()
                    if let prompt = playback.timeline.prompt(playback.skips) {
                        skipButton(prompt.label)
                    } else if playback.request?.kind == "tv", playback.timeline.offerNext(playback.skips) {
                        pill("Next Episode", "forward.end.fill", primary: true) { playback.nextEpisode() }
                    }
                }
            }
            if !playback.isLive {
                Scrubber(playback: playback, scrub: $scrub, touched: stayAwake, released: wake)
            }
            HStack(spacing: 10) {
                if playback.request?.kind == "tv" {
                    pill("Episodes", "rectangle.stack") { sheet = .episodes }
                    pill("Next", "forward.end") { playback.nextEpisode() }
                }
                pill("Audio & Subtitles", "captions.bubble") { sheet = .tracks }
                Spacer()
            }
        }
    }

    private func skipButton(_ label: String) -> some View {
        Button { playback.skipPrompt(); wake() } label: {
            Text(label)
                .font(CueType.body(15, 700))
                .foregroundStyle(Color.cueInk)
                .padding(.horizontal, 18)
                .frame(height: 42)
                .background(Capsule().fill(Color.cueWhite))
        }
        .buttonStyle(PressStyle())
    }

    private func pill(_ title: String, _ symbol: String, primary: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button { action(); stayAwake() } label: {
            Label(title, systemImage: symbol)
                .font(CueType.body(13, 600))
                .foregroundStyle(primary ? Color.cueInk : .white)
                .padding(.horizontal, 14)
                .frame(height: 36)
                .background(Capsule().fill(primary ? Color.cueWhite : .white.opacity(0.14)))
        }
        .buttonStyle(PressStyle())
    }

    private func iconButton(_ symbol: String, _ label: String, size: CGFloat = 40, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size * 0.45, weight: .semibold))
                .frame(width: size, height: size)
                .background(Circle().fill(.white.opacity(size > 44 ? 0 : 0.14)))
                .contentShape(Circle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    // Finding a version, or what went wrong with Try Again and Close.
    @ViewBuilder
    private var status: some View {
        if !playback.problem.isEmpty {
            VStack(spacing: 14) {
                Text(playback.heading).font(CueType.display(22, 700))
                Text(playback.problem)
                    .font(CueType.body(15))
                    .foregroundStyle(Color.cueDim)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("Try Again") { playback.retry() }.buttonStyle(PhonePill(primary: true))
                    Button("Close") { close() }.buttonStyle(PhonePill())
                }
            }
            .padding(28)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color.black)
        } else if playback.player == nil || !playback.status.isEmpty {
            VStack(spacing: 14) {
                CueMarkShape()
                    .fill(Color.cueWhite)
                    .frame(width: 44, height: 44)
                    .opacity(0.9)
                ProgressView().tint(.white)
                Text(playback.status).font(CueType.body(14)).foregroundStyle(Color.cueDim)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
        }
    }

    // ---- Showing and hiding ----

    private func wake() {
        shown = true
        hide?.cancel()
        hide = Task {
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled, playback.playing, scrub == nil, sheet == nil,
                  UserDefaults.standard.string(forKey: "shot") != "player" else { return }
            shown = false
        }
    }

    private func stayAwake() {
        shown = true
        hide?.cancel()
    }

    private func close() {
        PlayerHost.shared.dismiss()
    }
}

enum PlayerSheet: String, Identifiable {
    case tracks, episodes, channels
    var id: String { rawValue }
}

// The timeline: drag anywhere along it; the time you'd land on shows above
// your finger.
@MainActor
private struct Scrubber: View {
    @ObservedObject var playback: PhonePlayback
    @Binding var scrub: Double?
    let touched: () -> Void
    let released: () -> Void

    var body: some View {
        let total = playback.duration
        let at = scrub ?? playback.position
        VStack(spacing: 6) {
            GeometryReader { g in
                let fraction = CGFloat(total > 0 ? min(max(at / total, 0), 1) : 0)
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.25)).frame(height: scrub == nil ? 4 : 8)
                    Capsule().fill(Color.cueWhite).frame(width: g.size.width * fraction, height: scrub == nil ? 4 : 8)
                    if let credits = playback.timeline.credits(playback.skips), total > 0 {
                        Rectangle().fill(.white.opacity(0.5)).frame(width: 2, height: 8)
                            .offset(x: g.size.width * CGFloat(credits / total))
                    }
                    Circle().fill(Color.cueWhite)
                        .frame(width: scrub == nil ? 14 : 22, height: scrub == nil ? 14 : 22)
                        .offset(x: g.size.width * fraction - (scrub == nil ? 7 : 11))
                    if scrub != nil {
                        Text(PlayerTimeline.time(at))
                            .font(CueType.body(14, 700).monospacedDigit())
                            .padding(.horizontal, 10)
                            .padding(.vertical, 5)
                            .background(Capsule().fill(.black.opacity(0.7)))
                            .fixedSize()
                            .offset(x: min(max(g.size.width * fraction - 30, 0), g.size.width - 60), y: -30)
                    }
                }
                .frame(height: 30)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard total > 0 else { return }
                            if scrub == nil { touched() }
                            scrub = min(max(Double(v.location.x / g.size.width), 0), 1) * total
                        }
                        .onEnded { _ in
                            if let s = scrub { playback.seek(to: s) }
                            scrub = nil
                            released()
                        }
                )
                .animation(.cueSettle(0.2), value: scrub == nil)
            }
            .frame(height: 30)
            HStack {
                Text(PlayerTimeline.time(at))
                Spacer()
                Text(total > 0 ? "-" + PlayerTimeline.time(max(total - at, 0)) : "")
            }
            .font(CueType.body(12, 500).monospacedDigit())
            .foregroundStyle(.white.opacity(0.8))
        }
    }
}

// ---- The picture ----

final class PlayerLayerView: UIView {
    override static var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

struct VideoSurface: UIViewRepresentable {
    let player: AVPlayer?
    let fill: Bool
    let pip: PictureInPicture

    func makeUIView(context: Context) -> PlayerLayerView {
        let v = PlayerLayerView()
        v.backgroundColor = .black
        v.playerLayer.videoGravity = .resizeAspect
        pip.attach(v.playerLayer)
        return v
    }

    func updateUIView(_ v: PlayerLayerView, context: Context) {
        if v.playerLayer.player !== player { v.playerLayer.player = player }
        let gravity: AVLayerVideoGravity = fill ? .resizeAspectFill : .resizeAspect
        if v.playerLayer.videoGravity != gravity {
            CATransaction.begin()
            CATransaction.setAnimationDuration(0.3)
            v.playerLayer.videoGravity = gravity
            CATransaction.commit()
        }
    }
}

// Picture in picture from Cue's own player: by the button, or by itself
// when you leave the app while something's playing.
@MainActor
final class PictureInPicture: NSObject, ObservableObject, AVPictureInPictureControllerDelegate {
    @Published private(set) var possible = false
    private var controller: AVPictureInPictureController?
    private var watching: NSKeyValueObservation?

    func attach(_ layer: AVPlayerLayer) {
        guard controller == nil, AVPictureInPictureController.isPictureInPictureSupported(),
              let c = AVPictureInPictureController(playerLayer: layer) else { return }
        c.canStartPictureInPictureAutomaticallyFromInline = true
        c.delegate = self
        controller = c
        watching = c.observe(\.isPictureInPicturePossible, options: [.initial, .new]) { [weak self] c, _ in
            let on = c.isPictureInPicturePossible
            Task { @MainActor in self?.possible = on }
        }
    }

    func start() { controller?.startPictureInPicture() }

    func stop() {
        if controller?.isPictureInPictureActive == true { controller?.stopPictureInPicture() }
    }

    nonisolated func pictureInPictureController(_ controller: AVPictureInPictureController,
                                                restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        completionHandler(true)
    }
}

struct AirPlayButton: UIViewRepresentable {
    func makeUIView(context: Context) -> AVRoutePickerView {
        let v = AVRoutePickerView()
        v.tintColor = .white
        v.activeTintColor = .white
        v.prioritizesVideoDevices = true
        return v
    }

    func updateUIView(_ v: AVRoutePickerView, context: Context) {}
}

// The player turns the phone sideways; the rest of Cue stays upright.
enum Orientation {
    @MainActor static var mask: UIInterfaceOrientationMask = .portrait

    @MainActor
    static func player(_ on: Bool) {
        mask = on ? .landscape : .portrait
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in }
            scene.windows.first?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
        }
    }
}

final class PhoneAppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { Orientation.mask }
    }
}

// ---- Sheets ----

// Audio & Subtitles: the film's own tracks.
@MainActor
private struct TracksSheet: View {
    @ObservedObject var playback: PhonePlayback
    @State private var audio: AVMediaSelectionGroup?
    @State private var subs: AVMediaSelectionGroup?
    @State private var changes = 0

    var body: some View {
        NavigationStack {
            List {
                if let audio {
                    Section("Audio") {
                        ForEach(audio.options, id: \.self) { o in
                            row(o.displayName, selected(audio) == o) { select(o, in: audio) }
                        }
                    }
                }
                Section("Subtitles") {
                    if let subs {
                        row("Off", selected(subs) == nil) { select(nil, in: subs) }
                        ForEach(subs.options, id: \.self) { o in
                            row(o.displayName, selected(subs) == o) { select(o, in: subs) }
                        }
                    } else {
                        Text("This version has no subtitles.").foregroundStyle(Color.cueDim)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .font(CueType.body(16))
            .navigationTitle("Audio & Subtitles")
            .navigationBarTitleDisplayMode(.inline)
            .id(changes)
        }
        .task {
            guard let asset = playback.player?.currentItem?.asset else { return }
            audio = try? await asset.loadMediaSelectionGroup(for: .audible)
            subs = try? await asset.loadMediaSelectionGroup(for: .legible)
        }
    }

    private func selected(_ group: AVMediaSelectionGroup) -> AVMediaSelectionOption? {
        playback.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: group)
    }

    private func select(_ option: AVMediaSelectionOption?, in group: AVMediaSelectionGroup) {
        playback.player?.currentItem?.select(option, in: group)
        changes += 1
    }

    private func row(_ title: String, _ on: Bool, _ pick: @escaping () -> Void) -> some View {
        Button(action: pick) {
            HStack {
                Text(title).foregroundStyle(Color.cueText)
                Spacer()
                if on { Image(systemName: "checkmark").foregroundStyle(Color.cueText) }
            }
        }
    }
}

// Episodes: a season's episodes, to play another from here.
@MainActor
private struct EpisodesSheet: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var playback: PhonePlayback
    let done: () -> Void
    @State private var seasons: [SeasonInfo] = []
    @State private var season = 1
    @State private var episodes: [WatchEpisode] = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    if seasons.count > 1 {
                        Picker("Season", selection: $season) {
                            ForEach(seasons, id: \.number) { s in Text(s.name.isEmpty ? "Season \(s.number)" : s.name).tag(s.number) }
                        }
                        .pickerStyle(.menu)
                        .tint(Color.cueText)
                    }
                    ForEach(episodes) { ep in
                        let current = playback.request?.season == ep.season && playback.request?.episode == ep.episode
                        Button {
                            guard ep.aired != false else { return }
                            playback.playEpisode(season: ep.season, episode: ep.episode, title: ep.title, start: ep.finished == true ? 0 : -1)
                            done()
                        } label: {
                            HStack(spacing: 12) {
                                ZStack(alignment: .bottom) {
                                    Color.cuePanel
                                    Art(source: ep.stillUrl, edge: 130)
                                    if let p = ep.progress, p > 0, ep.finished != true {
                                        ProgressLine(fraction: p, accent: .cueWhite).padding(5)
                                    }
                                }
                                .frame(width: 120, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(Color.white, lineWidth: current ? 2 : 0))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("\(ep.episode). \(ep.title)").font(CueType.body(14, 600)).lineLimit(2)
                                    Text(current ? "Playing now" : ep.coming ?? (ep.runtime.map { "\($0)m" } ?? ""))
                                        .font(CueType.body(12)).foregroundStyle(Color.cueDim)
                                }
                                Spacer(minLength: 0)
                                if ep.finished == true { Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.cueDim) }
                            }
                            .foregroundStyle(Color.cueText)
                            .multilineTextAlignment(.leading)
                            .opacity(ep.aired == false ? 0.5 : 1)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(16)
            }
            .navigationTitle(playback.heading)
            .navigationBarTitleDisplayMode(.inline)
        }
        .task {
            guard let r = playback.request else { return }
            season = r.season
            if let t = try? await cue.title("tv", r.tmdbId) { seasons = (t.seasons ?? []).filter { $0.number > 0 } }
        }
        .task(id: season) {
            guard let r = playback.request else { return }
            if let list = try? await cue.season(r.tmdbId, season) { episodes = list }
        }
    }
}

// Channels: the list Live TV was showing, to change channel from here.
@MainActor
private struct ChannelsSheet: View {
    @ObservedObject var playback: PhonePlayback
    let done: () -> Void

    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                List(playback.channels) { ch in
                    Button {
                        playback.tune(to: ch)
                        done()
                    } label: {
                        HStack(spacing: 12) {
                            ChannelLogo(channel: ch, width: 52, height: 38)
                            VStack(alignment: .leading, spacing: 2) {
                                Text("\(ch.num)  \(ch.name)").font(CueType.body(14, 600)).foregroundStyle(Color.cueText)
                                if let now = ch.now { Text(now.title).font(CueType.body(12)).foregroundStyle(Color.cueDim).lineLimit(1) }
                            }
                            Spacer()
                            if playback.heading == ch.name { Image(systemName: "speaker.wave.2.fill").foregroundStyle(Color.cueText) }
                        }
                    }
                    .id(ch.id)
                    .listRowBackground(Color.clear)
                }
                .listStyle(.plain)
                .onAppear {
                    if case .live(let ch) = playback.source { proxy.scrollTo(ch.id, anchor: .center) }
                }
            }
            .navigationTitle("Channels")
            .navigationBarTitleDisplayMode(.inline)
        }
    }
}
