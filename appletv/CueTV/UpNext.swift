import SwiftUI

// Up next, at the credits (Fire TV's): as the credits start the picture
// steps back into the left half of the screen and the next episode shows
// beside it: its still, name and story, Next episode (filling up as it
// counts down) and Watch credits. At the end of the count the next episode
// plays on. Watch credits (or Back) puts the picture back.

@MainActor
struct UpNextLayout<Player: View>: View {
    @ObservedObject var playback: Playback
    @ViewBuilder var player: () -> Player

    var body: some View {
        GeometryReader { g in
            let aside = playback.upNext != nil
            let f: CGFloat = aside ? 0.5 : 1
            ZStack(alignment: .topLeading) {
                player()
                    .frame(width: g.size.width * f, height: g.size.height * f)
                    .clipShape(RoundedRectangle(cornerRadius: aside ? 18 : 0, style: .continuous))
                    .shadow(color: .black.opacity(aside ? 0.6 : 0), radius: 30, y: 12)
                    .offset(x: aside ? 96 : 0, y: (g.size.height - g.size.height * f) / 2)
                if let next = playback.upNext {
                    UpNextPanel(playback: playback, episode: next)
                        .frame(width: 640)
                        .offset(x: g.size.width - 640 - 96, y: 0)
                        .frame(height: g.size.height)
                        .transition(.opacity.combined(with: .offset(x: 40)).animation(.cueSettle(0.45).delay(0.15)))
                }
            }
            .animation(.cueSettle(0.45), value: aside)
        }
        .ignoresSafeArea()
    }
}

@MainActor
private struct UpNextPanel: View {
    @ObservedObject var playback: Playback
    let episode: WatchEpisode
    @FocusState private var focus: Choice?
    private enum Choice { case next, credits }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Artwork(url: episode.stillUrl.map { $0.replacingOccurrences(of: "/w300/", with: "/w780/") }, label: "")
                .frame(width: 640, height: 360)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            Text(playback.stillWatching ? "Still watching?" : "Up next")
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(Color(rgb: 0xA9AAB0))
                .padding(.top, 30)
            Text("S\(episode.season) · E\(episode.episode)" + (episode.runtime.map { $0 > 0 ? " · \($0) min" : "" } ?? ""))
                .font(.system(size: 24))
                .foregroundStyle(Color(rgb: 0xC7C8CC))
                .padding(.top, 6)
            Text(episode.title.isEmpty ? "The next episode" : episode.title)
                .font(.system(size: 44, weight: .bold))
                .lineLimit(2)
                .padding(.top, 4)
            if let about = episode.overview, !about.isEmpty {
                Text(about)
                    .font(.system(size: 22))
                    .foregroundStyle(Color(rgb: 0xA9AAB0))
                    .lineLimit(3)
                    .lineSpacing(4)
                    .padding(.top, 12)
            }
            HStack(spacing: 24) {
                Button { playback.playUpNext() } label: {
                    Text(nextLabel)
                        .font(.system(size: 26, weight: .semibold))
                        .monospacedDigit()
                        .padding(.horizontal, 34)
                        .padding(.vertical, 18)
                }
                .buttonStyle(CountdownButtonStyle(progress: counting ? 1 - playback.upNextLeft / playback.upNextSeconds : 0))
                .focused($focus, equals: .next)
                Button { playback.watchCredits() } label: {
                    Text("Watch credits")
                        .font(.system(size: 26, weight: .semibold))
                        .padding(.horizontal, 34)
                        .padding(.vertical, 18)
                }
                .buttonStyle(CountdownButtonStyle(progress: 0, plain: true))
                .focused($focus, equals: .credits)
            }
            .padding(.top, 34)
            .focusSection()
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .onAppear { focus = .next }
        // Back puts the picture back, as Watch credits does.
        .onExitCommand { playback.watchCredits() }
    }

    private var counting: Bool { PlaybackPrefs.autoplay && !playback.stillWatching }

    private var nextLabel: String {
        counting ? "Next episode in \(max(Int(playback.upNextLeft.rounded(.up)), 1))" : "Next episode"
    }
}

// Up next's buttons: Next episode white, with a darker band sweeping across
// as it counts; Watch credits a soft glass. The highlighted one is full and
// a touch bigger, the other dimmed.
private struct CountdownButtonStyle: ButtonStyle {
    let progress: Double
    var plain = false

    func makeBody(configuration: Configuration) -> some View {
        CountdownBody(configuration: configuration, progress: progress, plain: plain)
    }

    private struct CountdownBody: View {
        let configuration: Configuration
        let progress: Double
        let plain: Bool
        @Environment(\.isFocused) private var focused

        var body: some View {
            configuration.label
                .foregroundStyle(plain ? Color.white : Color(rgb: 0x0B0C0F))
                .background {
                    let shape = RoundedRectangle(cornerRadius: 14, style: .continuous)
                    ZStack(alignment: .leading) {
                        shape.fill(plain ? Color.white.opacity(0.2) : Color.white)
                        if !plain {
                            GeometryReader { g in
                                Rectangle().fill(Color.black.opacity(0.18))
                                    .frame(width: g.size.width * min(max(progress, 0), 1))
                            }
                            .clipShape(shape)
                        }
                    }
                }
                .opacity(focused ? 1 : 0.7)
                .scaleEffect(configuration.isPressed ? 0.97 : focused ? 1.06 : 1)
                .animation(.cueSettle(0.15), value: focused)
        }
    }
}
