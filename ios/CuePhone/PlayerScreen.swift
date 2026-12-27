import AVKit
import SwiftUI
import UIKit

// The player, drawn as the web app's: a back arrow, the time bar with
// what's loaded, and one row under it with play, 10 seconds back and
// forward and mute, the title in the middle, and next episode, episodes,
// subtitles, versions, speed and fill on the right. They fade while the
// picture plays. Tap for the controls, double-tap a side to go 10 seconds,
// pinch to fill the screen, swipe down to close.

@MainActor
struct PlayerScreen: View {
    private enum Panel { case captions, versions, speed, episodes, channels }
    private enum Flash { case play, pause, back, forward }

    @ObservedObject var playback: PhonePlayback
    @StateObject private var pip = PictureInPicture()
    @State private var shown = true
    @State private var hide: Task<Void, Never>?
    @State private var scrub: Double?
    @State private var panel: Panel?
    @State private var flash: (kind: Flash, id: Int)?
    @State private var pull: CGFloat = 0
    @State private var lastTap = (at: Date.distantPast, x: CGFloat(0))
    @State private var reporting = false
    // Up next, beside the credits.
    @State private var watchCredits = false
    @State private var countdown = NextCountdown()
    @AppStorage("subs") private var subs = ""
    @AppStorage("subsSize") private var subsSize = "medium"
    @AppStorage("subsBand") private var subsBand = true

    private let second = Timer.publish(every: 0.25, on: .main, in: .common).autoconnect()
    private let shot = UserDefaults.standard.string(forKey: "shot") ?? ""

    var body: some View {
        GeometryReader { g in
            let post = upNext != nil
            ZStack {
                Color.black
                ZStack {
                    VideoSurface(player: playback.player, fill: playback.fill, pip: pip)
                    if !playback.lines.isEmpty, subs == "en" {
                        SubtitleView(playback: playback, height: g.size.height, raised: shown && !post)
                    }
                }
                .frame(width: g.size.width, height: g.size.height)
                .scaleEffect(post ? 0.5 : 1)
                .offset(x: post ? -g.size.width * 0.23 : 0, y: pull)
                .animation(.cueSettle(0.5), value: post)
                touches(g.size)
                centre
                if playback.problem.isEmpty, playback.player != nil, !post { controls(g) }
                if !post { skipButton(g) }
                if let next = upNext { UpNextCard(next: next, left: countdown.remaining, play: goNext) { watchCredits = true }
                        .frame(width: min(380, g.size.width * 0.4))
                        .padding(.trailing, max(24, g.size.width * 0.05))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .trailing)
                        .transition(.offset(x: 24).combined(with: .opacity))
                }
                if let panel { popover(panel, g) }
                finding
                if playback.choosing, let r = playback.request {
                    VersionSheet(request: r, current: playback.player == nil ? 0 : playback.option,
                                 pick: { playback.play($0) }, close: { playback.closeVersions() })
                }
                if reporting, let r = playback.request {
                    ReportSheet(request: r, release: playback.releaseName) { sent in
                        reporting = false
                        if sent { playback.tell("Sent. The owner will look at it, and you’ll hear back.") }
                    }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea()
        .font(CueType.body(16))
        .foregroundStyle(.white)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .preferredColorScheme(.dark)
        .onAppear {
            Orientation.player(true)
            wake()
            if shot == "captions" { panel = .captions }
        }
        .onDisappear {
            Orientation.player(false)
            hide?.cancel()
            pip.stop()
            PlayerHost.shared.finish()
        }
        .onChange(of: playback.playing) { _, _ in wake() }
        .onChange(of: playback.request?.id) { _, _ in
            watchCredits = false
            countdown = NextCountdown()
        }
        .onReceive(second) { _ in
            guard upNext != nil else { return }
            countdown.tick(at: Date().timeIntervalSinceReferenceDate, running: playback.playing && !playback.buffering)
            if countdown.remaining <= 0 { goNext() }
        }
    }

    // Clear of the camera and the line along the bottom.
    private static func edge(_ g: GeometryProxy) -> CGFloat {
        let i = ScreenSize.insets
        return max(24, g.safeAreaInsets.leading, g.safeAreaInsets.trailing, i.left, i.right)
    }

    private static func foot(_ g: GeometryProxy) -> CGFloat { max(16, g.safeAreaInsets.bottom, 21) }

    // The next episode, while this one's credits roll and it plays on by
    // itself.
    private var upNext: WatchEpisode? {
        guard !watchCredits, scrub == nil, !reporting, playback.problem.isEmpty, playback.player != nil, PhonePrefs.autoNext,
              let next = playback.next, let start = playback.timeline.credits(playback.skips),
              playback.position >= start else { return nil }
        return next
    }

    private func goNext() {
        countdown = NextCountdown()
        playback.nextEpisode()
    }

    // ---- Touches on the picture ----

    private func touches(_ size: CGSize) -> some View {
        Color.clear
            .contentShape(Rectangle())
            .onTapGesture(coordinateSpace: .local) { at in
                if panel != nil { close(); return }
                let x = at.x / max(size.width, 1)
                let double = Date().timeIntervalSince(lastTap.at) < 0.3 && abs(lastTap.x - x) < 0.25
                lastTap = (Date(), x)
                if double, !playback.isLive, x < 0.4 || x > 0.6 {
                    skip(x < 0.4 ? -10 : 10)
                } else if shown {
                    hide?.cancel()
                    withAnimation(.easeOut(duration: 0.35)) { shown = false }
                } else {
                    wake()
                }
            }
            .gesture(MagnifyGesture().onEnded { v in
                withAnimation(.cueSettle(0.3)) { playback.fill = v.magnification > 1 }
            })
            .simultaneousGesture(
                DragGesture(minimumDistance: 30)
                    .onChanged { v in
                        if v.translation.height > 0, v.translation.height > abs(v.translation.width) { pull = v.translation.height * 0.5 }
                    }
                    .onEnded { v in
                        if v.translation.height > 140, v.translation.height > abs(v.translation.width) {
                            PlayerHost.shared.dismiss()
                        } else {
                            withAnimation(.cueSettle(0.3)) { pull = 0 }
                        }
                    }
            )
            .accessibilityLabel(shown ? "Hide the controls" : "Show the controls")
            .accessibilityAddTraits(.isButton)
    }

    // ---- The middle: waiting, or what a tap did ----

    @ViewBuilder
    private var centre: some View {
        if playback.player != nil, playback.problem.isEmpty, playback.buffering, playback.playing {
            VStack(spacing: 14) {
                Spinner(size: 64, line: 4)
                if playback.position == 0 { Text("Starting…").font(CueType.body(15.2)) }
            }
            .allowsHitTesting(false)
        } else if let flash {
            Group {
                switch flash.kind {
                case .play: CueIcon("play", size: 44, filled: true)
                case .pause: CueIcon("pause", size: 44, filled: true)
                case .back: SkipIcon(back: true, size: 44)
                case .forward: SkipIcon(back: false, size: 44)
                }
            }
            .padding(22)
            .background(Circle().fill(.black.opacity(0.45)))
            .id(flash.id)
            .transition(.scale(scale: 0.8).combined(with: .opacity))
            .allowsHitTesting(false)
        }
    }

    private func show(_ kind: Flash) {
        let id = (flash?.id ?? 0) + 1
        withAnimation(.easeOut(duration: 0.12)) { flash = (kind, id) }
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            if flash?.id == id { withAnimation(.easeOut(duration: 0.25)) { flash = nil } }
        }
    }

    // ---- The controls ----

    private func controls(_ g: GeometryProxy) -> some View {
        let side = Self.edge(g)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                icon("arrow-left", "Back", size: 30) { PlayerHost.shared.dismiss() }
                Spacer(minLength: 0)
                AirPlayButton().frame(width: 48, height: 48).accessibilityLabel("AirPlay")
                if pip.possible {
                    Button { pip.start() } label: {
                        Image(systemName: "pip.enter").font(.system(size: 20)).frame(width: 48, height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Picture in picture")
                }
            }
            .overlay {
                if !playback.note.isEmpty {
                    Text(playback.note)
                        .font(CueType.body(14.4))
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(Color.black.opacity(0.6), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .padding(.horizontal, 110)
                }
            }
            .padding(.top, 18)
            .padding(.horizontal, side - 9)
            .padding(.bottom, 40)
            .background(LinearGradient(colors: [.black.opacity(0.7), .clear], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
            .offset(y: shown ? 0 : -14)
            Spacer(minLength: 0)
            VStack(spacing: 6) {
                if !playback.isLive, playback.duration > 0 {
                    TimeBar(playback: playback, scrub: $scrub) { hide?.cancel() } released: { wake() }
                }
                row
            }
            .padding(.top, 60)
            .padding(.horizontal, side)
            .padding(.bottom, Self.foot(g))
            .background(LinearGradient(colors: [.clear, .black.opacity(0.85)], startPoint: .top, endPoint: .bottom).allowsHitTesting(false))
            .offset(y: shown ? 0 : 14)
        }
        .opacity(shown ? 1 : 0)
        .allowsHitTesting(shown)
        .accessibilityHidden(!shown)
    }

    private var row: some View {
        HStack(spacing: 12) {
            HStack(spacing: 6) {
                Button { togglePlay() } label: {
                    Group {
                        if playback.buffering, playback.playing, playback.position == 0 {
                            Spinner(size: 22, line: 3)
                        } else {
                            CueIcon(playback.playing ? "pause" : "play", size: 30, filled: true)
                        }
                    }
                    .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .buttonStyle(PressStyle())
                .accessibilityLabel(playback.playing ? "Pause" : "Play")
                if playback.isLive {
                    if playback.channels.count > 1 {
                        icon("chevron-up", "Previous channel", size: 28) { change(-1) }
                        icon("chevron-down", "Next channel", size: 28) { change(1) }
                    }
                } else {
                    Button { skip(-10) } label: { SkipIcon(back: true).frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .buttonStyle(PressStyle()).accessibilityLabel("Back 10 seconds")
                    Button { skip(10) } label: { SkipIcon(back: false).frame(width: 48, height: 48).contentShape(Rectangle()) }
                        .buttonStyle(PressStyle()).accessibilityLabel("Forward 10 seconds")
                }
                icon(playback.muted ? "volume-x" : "volume", playback.muted ? "Unmute" : "Mute", size: 28) { playback.muted.toggle(); wake() }
                if playback.isLive {
                    HStack(spacing: 8) {
                        Circle().fill(Color.cueAccent).frame(width: 9, height: 9)
                            .background(Circle().fill(Color.cueAccent.opacity(0.3)).frame(width: 15, height: 15))
                        Text("LIVE").font(CueType.body(13.6, 700)).tracking(0.8)
                    }
                    .padding(.leading, 8)
                }
            }
            .fixedSize()
            (Text(playback.heading).font(CueType.body(16.8, 700))
                + Text(playback.subheading.isEmpty ? "" : "   " + playback.subheading).font(CueType.body(16.8)).foregroundColor(Color(rgb: 0xC7C8CC)))
                .lineLimit(1)
                .frame(maxWidth: .infinity)
            HStack(spacing: 6) {
                if playback.request?.kind == "tv" {
                    Button { goNext() } label: {
                        HStack(spacing: 8) {
                            CueIcon("skip-forward", size: 22, filled: true)
                            if UIScreen.main.bounds.width > 900 { Text("Next episode").font(CueType.body(15.2, 600)).lineLimit(1) }
                        }
                        .padding(.horizontal, 10).frame(height: 48).contentShape(Rectangle())
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Next episode")
                    icon("list", "Episodes", size: 26, lit: panel == .episodes) { open(.episodes) }
                }
                if playback.isLive {
                    if playback.channels.count > 1 { icon("list", "Channels", size: 26, lit: panel == .channels) { open(.channels) } }
                } else {
                    icon("captions", "Subtitles", size: 26, lit: subs == "en") { open(.captions) }
                    icon("layers", "Versions", size: 26) { open(.versions) }
                    icon("gauge", "Speed", size: 26, lit: playback.speed != 1) { open(.speed) }
                }
                icon(playback.fill ? "minimize" : "maximize", playback.fill ? "Fit the picture" : "Fill the screen", size: 26) {
                    withAnimation(.cueSettle(0.3)) { playback.fill.toggle() }
                    wake()
                }
            }
            .fixedSize()
        }
        .frame(height: 48)
    }

    private func icon(_ name: String, _ label: String, size: CGFloat, lit: Bool = false, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CueIcon(name, size: size)
                .foregroundStyle(lit ? Color.cueAccent : .white)
                .frame(width: 48, height: 48)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    @ViewBuilder
    private func skipButton(_ g: GeometryProxy) -> some View {
        if panel == nil, playback.problem.isEmpty, let prompt = playback.timeline.prompt(playback.skips) {
            Button { playback.skipPrompt(); wake() } label: {
                HStack(spacing: 8) {
                    Text(prompt.label).font(CueType.body(17, 600))
                    CueIcon("skip-forward", size: 18, filled: true)
                }
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color(rgb: 0x141416).opacity(0.72), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.white.opacity(0.85), lineWidth: 1.5))
            }
            .buttonStyle(PressStyle())
            .padding(.trailing, max(28, Self.edge(g)))
            .padding(.bottom, shown ? 130 : 40)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
            .transition(.opacity)
        }
    }

    // ---- The menus over the right-hand buttons ----

    private func popover(_ which: Panel, _ g: GeometryProxy) -> some View {
        let side = Self.edge(g)
        // Over its own button, counted from the right.
        let slot: CGFloat = which == .captions ? 3 : which == .versions ? 2 : 1
        let list = which == .episodes || which == .channels
        return Group {
            switch which {
            case .captions: captions
            case .versions: versions
            case .speed: speeds
            case .episodes: PlayerEpisodes(playback: playback) { close() }
            case .channels: PlayerChannels(playback: playback) { close() }
            }
        }
        .frame(width: list ? 360 : 290)
        .background(Color(rgb: 0x18181B).opacity(0.97))
        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
        .shadow(color: .black.opacity(0.6), radius: 16, y: 8)
        .frame(maxHeight: g.size.height - 100, alignment: .bottom)
        .padding(.bottom, Self.foot(g) + 58)
        .padding(.trailing, side + (list ? 0 : slot * 54))
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottomTrailing)
        .transition(.offset(y: 8).combined(with: .opacity))
    }

    private var captions: some View {
        MenuBox(title: "Subtitles") {
            MenuRow("Off", on: subs == "off" || subs.isEmpty) { pick { playback.showSubtitles(false) } }
            MenuRow("English", on: subs == "en") { pick { playback.showSubtitles(true) } }
            if playback.subtitles > 1 {
                MenuRow("Out of time? Try another", hint: "Subtitle \(playback.subtitle + 1) of \(playback.subtitles)") { pick { playback.otherSubtitle() } }
            }
            ForEach([("small", "Small text"), ("medium", "Medium text"), ("large", "Large text")], id: \.0) { key, name in
                MenuRow(name, on: subsSize == key) { pick { subsSize = key; playback.restyleSubtitles() } }
            }
            MenuRow(subsBand ? "Dark band behind: on" : "Dark band behind: off") { pick { subsBand.toggle(); playback.restyleSubtitles() } }
            SoundRows(playback: playback) { close() }
        }
    }

    private var versions: some View {
        MenuBox(title: "Version \(playback.option) of \(playback.options)") {
            MenuRow(playback.quality.isEmpty ? "This version" : playback.quality, hint: playback.releaseName, off: true) {}
            if playback.request?.kind == "tv" {
                let marked = playback.skips?.intro != nil || playback.skips?.recap != nil
                MenuRow(marked ? "Skip intro is on" : "Skip intro: no times yet", off: true) {}
            }
            MenuRow("All versions", hint: playback.options > 1 ? "Pick from the \(playback.options) found" : "See what was found") { pick { playback.choosing = true } }
            MenuRow("Try another version", hint: playback.option < playback.options ? "Version \(playback.option + 1) of \(playback.options)" : "This is the last one found",
                    off: playback.option >= playback.options) { pick { playback.otherVersion() } }
            if !playback.releaseName.isEmpty {
                MenuRow("Wrong video", hint: "Not this title? Cue never uses this version for it again") { pick { playback.wrongVideo() } }
            }
            MenuRow("Report a problem", hint: "Sound, subtitles, the picture… the owner hears about it") {
                pick {
                    if playback.playing { playback.togglePlay() }
                    reporting = true
                }
            }
        }
    }

    private var speeds: some View {
        MenuBox(title: "Speed") {
            ForEach([0.5, 0.75, 1, 1.25, 1.5, 2] as [Float], id: \.self) { s in
                MenuRow(s == 1 ? "Normal" : "\(s.formatted())×", on: playback.speed == s) { pick { playback.speed = s } }
            }
        }
    }

    private func open(_ p: Panel) {
        hide?.cancel()
        withAnimation(.cueSettle(0.2)) { panel = panel == p ? nil : p }
        if panel == nil { wake() }
    }

    private func close() {
        withAnimation(.easeOut(duration: 0.15)) { panel = nil }
        wake()
    }

    private func pick(_ change: () -> Void) {
        change()
        close()
    }

    // ---- Before it plays, and when it can't ----

    @ViewBuilder
    private var finding: some View {
        if !playback.problem.isEmpty || playback.player == nil {
            ZStack {
                Color.black
                VStack(spacing: 18) {
                    if playback.problem.isEmpty {
                        Spinner(size: 40, line: 4)
                        Text(playback.status.isEmpty ? "Finding the best version to play…" : playback.status).foregroundStyle(Color.cueDim)
                    } else {
                        Text(playback.problem).foregroundStyle(Color(rgb: 0xFF8A80)).multilineTextAlignment(.center).frame(maxWidth: 520)
                        HStack(spacing: 12) {
                            Button("Try again") { playback.retry() }.buttonStyle(PhonePill(primary: true))
                            Button("Go back") { PlayerHost.shared.dismiss() }.buttonStyle(PhonePill())
                        }
                    }
                }
                .padding(.horizontal, 60)
                HStack(spacing: 14) {
                    Button { PlayerHost.shared.dismiss() } label: {
                        CueIcon("x", size: 20).frame(width: 44, height: 44).background(Circle().fill(.white.opacity(0.16)))
                            .overlay(Circle().strokeBorder(.white.opacity(0.6), lineWidth: 2))
                    }
                    .buttonStyle(PressStyle())
                    .accessibilityLabel("Back")
                    VStack(alignment: .leading, spacing: 2) {
                        Text(playback.heading).font(CueType.body(17, 600))
                        if !playback.subheading.isEmpty { Text(playback.subheading).font(CueType.body(13.6)).foregroundStyle(Color.cueDim) }
                    }
                    .lineLimit(1)
                }
                .padding(.top, 20)
                .padding(.horizontal, 60)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
    }

    // ---- Doing things ----

    private func togglePlay() {
        show(playback.playing ? .pause : .play)
        playback.togglePlay()
        wake()
    }

    private func skip(_ seconds: Double) {
        playback.skip(seconds)
        show(seconds < 0 ? .back : .forward)
        wake()
    }

    private func change(_ step: Int) {
        if let ch = playback.neighbour(step) { playback.tune(to: ch) }
        wake()
    }

    // The controls fade three seconds after the last touch, while it plays.
    private func wake() {
        withAnimation(.easeOut(duration: 0.2)) { shown = true }
        hide?.cancel()
        guard shot.isEmpty else { return }
        hide = Task {
            try? await Task.sleep(for: .seconds(3))
            guard !Task.isCancelled, playback.playing, scrub == nil, panel == nil else { return }
            withAnimation(.easeOut(duration: 0.35)) { shown = false }
        }
    }
}

// ---- Menus ----

private struct MenuBox<Content: View>: View {
    let title: String
    @ViewBuilder let content: () -> Content

    var body: some View {
        FitScroll {
            VStack(alignment: .leading, spacing: 0) {
                MenuHead(title)
                content()
            }
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

private struct MenuHead: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        Text(text).font(CueType.body(16.8, 700)).padding(.horizontal, 18).padding(.top, 8).padding(.bottom, 10)
    }
}

private struct MenuRow: View {
    let title: String
    let hint: String
    let on: Bool
    let off: Bool
    let action: () -> Void

    init(_ title: String, hint: String = "", on: Bool = false, off: Bool = false, action: @escaping () -> Void) {
        self.title = title
        self.hint = hint
        self.on = on
        self.off = off
        self.action = action
    }

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 2) {
                Text((on ? "✓ " : "") + title).font(CueType.body(15.2, on ? 700 : 400)).foregroundStyle(on ? .white : Color(rgb: 0xE4E4E7))
                if !hint.isEmpty { Text(hint).font(CueType.body(12.5)).foregroundStyle(Color(rgb: 0xA1A1AA)) }
            }
            .multilineTextAlignment(.leading)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
            .opacity(off ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(off)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// The film's languages, when it has more than one.
@MainActor
private struct SoundRows: View {
    @ObservedObject var playback: PhonePlayback
    let done: () -> Void
    @State private var group: AVMediaSelectionGroup?

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let group, group.options.count > 1 {
                MenuHead("Sound")
                ForEach(group.options, id: \.self) { o in
                    MenuRow(o.displayName, on: playback.player?.currentItem?.currentMediaSelection.selectedMediaOption(in: group) == o) {
                        playback.player?.currentItem?.select(o, in: group)
                        done()
                    }
                }
            }
        }
        .task {
            guard let asset = playback.player?.currentItem?.asset else { return }
            group = try? await asset.loadMediaSelectionGroup(for: .audible)
        }
    }
}

// ---- The time bar ----

// Drag anywhere along it. A frame from there and its time show above your
// finger, and it goes there when you let go.
@MainActor
private struct TimeBar: View {
    @ObservedObject var playback: PhonePlayback
    @Binding var scrub: Double?
    let touched: () -> Void
    let released: () -> Void
    @State private var frame = ""

    var body: some View {
        let total = playback.duration
        let at = scrub ?? playback.position
        let active = scrub != nil
        HStack(spacing: 14) {
            GeometryReader { g in
                let w = g.size.width
                let x = w * share(at, total)
                ZStack(alignment: .leading) {
                    ZStack(alignment: .leading) {
                        Color.white.opacity(0.25)
                        Color.white.opacity(0.4).frame(width: w * share(playback.loaded, total))
                        Color.cueAccent.frame(width: x)
                    }
                    .frame(height: active ? 7 : 4)
                    .clipShape(Capsule())
                    Circle().fill(Color.cueAccent).frame(width: 16, height: 16)
                        .scaleEffect(active ? 1.15 : 0.8)
                        .offset(x: x - 8)
                }
                .frame(height: 22)
                .animation(.easeOut(duration: 0.12), value: active)
                .overlay(alignment: .bottomLeading) { if active { tip(at, x, w) } }
                .frame(height: 44)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { v in
                            guard total > 0 else { return }
                            if scrub == nil { touched() }
                            scrub = min(max(Double(v.location.x / w), 0), 1) * total
                        }
                        .onEnded { _ in
                            if let s = scrub { playback.seek(to: s) }
                            scrub = nil
                            released()
                        }
                )
                .offset(y: -11)
            }
            .frame(height: 22)
            Text(PlayerTimeline.time(max(total - at, 0)))
                .font(CueType.body(15.2).monospacedDigit())
                .frame(minWidth: 56, alignment: .trailing)
        }
        .accessibilityElement()
        .accessibilityLabel("Time")
        .accessibilityValue("\(PlayerTimeline.time(at)) of \(PlayerTimeline.time(total))")
        .accessibilityAdjustableAction { way in playback.skip(way == .increment ? 10 : -10) }
        .task(id: scrub.map { Int($0 / 10) * 10 }) {
            guard let s = scrub, !playback.thumbs.isEmpty else { frame = ""; return }
            try? await Task.sleep(for: .milliseconds(120))
            guard !Task.isCancelled else { return }
            let token = playback.thumbs.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
            frame = "/api/thumb?u=\(token)&t=\(Int(s / 10) * 10)"
        }
    }

    private func share(_ t: Double, _ total: Double) -> CGFloat {
        CGFloat(total > 0 ? min(max(t / total, 0), 1) : 0)
    }

    private func tip(_ at: Double, _ x: CGFloat, _ w: CGFloat) -> some View {
        let wide: CGFloat = playback.thumbs.isEmpty ? 72 : 192
        return VStack(spacing: 4) {
            if !playback.thumbs.isEmpty {
                ZStack {
                    Color.black
                    Art(source: frame, edge: 184, card: false)
                }
                .frame(width: 184, height: 104)
            }
            Text(PlayerTimeline.time(at)).font(CueType.body(13.6).monospacedDigit())
        }
        .padding(4)
        .frame(width: wide)
        .background(Color(rgb: 0x141414).opacity(0.95), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
        .offset(x: min(max(x - wide / 2, 0), w - wide), y: -26)
        .allowsHitTesting(false)
    }
}

// ---- Up next ----

@MainActor
private struct UpNextCard: View {
    let next: WatchEpisode
    let left: Double
    let play: () -> Void
    let stay: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Color(rgb: 0x1A1B1F)
                Art(source: next.stillUrl, edge: 380)
            }
            .aspectRatio(16 / 9, contentMode: .fit)
            .frame(maxHeight: 150)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .padding(.bottom, 14)
            Text("Up next").font(CueType.body(13.3, 600)).foregroundStyle(Color.cueDim)
            Text("S\(next.season):E\(next.episode)").foregroundStyle(Color.cueDim).padding(.top, 4)
            Text(next.title).font(CueType.display(22.4, 650)).lineLimit(2).padding(.top, 2)
            if let o = next.overview, !o.isEmpty {
                Text(o).font(CueType.body(14.4)).lineSpacing(2).foregroundStyle(Color.cueDim).lineLimit(3).padding(.top, 8)
            }
            HStack(spacing: 8) {
                Button(action: play) {
                    IconLabel("Next episode", "play")
                        .font(CueType.body(15, 600))
                        .foregroundStyle(Color.cueInk)
                        .padding(.horizontal, 18)
                        .frame(height: 46)
                        .background {
                            GeometryReader { g in
                                ZStack(alignment: .leading) {
                                    Color.white
                                    Color.black.opacity(0.18).frame(width: g.size.width * CGFloat(1 - left / 20))
                                        .animation(.linear(duration: 0.25), value: left)
                                }
                            }
                        }
                        .clipShape(Capsule())
                }
                .buttonStyle(PressStyle())
                Button("Watch credits", action: stay).buttonStyle(PhonePill())
            }
            .fixedSize()
            .padding(.top, 16)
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

// ---- Lists over the picture ----

// A season's episodes, to play another from here.
@MainActor
private struct PlayerEpisodes: View {
    @EnvironmentObject var cue: Cue
    @ObservedObject var playback: PhonePlayback
    let done: () -> Void
    @State private var seasons: [SeasonInfo] = []
    @State private var season = "1"
    @State private var episodes: [WatchEpisode] = []

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                MenuHead("Episodes")
                Spacer()
                if seasons.count > 1 {
                    PickPill(options: seasons.map { ("\($0.number)", $0.name.isEmpty ? "Season \($0.number)" : $0.name) }, value: $season).padding(.trailing, 14)
                }
            }
            .padding(.top, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 4) { ForEach(episodes) { row($0).id($0.id) } }.padding(.bottom, 10)
                }
                .onChange(of: episodes) { _, _ in
                    if let r = playback.request, "\(r.season)" == season { proxy.scrollTo("\(r.season)-\(r.episode)", anchor: .center) }
                }
            }
        }
        .task {
            guard let r = playback.request else { return }
            season = "\(r.season)"
            if let t = try? await cue.title("tv", r.tmdbId) { seasons = (t.seasons ?? []).filter { $0.number > 0 } }
        }
        .task(id: season) {
            guard let r = playback.request, let n = Int(season) else { return }
            if let list = try? await cue.season(r.tmdbId, n) { episodes = list }
        }
    }

    private func row(_ ep: WatchEpisode) -> some View {
        let current = playback.request?.season == ep.season && playback.request?.episode == ep.episode
        return Button {
            playback.playEpisode(season: ep.season, episode: ep.episode, title: ep.title, start: ep.finished == true ? 0 : -1)
            done()
        } label: {
            HStack(spacing: 12) {
                ZStack(alignment: .bottom) {
                    Color.cuePanel
                    Art(source: ep.stillUrl, edge: 112)
                    if let p = ep.progress, p > 0, ep.finished != true { ProgressLine(fraction: p, accent: .cueAccent) }
                }
                .frame(width: 104, height: 58)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(ep.episode). \(ep.title)").font(CueType.body(14.4, 600)).lineLimit(2)
                    Text(current ? "Playing now" : ep.coming ?? (ep.runtime.map { "\($0)m" } ?? "")).font(CueType.body(12.5)).foregroundStyle(Color(rgb: 0xA1A1AA))
                }
                .multilineTextAlignment(.leading)
                Spacer(minLength: 0)
                if ep.finished == true { CueIcon("check", size: 16).foregroundStyle(Color.cueDim) }
            }
            .padding(.horizontal, 14).padding(.vertical, 6)
            .background(Color.white.opacity(current ? 0.08 : 0))
            .contentShape(Rectangle())
            .opacity(ep.aired == false ? 0.4 : 1)
        }
        .buttonStyle(.plain)
        .disabled(ep.aired == false)
    }
}

// The list Live TV was showing, to change channel from here.
@MainActor
private struct PlayerChannels: View {
    @ObservedObject var playback: PhonePlayback
    let done: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            MenuHead("Channels").padding(.top, 8)
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(playback.channels) { ch in
                            let on = here == ch.id
                            Button { playback.tune(to: ch); done() } label: {
                                HStack(spacing: 12) {
                                    ChannelLogo(channel: ch, width: 52, height: 38, radius: 6)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(ch.name).font(CueType.body(14.4, 600))
                                        if let now = ch.now { Text(now.title).font(CueType.body(12.5)).foregroundStyle(Color(rgb: 0xA1A1AA)) }
                                    }
                                    .lineLimit(1)
                                    Spacer(minLength: 0)
                                }
                                .padding(.horizontal, 14).padding(.vertical, 6)
                                .background(Color.white.opacity(on ? 0.1 : 0))
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(on ? .isSelected : [])
                            .id(ch.id)
                        }
                    }
                    .padding(.bottom, 10)
                }
                .onAppear { if let here { proxy.scrollTo(here, anchor: .center) } }
            }
        }
    }

    private var here: Channel.ID? {
        if case .live(let ch) = playback.source { return ch.id }
        return nil
    }
}
