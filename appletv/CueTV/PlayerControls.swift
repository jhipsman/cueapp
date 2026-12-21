import AVKit
import SwiftUI

// One focus surface at a time. Back unwinds a selection or sheet before
// it hides the transport, and only then leaves the player.
@MainActor
struct PlayerControls: View {
    @ObservedObject var playback: Playback
    let player: AVPlayer
    @Binding var panel: PlayerPanel?
    let close: () -> Void

    private typealias Control = PlaybackControl

    @FocusState private var focus: Control?
    @Namespace private var transportScope
    @State private var visible = true
    @State private var returnTo: Control = .play
    @State private var entry: Control = .play
    @State private var lastAction = Date()
    @State private var clock = PlayerTimeline(position: 0, duration: 0)
    @State private var paused = false
    @State private var waiting = false
    @State private var preview: Double?
    @State private var resumeAfterSelection = false
    @State private var watchingCredits = false
    @State private var countdown = NextCountdown()
    @State private var lastMove = Date.distantPast
    @State private var repeats = 0

    private var nearEnd: Bool { playback.upNext != nil && clock.offerNext(playback.skips) }
    private var hasCredits: Bool { clock.credits(playback.skips) != nil }
    private var showNext: Bool { nearEnd && !watchingCredits && !visible && panel == nil }

    // Marking the intro or adjusting the picture: the arrows, Select and
    // Back are theirs until done.
    private var inMode: Bool { playback.marking != nil || playback.adjusting }

    var body: some View {
        ZStack {
            if inMode {
                modeSurface
            } else if visible {
                // Keep the button identities across a menu. Recreating the
                // row on Back makes tvOS pick the timeline above it.
                transport
                    .focusScope(transportScope)
                    .disabled(panel != nil)
                    .accessibilityHidden(panel != nil)
                    .opacity(panel == nil ? 1 : 0)
                    .task(id: panel) {
                        guard panel == nil else { return }
                        // Let SwiftUI re-enable the row before moving focus.
                        await Task.yield()
                        guard !Task.isCancelled, panel == nil, visible else { return }
                        focus = entry
                    }
            } else if showNext, let episode = playback.upNext {
                nextCard(episode)
            } else if let prompt = clock.prompt(playback.skips) {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        skip(prompt).onMoveCommand(perform: reveal)
                    }
                }
            } else {
                Button(action: toggle) {
                    Color.clear.contentShape(Rectangle())
                }
                .buttonStyle(TransportSurface())
                .accessibilityLabel(paused ? "Play" : "Pause")
                .onMoveCommand(perform: reveal)
            }
            if let panel {
                PlayerMenus(panel: panel, playback: playback, player: player, done: dismissPanel)
                    .onExitCommand(perform: dismissPanel)
            }
            if waiting && panel == nil && preview == nil {
                LoadingMark().allowsHitTesting(false)
            }
            if !inMode && panel == nil && !playback.markNote.isEmpty {
                VStack {
                    banner(playback.markNote)
                    Spacer()
                }
                .allowsHitTesting(false)
                .task(id: playback.markNote) {
                    do { try await Task.sleep(for: .seconds(5)) } catch { return }
                    playback.markNote = ""
                }
            }
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 40).padding(.vertical, 24)
        .onPlayPauseCommand {
            if inMode { playback.toggle() }
            else if panel != nil { dismissPanel() }
            else if preview != nil { finishScrub(commit: true) }
            else { toggle() }
        }
        .onExitCommand {
            if playback.adjusting { playback.finishAdjusting() }
            else if playback.marking != nil { playback.cancelMarking() }
            else if panel != nil { dismissPanel() }
            else if preview != nil { finishScrub(commit: false) }
            else if visible { visible = false }
            else if showNext { watchingCredits = true }
            else { close() }
        }
        .onChange(of: inMode) { _, on in
            // Chosen in More: the panel closes and the picture plays on
            // with only the mode's note over it.
            guard on else { return }
            panel = nil
            visible = false
            preview = nil
            resumeIfNeeded()
        }
        .onChange(of: focus) { _, value in
            if value != nil { lastAction = .now }
            if value != nil, value != .timeline, preview != nil {
                preview = nil
                resumeIfNeeded()
            }
        }
        .task {
            while !Task.isCancelled, player === playback.player {
                refresh()
                do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            }
        }
    }

    private func refresh() {
        clock = playback.timeline
        paused = player.timeControlStatus == .paused
        waiting = player.timeControlStatus == .waitingToPlayAtSpecifiedRate
        if !nearEnd {
            watchingCredits = false
            countdown = NextCountdown()
        }
        if focus == .skip && clock.prompt(playback.skips) == nil { focus = .play }
        if waiting || paused { lastAction = .now }
        if visible && !paused && !waiting && preview == nil && panel == nil && Date().timeIntervalSince(lastAction) > 5 {
            visible = false
        }
        let running = showNext && hasCredits && playback.autoNext && player.timeControlStatus == .playing
        countdown.tick(at: ProcessInfo.processInfo.systemUptime, running: running)
        if running, countdown.remaining <= 0, let episode = playback.upNext {
            playback.chooseEpisode(episode, from: player)
        }
    }

    private func show(_ control: Control = .play) {
        lastAction = .now
        entry = control
        if visible && panel == nil { focus = control }
        visible = true
    }

    private func toggle() {
        guard player === playback.player else { return }
        CueTrace.note(.playerAction)
        playback.toggle()
        show()
        refresh()
    }

    private func reveal(_ direction: MoveCommandDirection) {
        switch direction {
        case .left: jump(-10)
        case .right: jump(10)
        case .up: show(clock.duration > 0 ? .timeline : .play)
        default: show()
        }
    }

    private func jump(_ delta: Double) {
        guard player === playback.player else { return }
        lastAction = .now
        if !visible { show(clock.duration > 0 ? .timeline : .play) }
        CueTrace.note(.playerAction)
        playback.jump(to: playback.position + delta)
        refresh()
    }

    private func pauseForSelection() {
        resumeAfterSelection = player.timeControlStatus != .paused
        player.pause()
    }

    private func resumeIfNeeded() {
        if resumeAfterSelection, player === playback.player { player.play() }
        resumeAfterSelection = false
    }

    private func open(_ menu: PlayerPanel, from control: Control) {
        CueTrace.note(.playerMenu)
        returnTo = control
        pauseForSelection()
        panel = menu
    }

    private func dismissPanel() {
        guard panel != nil else { return }
        resumeIfNeeded()
        show(returnTo)
        panel = nil
    }

    private func scrub(_ direction: MoveCommandDirection) {
        guard direction == .left || direction == .right else {
            finishScrub(commit: false)
            focus = direction == .up && clock.prompt(playback.skips) != nil ? .skip : .play
            return
        }
        guard clock.duration > 0 else { return }
        if preview == nil { pauseForSelection() }
        let now = Date()
        repeats = now.timeIntervalSince(lastMove) < 0.45 ? repeats + 1 : 0
        lastMove = now
        let step: Double = repeats >= 10 ? 60 : (repeats >= 5 ? 30 : 10)
        CueTrace.note(.playerScrub)
        preview = clock.target((preview ?? playback.position) + (direction == .left ? -step : step))
        lastAction = now
    }

    private func finishScrub(commit: Bool) {
        if let preview {
            resumeIfNeeded()
            if commit, player === playback.player { playback.jump(to: preview) }
        }
        preview = nil
        repeats = 0
        lastMove = .distantPast
        show(.timeline)
    }

    private var actions: [Control] {
        Control.row(seekable: clock.duration > 0, series: playback.request.kind == "tv",
                    versions: playback.hasOtherVersion, next: playback.upNext != nil)
    }

    private func move(from control: Control, _ direction: MoveCommandDirection) {
        guard visible, panel == nil, focus == control else { return }
        let row = actions
        guard let index = row.firstIndex(of: control) else { return }
        lastAction = .now
        switch direction {
        case .left where index > 0: focus = row[index - 1]
        case .right where index + 1 < row.count: focus = row[index + 1]
        case .up where clock.duration > 0: focus = .timeline
        case .up where clock.prompt(playback.skips) != nil: focus = .skip
        default: break
        }
    }

    private var transport: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 8) {
                Text(playback.request.title)
                    .font(.system(size: 48, weight: .bold)).lineLimit(1)
                    .accessibilityIdentifier("player.title")
                    .traceFrame(.playerTitle)
                if !playback.request.subtitle.isEmpty {
                    Text(playback.request.subtitle).font(.system(size: 28, weight: .medium))
                        .foregroundStyle(.white.opacity(0.84)).lineLimit(1)
                        .accessibilityIdentifier("player.episode")
                        .traceFrame(.playerEpisode)
                }
            }
            .frame(maxWidth: 1150, alignment: .leading)
            Spacer()
            if let preview {
                SeekPreview(asset: player.currentItem?.asset, time: clock.itemTime(preview), titleTime: preview)
                    .frame(maxWidth: .infinity)
            } else if let prompt = clock.prompt(playback.skips) {
                HStack { Spacer(); skip(prompt).focused($focus, equals: .skip) }
            }
            if clock.duration > 0 { timeline.traceFrame(.playerTime) }
            HStack(spacing: 18) {
                let row = actions
                action(.play, paused ? "Play" : "Pause", paused ? "play.fill" : "pause.fill", run: toggle)
                if row.contains(.rewind) {
                    action(.rewind, "Back 10 seconds", "gobackward.10") { jump(-10) }
                    action(.forward, "Forward 10 seconds", "goforward.10") { jump(10) }
                    action(.start, "Start over", "backward.end.fill") {
                        lastAction = .now
                        playback.jump(to: 0)
                    }
                }
                Spacer(minLength: 12)
                if row.contains(.episodes) {
                    action(.episodes, "Episodes", "rectangle.stack", labeled: true) { open(.episodes, from: .episodes) }
                }
                action(.tracks, "Audio & Subtitles", "captions.bubble", labeled: true) { open(.tracks, from: .tracks) }
                let rate = speedLabel(playback.speed)
                transportButton(.speed, "Playback speed, " + rate, run: { open(.speed, from: .speed) }) {
                    // Reserve the same target for 1× and 1.75×. A change of
                    // speed must not push the next button away from focus.
                    Text(rate).font(.system(size: 26, weight: .semibold).monospacedDigit())
                        .lineLimit(1).frame(width: 108)
                }
                if row.contains(.version) {
                    action(.version, playback.versionLabel, "square.stack.3d.up") { playback.otherVersion() }
                }
                if row.contains(.next), let next = playback.upNext {
                    action(.next, "Next episode", "forward.end.fill", labeled: true) {
                        playback.chooseEpisode(next, from: player)
                    }
                }
                action(.more, "More", "ellipsis") { open(.more, from: .more) }
            }
            .focusSection()
            .traceFrame(.playerActions)
            Text(hint).font(.system(size: 22, weight: .medium)).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .center)
                .foregroundStyle(.white.opacity(0.82)).frame(height: 30)
                .traceFrame(.playerHint, when: !hint.isEmpty)
        }
        .background {
            LinearGradient(stops: [
                .init(color: .black.opacity(0.85), location: 0),
                .init(color: .clear, location: 0.35),
                .init(color: .clear, location: 0.55),
                .init(color: .black.opacity(0.94), location: 0.94)
            ], startPoint: .top, endPoint: .bottom)
            .padding(-160).ignoresSafeArea().allowsHitTesting(false)
        }
    }

    private func action(_ control: Control, _ label: String, _ icon: String, labeled: Bool = false,
                        run: @escaping () -> Void) -> some View {
        transportButton(control, label, run: run) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 30, weight: .semibold))
                if labeled { Text(label).font(.system(size: 25, weight: .semibold)).lineLimit(1) }
            }
            .padding(.horizontal, labeled ? 26 : 0)
        }
    }

    private func transportButton<Content: View>(_ control: Control, _ label: String, run: @escaping () -> Void,
                                                @ViewBuilder content: () -> Content) -> some View {
        Button(action: run) {
            content()
                .frame(minWidth: 78, minHeight: 78)
                .contentShape(Rectangle())
                .foregroundStyle(focus == control ? Color.black : .white)
                .background(Capsule().fill(focus == control ? Color.white : Color.black.opacity(0.25)))
        }
        .buttonStyle(TransportSurface())
        .accessibilityLabel(label)
        .accessibilityIdentifier("player.\(control)")
        .focused($focus, equals: control)
        .prefersDefaultFocus(entry == control, in: transportScope)
        .onMoveCommand { move(from: control, $0) }
    }

    private var hint: String {
        if preview != nil { return "Select to jump   ·   Back to cancel" }
        switch focus {
        case .timeline: return "Move left or right to preview"
        case .rewind: return "Back 10 seconds"
        case .forward: return "Forward 10 seconds"
        case .start: return "Start over"
        case .speed: return "Playback speed"
        case .more: return "Mark the intro or credits, and the picture"
        case .version: return playback.versionLabel
        case .next: return playback.upNext?.title ?? ""
        default: return ""
        }
    }

    private var timeline: some View {
        let selected = preview ?? clock.position
        let highlighted = focus == .timeline
        return Button {
            if preview != nil { finishScrub(commit: true) }
            else { toggle() }
        } label: {
            HStack(spacing: 26) {
                Text(PlayerTimeline.time(selected))
                GeometryReader { bounds in
                    let played = bounds.size.width * CGFloat(selected / clock.duration)
                    ZStack(alignment: .leading) {
                        Capsule().fill(.white.opacity(0.36))
                        Capsule().fill(.white).frame(width: played)
                        if highlighted {
                            Circle().fill(.white).frame(width: 28, height: 28)
                                .offset(x: played - 14)
                        }
                    }
                    .frame(height: highlighted ? 10 : 6)
                    .frame(maxHeight: .infinity)
                }
                Text("−" + PlayerTimeline.time(clock.duration - selected))
            }
            .frame(height: 52)
            .font(.system(size: 25, weight: .medium).monospacedDigit())
            .contentShape(Rectangle())
        }
        .buttonStyle(TransportSurface())
        .focused($focus, equals: .timeline)
        .prefersDefaultFocus(entry == .timeline, in: transportScope)
        .accessibilityLabel("Playback position")
        .accessibilityValue(PlayerTimeline.time(selected))
        .accessibilityIdentifier("player.timeline")
        .onMoveCommand(perform: scrub)
    }

    private func banner(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 26, weight: .semibold).monospacedDigit())
            .multilineTextAlignment(.center)
            .padding(.horizontal, 30).padding(.vertical, 16)
            .background(.black.opacity(0.86), in: RoundedRectangle(cornerRadius: 18))
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("player.modeNote")
    }

    private var modeText: String {
        let now = PlayerTimeline.time(clock.position)
        if playback.adjusting {
            let a = playback.adjust ?? .whole
            let size = "\(Int((a.sx * 100).rounded()))% wide, \(Int((a.sy * 100).rounded()))% high"
            return playback.adjustMoving
                ? "Picture position  ·  \(size)\nArrows move it   ·   Select: size   ·   Back: keep it"
                : "Picture size  ·  \(size)\nLeft and right: narrower, wider   ·   Up and down: taller, shorter   ·   Select: move   ·   Back: keep it"
        }
        let help = playback.markNote.isEmpty ? "" : "\n" + playback.markNote
        switch playback.marking {
        case .end(let from):
            return "Intro starts at \(PlayerTimeline.time(from))  ·  now \(now)\nPress Select as it ends   ·   Left and right: 10 seconds   ·   Back to stop" + help
        default:
            return "Mark the intro  ·  \(now)\nPress Select as the intro starts   ·   Left and right: 10 seconds   ·   Back to stop" + help
        }
    }

    private var modeSurface: some View {
        ZStack {
            Button {
                if playback.adjusting { playback.adjustMoving.toggle() } else { playback.markHere() }
            } label: {
                Color.clear.contentShape(Rectangle())
            }
            .buttonStyle(TransportSurface())
            .accessibilityLabel(playback.adjusting ? "Adjust the picture" : "Mark the intro")
            .accessibilityIdentifier("player.mode")
            .onMoveCommand { direction in
                guard player === playback.player else { return }
                if playback.adjusting {
                    playback.nudgePicture(direction)
                } else if direction == .left || direction == .right {
                    // A plain jump: the transport stays hidden.
                    playback.jump(to: playback.position + (direction == .left ? -10 : 10))
                    refresh()
                }
            }
            VStack {
                banner(modeText)
                Spacer()
            }
            .allowsHitTesting(false)
        }
    }

    private func skip(_ prompt: PlayerTimeline.Prompt) -> some View {
        Button {
            guard player === playback.player, playback.timeline.prompt(playback.skips) == prompt else { return }
            CueTrace.note(.playerAction)
            playback.jump(to: prompt.end)
            visible = false
            refresh()
        } label: {
            Label(prompt.label, systemImage: "forward.fill")
        }
        .buttonStyle(PillStyle(primary: true))
        .accessibilityIdentifier("player.skip")
    }

    private var secondsUntilNext: Int {
        let remaining = (clock.duration - clock.position) / Double(playback.speed)
        return max(1, Int(ceil(min(countdown.remaining, remaining))))
    }

    private func nextCard(_ episode: WatchEpisode) -> some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(alignment: .leading, spacing: 20) {
                    Text("UP NEXT   /   S\(episode.season) E\(episode.episode)")
                        .font(.system(size: 21, weight: .bold)).foregroundStyle(.white.opacity(0.7))
                    HStack(spacing: 24) {
                        Artwork(url: episode.stillUrl, label: episode.title)
                            .frame(width: 218, height: 123).clipped()
                        VStack(alignment: .leading, spacing: 8) {
                            Text(episode.title).font(.system(size: 30, weight: .bold)).lineLimit(2)
                            if let story = episode.overview {
                                Text(story).font(.system(size: 22)).lineLimit(2).foregroundStyle(.white.opacity(0.76))
                            }
                        }
                    }
                    HStack(spacing: 20) {
                        Button {
                            playback.chooseEpisode(episode, from: player)
                        } label: {
                            Label(playback.autoNext && hasCredits ? "Play in \(secondsUntilNext)" : "Next Episode",
                                  systemImage: "play.fill").monospacedDigit()
                        }
                        .buttonStyle(PillStyle(primary: true))
                        Button(hasCredits ? "Watch Credits" : "Keep Watching") { watchingCredits = true }.buttonStyle(PillStyle())
                    }
                }
                .padding(36).frame(width: 770, alignment: .leading)
                .background(.black.opacity(0.9), in: RoundedRectangle(cornerRadius: 20))
            }
        }
    }
}

private struct TransportSurface: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.72 : 1)
    }
}

// Request a single reduced-size image after the remote settles. Some HLS
// sources lack thumbnail tracks. The time readout works independently.
private struct SeekPreview: View {
    let asset: AVAsset?
    let time: Double?
    let titleTime: Double
    @State private var frame: (Double, CGImage)?

    var body: some View {
        VStack(spacing: 10) {
            if let frame, frame.0 == titleTime {
                Image(decorative: frame.1, scale: 1).resizable().scaledToFit()
                    .frame(width: 320, height: 180).clipShape(RoundedRectangle(cornerRadius: 10))
            }
            Text(PlayerTimeline.time(titleTime)).font(.system(size: 30, weight: .bold).monospacedDigit())
        }
        .padding(18).background(.black.opacity(0.84), in: RoundedRectangle(cornerRadius: 16))
        .task(id: titleTime) {
            guard let asset, let time else { return }
            do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
            let generator = AVAssetImageGenerator(asset: asset)
            generator.appliesPreferredTrackTransform = true
            generator.maximumSize = CGSize(width: 320, height: 180)
            let image = await withTaskCancellationHandler {
                try? await generator.image(at: CMTime(seconds: time, preferredTimescale: 600)).image
            } onCancel: {
                generator.cancelAllCGImageGeneration()
            }
            if !Task.isCancelled, let image { frame = (titleTime, image) }
        }
    }
}
