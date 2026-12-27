import AVKit
import SwiftUI

enum PlayerPanel: String {
    case episodes = "Episodes"
    case tracks = "Audio & Subtitles"
    case speed = "Playback Speed"
    case more = "More"
}

func speedLabel(_ speed: Float) -> String { String(format: "%g×", speed) }

@MainActor
struct PlayerMenus: View {
    let panel: PlayerPanel
    @ObservedObject var playback: Playback
    let player: AVPlayer
    let done: () -> Void
    @Namespace private var menuScope
    private static let rates: [Float] = [0.5, 0.75, 1, 1.25, 1.5, 1.75, 2]
    @FocusState private var focusedRate: Float?
    @FocusState private var doneFocused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 36) {
            HStack(spacing: 30) {
                Text(panel.rawValue).font(.system(size: 46, weight: .bold))
                Spacer()
                Button("Done", action: done).buttonStyle(PillStyle())
                    .accessibilityIdentifier("player.done")
                    .focused($doneFocused)
            }
            switch panel {
            case .episodes:
                EpisodeMenu(request: playback.request) { episode in
                    if episode.season == playback.request.season && episode.episode == playback.request.episode {
                        done()
                    } else {
                        playback.chooseEpisode(episode, from: player)
                    }
                }
            case .tracks:
                if let item = player.currentItem {
                    TrackMenu(item: item, playback: playback)
                }
            case .more:
                MoreMenu(playback: playback, done: done)
            case .speed:
                HStack(spacing: 12) {
                    ForEach(Self.rates, id: \.self) { speed in
                        Button(speedLabel(speed)) {
                            guard player === playback.player else { return }
                            playback.setSpeed(speed)
                            done()
                        }
                        .buttonStyle(ChoiceStyle(selected: playback.speed == speed, accent: .white))
                        .accessibilityIdentifier("player.rate.\(Int(speed * 100))")
                        .focused($focusedRate, equals: speed)
                        .prefersDefaultFocus(playback.speed == speed, in: menuScope)
                        // Route from the button that received this press.
                        // tvOS may already have advanced the row's focus.
                        .onMoveCommand { direction in
                            guard focusedRate == speed, let index = Self.rates.firstIndex(of: speed) else { return }
                            switch direction {
                            case .left where index > 0: focusedRate = Self.rates[index - 1]
                            case .right where index + 1 < Self.rates.count: focusedRate = Self.rates[index + 1]
                            case .up: doneFocused = true
                            default: break
                            }
                        }
                    }
                }
                .focusSection()
                .task {
                    await Task.yield()
                    if !Task.isCancelled, focusedRate == nil { focusedRate = playback.speed }
                }
            }
        }
        .padding(60)
        .frame(maxWidth: panel == .speed || panel == .more ? 1170 : 1620)
        .background(.black.opacity(0.92), in: RoundedRectangle(cornerRadius: 24))
        .focusScope(menuScope)
    }
}

@MainActor
private struct TrackMenu: View {
    let item: AVPlayerItem
    @ObservedObject var playback: Playback
    @State private var sound: AVMediaSelectionGroup?
    @State private var subtitles: AVMediaSelectionGroup?
    @State private var selection: AVMediaSelection?

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            column("Audio", group: sound, captions: false)
            column("Subtitles", group: subtitles, captions: true)
            SubtitleStyleColumn(playback: playback)
        }
        .frame(height: 510)
        .task {
            let audio = try? await item.asset.loadMediaSelectionGroup(for: .audible)
            guard !Task.isCancelled else { return }
            let legible = try? await item.asset.loadMediaSelectionGroup(for: .legible)
            guard !Task.isCancelled, item === playback.player?.currentItem else { return }
            sound = audio
            subtitles = legible
            selection = item.currentMediaSelection
        }
        .onReceive(NotificationCenter.default.publisher(for: AVPlayerItem.mediaSelectionDidChangeNotification, object: item)) { _ in
            selection = item.currentMediaSelection
        }
    }

    private func column(_ title: String, group: AVMediaSelectionGroup?, captions: Bool) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text(title).font(.system(size: 30, weight: .bold))
            if let group, !group.options.isEmpty {
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if captions && group.allowsEmptySelection {
                            track("Off", option: nil, group: group, captions: true)
                        }
                        ForEach(group.options.indices, id: \.self) { index in
                            let option = group.options[index]
                            track(option.displayName, option: option, group: group, captions: captions)
                        }
                    }
                    .padding(18)
                }
                .focusSection()
            } else if selection == nil {
                ProgressView()
            } else {
                Text(captions ? "No subtitles for this version." : "Original audio")
                    .font(.system(size: 26)).foregroundStyle(.white.opacity(0.7))
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func track(_ label: String, option: AVMediaSelectionOption?, group: AVMediaSelectionGroup,
                       captions: Bool) -> some View {
        let selected = selection?.selectedMediaOption(in: group) == option
        let index = option.flatMap { group.options.firstIndex(of: $0) }
        let id = (captions ? "player.subtitle." : "player.audio.") + (index.map(String.init) ?? "off")
        return Button {
            playback.selectTrack(option, in: group, for: item, captions: captions)
            selection = item.currentMediaSelection
        } label: {
            HStack {
                Text(label).lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
        }
        .buttonStyle(ChoiceStyle(selected: selected, accent: .white))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// Timing, size and background, under their own heading beside the tracks.
// Earlier and Later move the lines a quarter second while the video keeps
// playing behind the panel, so they can be matched to the voices.
@MainActor
private struct SubtitleStyleColumn: View {
    @ObservedObject var playback: Playback
    @State private var size = SubtitleLook.size
    @State private var background = SubtitleLook.background

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Subtitle style").font(.system(size: 30, weight: .bold))
            ScrollView {
                VStack(alignment: .leading, spacing: 8) {
                    heading("Timing: " + SubtitleLook.timingText(playback.subtitleDelay))
                        .accessibilityIdentifier("player.subtitleTiming")
                    HStack(spacing: 8) {
                        Button("Earlier") { playback.nudgeSubtitles(later: false) }
                            .accessibilityIdentifier("player.subtitleEarlier")
                        Button("Later") { playback.nudgeSubtitles(later: true) }
                            .accessibilityIdentifier("player.subtitleLater")
                    }
                    .buttonStyle(ChoiceStyle(selected: false, accent: .white))
                    if abs(playback.subtitleDelay) >= 0.001 {
                        choice("Back in sync", selected: false, id: "player.subtitleReset") {
                            playback.resetSubtitleTiming()
                        }
                    }
                    heading("Size")
                    ForEach(SubtitleLook.sizes, id: \.0) { pair in
                        choice(pair.1, selected: size == pair.0, id: "player.subtitleSize." + pair.0) {
                            size = pair.0
                            SubtitleLook.size = pair.0
                            playback.restyleSubtitles()
                        }
                    }
                    heading("Background")
                    ForEach(SubtitleLook.backgrounds, id: \.0) { pair in
                        choice(pair.1, selected: background == pair.0, id: "player.subtitleBackground." + pair.0) {
                            background = pair.0
                            SubtitleLook.background = pair.0
                            playback.restyleSubtitles()
                        }
                    }
                }
                .padding(18)
            }
            .focusSection()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.system(size: 24, weight: .semibold)).foregroundStyle(.white.opacity(0.7))
            .padding(.top, 10)
    }

    private func choice(_ label: String, selected: Bool, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
        }
        .buttonStyle(ChoiceStyle(selected: selected, accent: .white))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

// More: marking the intro and the credits by hand (when Cue doesn't know
// them, or has them wrong), and the picture's fit or a size and place set
// by hand for titles with odd black bars.
@MainActor
private struct MoreMenu: View {
    @ObservedObject var playback: Playback
    let done: () -> Void
    @State private var note = ""

    private static let fits = [("fit", "Fit"), ("zoom", "Zoom"), ("stretch", "Stretch")]

    var body: some View {
        HStack(alignment: .top, spacing: 60) {
            if playback.canMark {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Intro & credits").font(.system(size: 30, weight: .bold)).padding(.bottom, 6)
                    if playback.request.kind == "tv" {
                        choice(playback.skips?.introMarked == true ? "Mark the Intro Again" : "Mark the Intro",
                               id: "player.markIntro") {
                            playback.startMarking()
                        }
                    }
                    choice("Credits Start Here", id: "player.markCredits") {
                        note = playback.markCreditsHere()
                    }
                    if playback.request.kind == "tv", playback.skips?.introMarked == true {
                        choice("Forget Marked Intro", id: "player.forgetIntro") {
                            playback.forgetMarked("intro")
                            note = "Marked intro forgotten."
                        }
                    }
                    if playback.skips?.creditsMarked == true {
                        choice("Forget Marked Credits", id: "player.forgetCredits") {
                            playback.forgetMarked("credits")
                            note = "Marked credits forgotten."
                        }
                    }
                    if !note.isEmpty {
                        Text(note).font(.system(size: 22)).foregroundStyle(.white.opacity(0.75))
                            .fixedSize(horizontal: false, vertical: true).padding(.top, 8)
                    }
                }
                .focusSection()
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            VStack(alignment: .leading, spacing: 8) {
                Text("Picture").font(.system(size: 30, weight: .bold)).padding(.bottom, 6)
                ForEach(Self.fits, id: \.0) { pair in
                    choice(pair.1, selected: playback.adjust == nil && playback.fit == pair.0, id: "player.fit." + pair.0) {
                        playback.setFit(pair.0)
                    }
                }
                choice(playback.adjust == nil ? "Adjust by Hand" : "Adjusted by Hand", selected: playback.adjust != nil,
                       id: "player.adjust") {
                    playback.startAdjusting()
                }
            }
            .focusSection()
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private func choice(_ label: String, selected: Bool = false, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(label).lineLimit(1)
                Spacer()
                if selected { Image(systemName: "checkmark") }
            }
        }
        .buttonStyle(ChoiceStyle(selected: selected, accent: .white))
        .accessibilityIdentifier(id)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

@MainActor
private struct EpisodeMenu: View {
    @EnvironmentObject var cue: Cue
    let request: PlayRequest
    let select: (WatchEpisode) -> Void
    @State private var seasons: [SeasonInfo] = []
    @State private var season: Int?
    @State private var episodes: [WatchEpisode] = []
    @State private var message = ""
    @State private var retry = 0
    private var number: Int { season ?? request.season }

    var body: some View {
        VStack(alignment: .leading, spacing: 22) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(seasons, id: \.number) { s in
                        Button(s.name.isEmpty ? "Season \(s.number)" : s.name) {
                            guard s.number != number else { return }
                            episodes = []
                            message = ""
                            season = s.number
                        }
                        .buttonStyle(ChoiceStyle(selected: s.number == number, accent: .white))
                    }
                }
                .padding(12)
            }
            .frame(height: 94)
            .focusSection()
            if !message.isEmpty {
                Text(message).font(.system(size: 28))
                Button("Retry") { retry += 1 }.buttonStyle(PillStyle())
            } else if episodes.isEmpty {
                ProgressView()
            } else {
                ScrollViewReader { proxy in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 44) {
                            ForEach(episodes) { episode in
                                VStack(alignment: .leading, spacing: 12) {
                                    Text(episode.season == request.season && episode.episode == request.episode
                                         ? "NOW PLAYING" : "EPISODE \(episode.episode)")
                                        .font(.system(size: 20, weight: .bold)).foregroundStyle(.white.opacity(0.8))
                                    EpisodeCard(episode: episode) {
                                        guard episode.aired != false, episode.season == number else { return }
                                        select(episode)
                                    }
                                    .disabled(episode.aired == false)
                                }
                                .id(episode.id)
                            }
                        }
                        .padding(.horizontal, 26).padding(.vertical, 14)
                    }
                    .onAppear {
                        if number == request.season {
                            proxy.scrollTo("\(number)-\(request.episode)", anchor: .center)
                        }
                    }
                }
                .focusSection()
            }
            Spacer(minLength: 0)
        }
        .frame(height: 614)
        .task {
            let fetched = try? await cue.title("tv", request.tmdbId)
            guard !Task.isCancelled else { return }
            seasons = fetched?.seasons ?? []
            if !seasons.contains(where: { $0.number == request.season }) {
                seasons.append(SeasonInfo(number: request.season, name: "Season \(request.season)", episodes: 0))
            }
        }
        .task(id: "\(number)-\(retry)") {
            let requested = number
            message = ""
            do {
                let list = try await cue.season(request.tmdbId, requested)
                guard !Task.isCancelled, number == requested else { return }
                episodes = list.filter { $0.season == requested }
                if episodes.isEmpty { message = "No episodes available for this season." }
            } catch {
                if !Task.isCancelled, number == requested { message = "Couldn’t load this season." }
            }
        }
    }
}

// ---- The version list ----
//
// Every version Cue found for a film or an episode, in the order Play tries
// them (the first is what Play picks by itself), each with its picture,
// HDR, sound, size and where it came from, to pick the one to play. Opened
// by Play with Streaming quality > Pick version myself on (Other version
// then too), and from a title page's Choose a version.
struct VersionPickerView: View {
    @EnvironmentObject var cue: Cue
    let request: PlayRequest
    let current: Int // the option playing now; 0 before anything plays
    let pick: (VersionRow) -> Void
    let close: () -> Void
    @State private var list: VersionList?
    @State private var problem = ""
    @FocusState private var focus: String?

    var body: some View {
        ZStack(alignment: .trailing) {
            Color.black.opacity(0.75).ignoresSafeArea()
            VStack(alignment: .leading, spacing: 18) {
                Text("Choose a version").font(.system(size: 44, weight: .bold))
                Text([list?.title ?? request.title, count].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 26)).foregroundStyle(.white.opacity(0.65)).lineLimit(1)
                if let rows = list?.versions {
                    if rows.isEmpty {
                        Text(problem.isEmpty ? "No versions were found." : problem).font(.system(size: 26)).foregroundStyle(.white.opacity(0.8))
                        Button("Back", action: close).buttonStyle(PillStyle(primary: true)).focused($focus, equals: "back")
                    } else {
                        ScrollViewReader { reader in
                            ScrollView {
                                LazyVStack(spacing: 14) {
                                    ForEach(Array(rows.enumerated()), id: \.element.id) { i, v in
                                        Button { pick(v) } label: { VersionLine(v: v, best: i == 0, playing: v.option == current) }
                                            .buttonStyle(VersionLineStyle())
                                            .focused($focus, equals: v.id)
                                            .id(v.id)
                                    }
                                }
                                .padding(.vertical, 12).padding(.horizontal, 16)
                            }
                            .scrollClipDisabled()
                            .onAppear {
                                let at = rows.first(where: { $0.option == current }) ?? rows[0]
                                reader.scrollTo(at.id, anchor: .center)
                                focus = at.id
                            }
                        }
                    }
                } else if problem.isEmpty {
                    HStack(spacing: 20) {
                        LoadingMark()
                        Text("Finding every version…").font(.system(size: 26)).foregroundStyle(.white.opacity(0.8))
                    }
                } else {
                    Text(problem).font(.system(size: 26)).foregroundStyle(.white.opacity(0.8))
                    Button("Back", action: close).buttonStyle(PillStyle(primary: true)).focused($focus, equals: "back")
                }
            }
            .padding(48)
            .frame(width: 1100, alignment: .leading)
            .frame(maxHeight: .infinity, alignment: .top)
            .background(Color(rgb: 0x1B1D22).opacity(0.97), in: RoundedRectangle(cornerRadius: 28, style: .continuous))
            .padding(.vertical, 60).padding(.trailing, 80)
            .focusSection()
        }
        .onExitCommand(perform: close)
        .task {
            do {
                list = try await cue.versions(request)
                if list?.versions.isEmpty == true { focus = "back" }
            } catch is CancellationError {
            } catch {
                problem = error.localizedDescription
                focus = "back"
            }
        }
    }

    private var count: String {
        guard let n = list?.versions.count else { return "" }
        return n == 1 ? "1 version found" : "\(n) versions found"
    }
}

private struct VersionLine: View {
    let v: VersionRow
    let best: Bool
    let playing: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 24) {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 10) {
                    if let r = v.resolution ?? (v.youtube == true ? "YouTube" : nil), !r.isEmpty { tag(r) }
                    if let h = v.hdr, !h.isEmpty { tag(h) }
                    if best { mark("BEST MATCH") }
                    if playing { mark("PLAYING") }
                }
                if !v.details.isEmpty { Text(v.details).font(.system(size: 26, weight: .semibold)).lineLimit(1) }
                Text(v.release).font(.system(size: 20)).opacity(0.65).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .trailing, spacing: 6) {
                if !v.size.isEmpty { Text(v.size).font(.system(size: 28, weight: .bold)) }
                Text(v.source).font(.system(size: 20)).opacity(0.7)
            }
        }
    }

    private func tag(_ s: String) -> some View {
        Text(s).font(.system(size: 18, weight: .bold))
            .padding(.horizontal, 10).padding(.vertical, 2)
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).strokeBorder(.primary.opacity(0.5), lineWidth: 2))
    }

    private func mark(_ s: String) -> some View {
        Text(s).font(.system(size: 18, weight: .bold)).tracking(1.2).foregroundStyle(CueLook.accent)
    }
}

private struct VersionLineStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View { LineBody(configuration: configuration) }

    private struct LineBody: View {
        let configuration: ButtonStyleConfiguration
        @Environment(\.isFocused) private var focused
        @Environment(\.accessibilityReduceMotion) private var still

        var body: some View {
            configuration.label
                .padding(.horizontal, 26).padding(.vertical, 18)
                .foregroundStyle(focused ? Look.ink : .white)
                .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(focused ? Color.white : Color.white.opacity(0.06)))
                .scaleEffect(focused && !still ? 1.02 : 1)
                .animation(still ? nil : Look.settle, value: focused)
        }
    }
}
