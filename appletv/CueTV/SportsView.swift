import SwiftUI

// Sports, as on Fire TV: the next big game big at the top, then games on
// now and coming up, with the teams' logos and the live score or start time
// (from ESPN, through Cue). When ESPN can't be read, Cue finds the games in
// the TV guide instead, and those show as the shows they are. It needs no
// TV provider; with Live TV set up, picking a game plays its channel.
//
// Read leniently: a game Cue describes in a way this app doesn't know is
// left out, rather than the whole page failing.

struct SportsTeam: Decodable, Hashable {
    let name: String
    let short: String?
    let abbr: String?
    let logo: String?
    let score: String?
    let record: String?
    let color: String?

    var label: String { short?.isEmpty == false ? short! : name }
}

struct SportsGame: Identifiable, Hashable {
    let id: String
    let leagueName: String
    let start: Date?
    let live: Bool
    let detail: String
    let title: String
    let home: SportsTeam?
    let away: SportsTeam?
    let note: String?
    let whereOn: String
    let channel: Channel?
    let favorite: Bool

    var when: String {
        if live { return detail.isEmpty ? "Live now" : detail }
        guard let d = start else { return detail }
        let f = DateFormatter()
        f.dateFormat = Calendar.current.isDateInToday(d) ? "'Today' h:mm a" : (Calendar.current.isDateInTomorrow(d) ? "'Tomorrow' h:mm a" : "EEE h:mm a")
        return f.string(from: d)
    }
}

// What Cue sends, read either way it comes.
struct SportsBoard: Decodable {
    let source: String
    let now: [SportsGame]
    let soon: [SportsGame]
    let big: SportsGame?
    let note: String?

    private enum Keys: String, CodingKey { case source, now, soon, big, note }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: Keys.self)
        let src = (try? c.decode(String.self, forKey: .source)) ?? ""
        source = src
        note = try? c.decode(String.self, forKey: .note)
        func list(_ k: Keys) -> [SportsGame] {
            if src == "guide" {
                return ((try? c.decode([Lenient<GuideGame>].self, forKey: k)) ?? []).compactMap { $0.value?.game }
            }
            return ((try? c.decode([Lenient<ESPNGame>].self, forKey: k)) ?? []).compactMap { $0.value?.game }
        }
        now = list(.now)
        soon = list(.soon)
        big = (try? c.decode(ESPNGame.self, forKey: .big))?.game
    }
}

// One item of a list, or nil when it can't be read.
private struct Lenient<T: Decodable>: Decodable {
    let value: T?
    init(from decoder: Decoder) throws { value = try? T(from: decoder) }
}

private struct ESPNGame: Decodable {
    let id: String
    let league: String?
    let leagueName: String?
    let start: String?
    let state: String?
    let detail: String?
    let title: String?
    let home: SportsTeam?
    let away: SportsTeam?
    let note: String?
    let networks: [String]?
    let streaming: String?
    let favorite: Bool?
    let channel: Lenient<Channel>?

    var game: SportsGame {
        let ch: Channel? = channel?.value
        var place = ""
        if let ch {
            place = ch.name
        } else if let s = streaming, !s.isEmpty {
            place = "On " + s
        } else if let n = networks?.first {
            place = "On " + n
        }
        return SportsGame(id: (league ?? "") + "-" + id, leagueName: leagueName ?? "", start: start.flatMap(Programme.date),
                          live: state == "in", detail: detail ?? "", title: title ?? "",
                          home: home, away: away, note: note, whereOn: place, channel: ch, favorite: favorite ?? false)
    }
}

private struct GuideGame: Decodable {
    struct Show: Decodable { let title: String; let start: String?; let stop: String? }
    let channel: Lenient<Channel>?
    let show: Show?
    let onNow: Bool?
    let league: String?
    let kicker: String?
    let matchup: String?

    var game: SportsGame? {
        guard let ch = channel?.value else { return nil }
        let name = matchup?.isEmpty == false ? matchup! : (show?.title ?? ch.now?.title ?? "")
        return SportsGame(id: ch.id + "-" + (show?.start ?? ""), leagueName: kicker ?? (league ?? "").uppercased(),
                          start: show?.start.flatMap(Programme.date), live: onNow ?? false, detail: onNow == true ? "On now" : "",
                          title: name, home: nil, away: nil, note: nil, whereOn: ch.name, channel: ch, favorite: false)
    }
}

@MainActor
struct SportsView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.pageReady) private var pageReady
    // The game pinned on this Apple TV ("league-id"): its score stays in the corner.
    @AppStorage(PinnedScoreView.key) private var pinned = ""
    @State private var board: SportsBoard?
    @State private var problem = ""
    @State private var playing: Channel?
    @State private var said = ""

    var body: some View {
        Group {
            if let b = board, b.big != nil || !b.now.isEmpty || !b.soon.isEmpty {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 30) {
                        Text("Sports").font(.system(size: 56, weight: .bold)).padding(.leading, Look.gutter + 4)
                        if let g = b.big {
                            BigGame(game: g) { watch(g) }.padding(.horizontal, Look.gutter)
                                .contextMenu { pinButton(g) }
                                .accessibilityIdentifier("sports.featured")
                                .entryControl()
                        }
                        Text(said.isEmpty ? " " : said).font(.system(size: 22)).foregroundStyle(Look.dim)
                            .accessibilityIdentifier("sports.availability")
                            .padding(.leading, Look.gutter + 4)
                        row("On Now", b.now.filter { $0.id != b.big?.id })
                        row("Coming Up", b.soon.filter { $0.id != b.big?.id })
                        Text(pinned.isEmpty ? "Press and hold a game to pin its score to the corner, even while you watch." : "Press and hold the pinned game to unpin it.")
                            .font(.system(size: 18)).foregroundStyle(Look.dim.opacity(0.7))
                            .padding(.leading, Look.gutter + 4)
                        Text(b.source == "guide" ? "Games from your TV guide (ESPN couldn't be reached)." : "Schedules and scores from ESPN.")
                            .font(.system(size: 18)).foregroundStyle(Look.dim.opacity(0.7))
                            .padding(.leading, Look.gutter + 4)
                    }
                    .padding(.top, 50)
                    .padding(.bottom, 80)
                }
                .scrollClipDisabled()
                .onAppear { pageReady() }
            } else if let b = board {
                VStack(spacing: 16) {
                    Text("No games on now or in the next day.").font(.system(size: 30, weight: .semibold))
                    if let n = b.note, !n.isEmpty {
                        Text(n).font(.system(size: 22)).foregroundStyle(Look.dim).multilineTextAlignment(.center).frame(width: 1100)
                    }
                    Button("Refresh Games") { Task { await load() } }
                        .buttonStyle(PillStyle(primary: true))
                        .accessibilityIdentifier("sports.refresh")
                        .entryControl()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { pageReady() }
            } else if !problem.isEmpty {
                VStack(spacing: 30) {
                    Text(problem).foregroundStyle(Look.dim).multilineTextAlignment(.center).frame(width: 1000)
                    Button("Try Again") { Task { await load() } }.buttonStyle(PillStyle(primary: true))
                        .accessibilityIdentifier("sports.retry")
                        .entryControl()
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .onAppear { pageReady() }
            } else {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Look.background.ignoresSafeArea())
        .task {
            // Scores change: read again every minute while the page is open.
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(nanoseconds: 60_000_000_000)
            }
        }
        .fullScreenCover(item: $playing) { ch in
            PlayerScreen(channel: ch).environmentObject(cue)
        }
    }

    private func load() async {
        do {
            board = try await cue.get("/api/live/sports")
            problem = ""
        } catch {
            if board == nil { problem = "Couldn't load the games: \(error.localizedDescription)" }
        }
    }

    private func pinButton(_ g: SportsGame) -> some View {
        Button(g.id == pinned ? "Unpin Score" : "Pin Score to the Corner") {
            pinned = g.id == pinned ? "" : g.id
        }
    }

    private func watch(_ g: SportsGame) {
        if let ch = g.channel { playing = ch; return }
        let name = g.title.isEmpty ? "This game" : g.title
        said = g.whereOn.isEmpty ? "\(name) isn't on any of your channels." : "\(name) is \(g.whereOn.lowercased())."
    }

    @ViewBuilder private func row(_ title: String, _ games: [SportsGame]) -> some View {
        if !games.isEmpty {
            VStack(alignment: .leading, spacing: 4) {
                Text(title).font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.95))
                    .padding(.leading, Look.gutter + 4)
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 32) {
                        ForEach(games) { g in
                            GameTile(game: g, pinned: g.id == pinned) { watch(g) }
                                .contextMenu { pinButton(g) }
                                .accessibilityIdentifier("sports.game")
                                .entryControl(board?.big == nil && (board?.now.first ?? board?.soon.first)?.id == g.id)
                        }
                    }
                    .padding(.horizontal, Look.gutter)
                    .padding(.vertical, 24)
                }
                .scrollClipDisabled()
            }
            .focusSection()
        }
    }
}

@MainActor
private struct TeamLogo: View {
    let team: SportsTeam
    let size: CGFloat
    var body: some View {
        ArtworkImage(url: team.logo, edge: size) { image in
            if let image {
                image.resizable().scaledToFit()
            } else {
                Circle().fill(Color(hex: team.color ?? "") ?? Color.white.opacity(0.12))
                Text(String(team.abbr ?? String(team.label.prefix(3))).uppercased())
                    .font(.system(size: size * 0.28, weight: .heavy))
                    .lineLimit(1).minimumScaleFactor(0.65)
            }
        }
        .frame(width: size, height: size)
    }
}

// The big game: both teams large, the score between them, and when and where.
private struct BigGame: View {
    let game: SportsGame
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 24) {
                HStack(spacing: 12) {
                    if game.live { Circle().fill(Color.red).frame(width: 12, height: 12) }
                    Text(kicker).font(.system(size: 20, weight: .heavy))
                }
                if let away = game.away, let home = game.home {
                    HStack(spacing: 40) {
                        side(away)
                        Text(game.live ? "–" : "at").font(.system(size: 36, weight: .bold)).opacity(0.5)
                        side(home)
                    }
                } else {
                    Text(game.title).font(.system(size: 56, weight: .bold)).lineLimit(1)
                }
                Text([game.when, game.whereOn].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                    .font(.system(size: 24, weight: .medium)).opacity(0.75)
            }
            .padding(44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                LinearGradient(colors: [teamColor(game.away), teamColor(game.home)], startPoint: .leading, endPoint: .trailing)
                    .opacity(0.55)
            )
            .background(Look.panel)
        }
        .buttonStyle(LiftStyle(scale: 1.02))
    }

    private var kicker: String {
        let first: String = game.live ? "LIVE" : (game.favorite ? "YOUR TEAM" : "NEXT BIG GAME")
        var parts: [String] = [first, game.leagueName]
        if let n = game.note { parts.append(n) }
        return parts.filter { !$0.isEmpty }.joined(separator: "  ·  ")
    }

    private func side(_ t: SportsTeam) -> some View {
        HStack(spacing: 24) {
            TeamLogo(team: t, size: 120)
            VStack(alignment: .leading, spacing: 4) {
                Text(t.name).font(.system(size: 34, weight: .bold)).lineLimit(1)
                if let r = t.record, !r.isEmpty { Text(r).font(.system(size: 20)).opacity(0.6) }
            }
            if let s = t.score, !s.isEmpty {
                Text(s).font(.system(size: 72, weight: .black)).monospacedDigit()
            }
        }
    }

    private func teamColor(_ t: SportsTeam?) -> Color {
        Color(hex: t?.color ?? "") ?? Color.white.opacity(0.06)
    }
}

// A game in a row: the two teams with their scores, and when and where.
private struct GameTile: View {
    let game: SportsGame
    var pinned = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                Text((pinned ? "PINNED · " : "") + (game.favorite ? "★ " : "") + game.leagueName).font(.system(size: 18, weight: .heavy))
                    .opacity(pinned ? 1 : 0.6)
                if let away = game.away, let home = game.home {
                    line(away)
                    line(home)
                } else {
                    Text(game.title).font(.system(size: 26, weight: .semibold)).lineLimit(2)
                }
                Spacer(minLength: 0)
                HStack(spacing: 10) {
                    if game.live { Circle().fill(Color.red).frame(width: 10, height: 10) }
                    Text([game.when, game.whereOn].filter { !$0.isEmpty }.joined(separator: "  ·  "))
                        .font(.system(size: 19, weight: .medium)).lineLimit(1).opacity(0.75)
                }
            }
            .padding(24)
            .frame(width: 460, height: 240, alignment: .topLeading)
            .background(Look.panel)
        }
        .buttonStyle(LiftStyle(scale: 1.06))
    }

    private func line(_ t: SportsTeam) -> some View {
        HStack(spacing: 16) {
            TeamLogo(team: t, size: 44)
            Text(t.label).font(.system(size: 24, weight: .semibold)).lineLimit(1)
            Spacer(minLength: 8)
            if let s = t.score, !s.isEmpty { Text(s).font(.system(size: 30, weight: .heavy)).monospacedDigit() }
        }
    }
}

// The pinned game's score, small, in the top right corner of every screen
// and the players. Read again every 45 seconds (Cue keeps the answer, so it
// costs little); once the game is gone from the board twice in a row (it's
// over), it unpins itself. Never takes the highlight.
struct PinnedScoreView: View {
    static let key = "pinnedGame"
    var playing = false
    var visible = true
    @EnvironmentObject var cue: Cue
    @AppStorage(PinnedScoreView.key) private var pinned = ""
    @State private var game: SportsGame?

    var body: some View {
        // Keep the refresh task mounted even before the first score has
        // arrived and while a player menu temporarily hides it.
        ZStack(alignment: .topTrailing) {
            if visible, let g = game, g.id == pinned {
                HStack(spacing: 12) {
                    if g.live { Circle().fill(Color.red).frame(width: 10, height: 10) }
                    Text(line(g)).font(.system(size: 22, weight: .bold)).monospacedDigit()
                    Text(g.when).font(.system(size: 20, weight: .medium)).opacity(0.7)
                }
                .lineLimit(1)
                .padding(.horizontal, 22).padding(.vertical, 12)
                .background(Color.black.opacity(0.82), in: Capsule())
                .accessibilityElement(children: .combine)
                .accessibilityIdentifier(playing ? "player.score" : "score.teams")
                .frame(maxWidth: 450, alignment: .trailing)
                .padding(.top, 40).padding(.trailing, 60)
                .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
        .allowsHitTesting(false)
        .task(id: pinned) { [pinnedID = pinned] in
            game = nil
            guard !pinnedID.isEmpty else { return }
            var missing = 0
            while !Task.isCancelled {
                if let b: SportsBoard = try? await cue.get("/api/live/sports") {
                    guard !Task.isCancelled, pinned == pinnedID else { return }
                    if let g = ([b.big].compactMap { $0 } + b.now + b.soon).first(where: { $0.id == pinnedID }) {
                        withAnimation { game = g }
                        missing = 0
                    } else {
                        missing += 1
                        if missing >= 2 { pinned = ""; return }
                    }
                }
                try? await Task.sleep(nanoseconds: 45_000_000_000)
            }
        }
    }

    private func line(_ g: SportsGame) -> String {
        guard let a = g.away, let h = g.home else { return g.title }
        let sa = a.score ?? "", sh = h.score ?? ""
        return sa.isEmpty && sh.isEmpty ? "\(a.label) at \(h.label)" : "\(a.label) \(sa) – \(sh) \(h.label)"
    }
}
