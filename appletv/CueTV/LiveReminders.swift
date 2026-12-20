import SwiftUI

// Live TV reminders on the Apple TV (Fire TV's LiveReminders): the shows
// this profile asked to be told about, set on the web or on a phone.
// Checked every half minute while Cue is open, playing or not: a show
// starting says so, and one set to "Switch to it" changes to its channel
// once it has started.

struct LiveReminder: Decodable {
    let channelId: String
    let title: String
    let start: String
    let stop: String
    let channel: String?
    let switchTo: Bool?

    private enum CodingKeys: String, CodingKey {
        case channelId, title, start, stop, channel
        case switchTo = "switch"
    }
}

@MainActor
final class LiveReminders {
    struct Due {
        let sessionID: UUID
        let channelId: String
        let title: String
        let channel: String
        let switchTo: Bool
        let started: Bool

        // What to say for a reminder that isn't switching.
        var words: String {
            (started ? "Starting now: " : "Starting in a minute: ") + title + (channel.isEmpty ? "" : " on \(channel)")
        }
    }

    // Mirror Cue's profile, channel and start-time key on each server. A
    // series can air repeatedly with the same title on the same channel.
    private struct Airing: Hashable {
        let server: String
        let profileID: Int
        let channelID: String
        let start: Date
    }
    private var delivered: [Airing: (stop: Date, switched: Bool)] = [:]

    private func current(_ session: UUID, _ cue: Cue) -> Bool {
        !Task.isCancelled && cue.stage == .ready && cue.sessionID == session
    }

    // The reminder to act on now, if any.
    func check(_ cue: Cue) async -> Due? {
        let session = cue.sessionID
        guard current(session, cue),
              let list: [LiveReminder] = try? await cue.get("/api/live/reminders"),
              current(session, cue) else { return nil }
        let now = Date()
        delivered = delivered.filter { $0.value.stop > now }
        for r in list {
            guard let start = Programme.date(r.start), let stop = Programme.date(r.stop) else { continue }
            if now < start.addingTimeInterval(-60) || now >= stop || now.timeIntervalSince(start) > 30 * 60 { continue }
            let key = Airing(server: cue.server, profileID: cue.profileId, channelID: r.channelId, start: start)
            let switchNow = r.switchTo == true && now >= start
            // An earlier announcement still allows one switch at showtime.
            if let previous = delivered[key], !switchNow || previous.switched { continue }
            delivered[key] = (stop, switchNow)
            return Due(sessionID: session, channelId: r.channelId, title: r.title, channel: r.channel ?? "",
                       switchTo: r.switchTo == true, started: now >= start)
        }
        return nil
    }

    // Says it, or for one set to switch that has started, changes to its
    // channel: in the live player if one is open, otherwise over whatever
    // is showing (a film stops, saving its place).
    func act(_ d: Due, cue: Cue) async {
        guard current(d.sessionID, cue) else { return }
        guard d.switchTo, d.started else {
            cue.say(d.words)
            return
        }
        let channels = try? await cue.channels()
        guard current(d.sessionID, cue) else { return }
        guard let ch = channels?.channels?.first(where: { $0.id == d.channelId }) else {
            cue.say(d.words)
            return
        }
        cue.say("Switching to \(ch.name): \(d.title)")
        if cue.liveOpen > 0 {
            cue.liveSwitch = ch
            return
        }
        if cue.playing != nil {
            cue.playing = nil
            try? await Task.sleep(for: .milliseconds(900)) // the film's player closes first
            guard current(d.sessionID, cue), cue.playing == nil, cue.livePlaying == nil else { return }
        }
        cue.livePlaying = ch
    }
}

// While browsing, notices sit at the bottom. During playback leave the
// transport and subtitles clear and keep the first line below the title.
@MainActor
struct NoticeBanner: ViewModifier {
    @EnvironmentObject var cue: Cue
    let playing: Bool

    func body(content: Content) -> some View {
        content.overlay(alignment: playing ? .top : .bottom) {
            if let note = cue.notice {
                HStack(spacing: 18) {
                    Image(systemName: "bell.fill").foregroundStyle(cue.accentColor)
                    Text(note).lineLimit(2)
                        .accessibilityIdentifier(playing ? "player.notice" : "cue.notice")
                }
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 36)
                .padding(.vertical, 22)
                .background(Color(rgb: 0x202228).opacity(0.92), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .frame(maxWidth: playing ? 1120 : nil)
                .padding(playing ? .top : .bottom, playing ? 164 : 70)
                .transition(.opacity.combined(with: .offset(y: playing ? -30 : 30)))
                .allowsHitTesting(false)
                .id(note)
            }
        }
        .animation(.cueSettle(0.4), value: cue.notice)
    }
}

extension View {
    func cueNotices(playing: Bool = false) -> some View { modifier(NoticeBanner(playing: playing)) }
}

// Leave the score subscribed while a menu is up, without drawing it
// over the heading or Done button. Neither overlay should accept focus.
struct PlayerStatusOverlay: View {
    var menuOpen = false

    var body: some View {
        Color.clear
            .overlay { PinnedScoreView(playing: true) }
            .cueNotices(playing: true)
            .opacity(menuOpen ? 0 : 1)
            .accessibilityHidden(menuOpen)
            .allowsHitTesting(false)
    }
}
