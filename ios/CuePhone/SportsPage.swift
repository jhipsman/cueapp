import SwiftUI

// Sports, as in the web app: the next big game on top, then the games on
// now and coming up, with the channel each is on. Schedules and scores
// come from ESPN through Cue; without them, the guide's own games.

struct SportsAnswer: Decodable {
    struct Team: Decodable, Hashable, Identifiable {
        let id: String
        let name: String
        let short: String?
        let abbr: String?
        let logo: String?
        let color: String?
        let score: String?
        let record: String?
        let winner: Bool?
    }
    struct Mine: Decodable, Hashable { let league: String; let id: String; let name: String }
    // One shape for both kinds: an ESPN game, or a show in the guide.
    struct Game: Decodable, Identifiable {
        let gameID: String?
        let league: String?
        let leagueName: String?
        let start: String?
        let state: String?
        let detail: String?
        let home: Team?
        let away: Team?
        let networks: [String]?
        let note: String?
        let channel: Channel?
        let streaming: String?
        let favorite: Bool?
        let onNow: Bool?
        let show: Programme?
        let kicker: String?
        let matchup: String?
        var id: String { gameID.map { "\(league ?? "")-\($0)" } ?? "\(channel?.id ?? "")-\(show?.start ?? "")" }

        enum CodingKeys: String, CodingKey {
            case gameID = "id"
            case league, leagueName, start, state, detail, home, away, networks, note, channel, streaming, favorite, onNow, show, kicker, matchup
        }

        var live: Bool { state == "in" || (state == nil && onNow == true) }
        var startDate: Date? { start.flatMap(Programme.date) ?? show?.startDate }
        var whereOn: String? { channel?.name ?? streaming.map { "On \($0)" } ?? networks?.first.map { "On \($0)" } }
    }
    let source: String?
    let now: [Game]?
    let soon: [Game]?
    let big: Game?
    let teams: [Mine]?
    let note: String?
}

@MainActor
struct SportsPage: View {
    @EnvironmentObject var cue: Cue
    @State private var data: SportsAnswer?
    @State private var problem = ""
    @State private var picking = false

    var body: some View {
        CuePage(back: "Back") {
            HStack {
                CueIcon("activity", size: 20)
                PageTitle(text: "Sports", size: 24)
                Spacer()
                if data?.source == "espn" {
                    let n = data?.teams?.count ?? 0
                    Button { picking = true } label: { IconLabel(n > 0 ? "Your teams (\(n))" : "Pick your teams", "star", size: 15) }
                        .buttonStyle(PhonePill(compact: true))
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 16)
            if let d = data {
                if let big = d.big { bigGame(big).padding(.horizontal, 16) }
                games("On now", (d.now ?? []).filter { $0.id != d.big?.id })
                games("Coming up", (d.soon ?? []).filter { $0.id != d.big?.id })
                if d.big == nil, (d.now ?? []).isEmpty, (d.soon ?? []).isEmpty {
                    DimText(d.note ?? "No games on now or in the next day.").padding(.horizontal, 16)
                }
                if d.source == "espn" {
                    Text("Schedules and scores from ESPN.").font(CueType.body(12)).foregroundStyle(Color.cueDim).padding(16)
                }
            } else if !problem.isEmpty {
                LoadProblem(message: "Couldn’t load the games. \(problem)") { problem = ""; Task { await load() } }
            } else {
                Skeleton(radius: 22).frame(height: 240).padding(.horizontal, 16)
            }
        }
        .task {
            while !Task.isCancelled {
                await load()
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .sheet(isPresented: $picking, onDismiss: { Task { await load() } }) { TeamPicker().environmentObject(cue) }
    }

    private func load() async {
        do { data = try await cue.get("/api/live/sports") }
        catch is CancellationError {}
        catch { if data == nil { problem = error.localizedDescription } }
    }

    private func watch(_ g: SportsAnswer.Game) {
        guard let ch = g.channel else { return }
        PlayerHost.shared.playLive(ch, cue: cue, list: ((data?.now ?? []) + (data?.soon ?? [])).compactMap(\.channel))
    }

    private func bigGame(_ g: SportsAnswer.Game) -> some View {
        let tint = g.home?.color.flatMap { Color(hex: $0) } ?? Color(rgb: 0x3A3A44)
        return VStack(alignment: .leading, spacing: 14) {
            Text([(g.live ? "● LIVE" : g.favorite == true ? "★ YOUR TEAM" : "NEXT BIG GAME"), g.leagueName ?? g.kicker, g.note]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(CueType.body(12, 800)).tracking(1.68)
                .foregroundStyle(g.live ? Color(rgb: 0xFF5A6E) : Color.cueAccent)
            if let away = g.away, let home = g.home {
                side(away, big: true)
                Text(g.live ? (g.detail ?? "") : "@").font(CueType.body(16, 800)).foregroundStyle(g.live ? Color(rgb: 0xFF5A6E) : .white.opacity(0.6))
                side(home, big: true)
            } else {
                Text(g.matchup ?? g.show?.title ?? "").font(CueType.body(22, 700))
            }
            HStack(spacing: 10) {
                if !g.live, let d = g.startDate { Text(Self.countdown(d)).font(CueType.body(14.4)) }
                whereOn(g)
                Spacer(minLength: 0)
            }
            if g.channel != nil {
                Button { watch(g) } label: { IconLabel(g.live ? "Watch" : "Go to channel", "play") }
                    .buttonStyle(PhonePill(primary: true, compact: true))
            }
        }
        .foregroundStyle(.white)
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(LinearGradient(colors: [tint.opacity(0.4), Color(rgb: 0x1E1E28).opacity(0.55)], startPoint: .topLeading, endPoint: UnitPoint(x: 0.7, y: 1)),
                    in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 22, style: .continuous).strokeBorder(Color.white.opacity(0.14)))
    }

    private func side(_ t: SportsAnswer.Team, big: Bool = false) -> some View {
        HStack(spacing: big ? 14 : 8) {
            if let logo = t.logo, !logo.isEmpty {
                Art(source: logo, edge: big ? 56 : 24, card: false, fit: true).frame(width: big ? 56 : 24, height: big ? 56 : 24)
            } else {
                Text(t.abbr ?? String(t.name.prefix(3)))
                    .font(CueType.body(big ? 16 : 11, 800))
                    .frame(width: big ? 56 : 30, height: big ? 56 : 24)
                    .background((t.color.flatMap { Color(hex: $0) } ?? .gray).opacity(0.7), in: RoundedRectangle(cornerRadius: big ? 14 : 6, style: .continuous))
            }
            VStack(alignment: .leading, spacing: 0) {
                Text(big ? t.name : t.short ?? t.name).font(CueType.body(big ? 17.6 : 15.2, 700)).lineLimit(big ? 2 : 1)
                if let r = t.record, !r.isEmpty { Text(r).font(CueType.body(12)).foregroundStyle(.white.opacity(0.6)) }
            }
            Spacer(minLength: 0)
            if let s = t.score, !s.isEmpty { Text(s).font(CueType.body(big ? 32 : 18, 800).monospacedDigit()) }
        }
    }

    @ViewBuilder
    private func whereOn(_ g: SportsAnswer.Game) -> some View {
        if let w = g.whereOn {
            HStack(spacing: 7) {
                if let ch = g.channel { ChannelLogo(channel: ch, width: 34, height: 20, radius: 4) }
                Text(w).lineLimit(1)
            }
            .font(CueType.body(13))
            .foregroundStyle(.white.opacity(0.8))
        }
    }

    @ViewBuilder
    private func games(_ title: String, _ list: [SportsAnswer.Game]) -> some View {
        if !list.isEmpty {
            SectionTitle(text: title, size: 18).padding(.horizontal, 16).padding(.top, 26).padding(.bottom, 12)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(list.prefix(30)) { g in
                        Button { watch(g) } label: { gameCard(g) }
                            .buttonStyle(PressStyle())
                            .disabled(g.channel == nil)
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func gameCard(_ g: SportsAnswer.Game) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text((g.favorite == true ? "★ " : "") + [g.leagueName ?? g.kicker, g.note].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · "))
                .font(CueType.body(12)).foregroundStyle(.white.opacity(0.55)).lineLimit(1)
            if let a = g.away, let h = g.home { side(a); side(h) } else {
                Text(g.matchup ?? g.show?.title ?? "").font(CueType.body(15.2, 700)).lineLimit(2, reservesSpace: true)
            }
            Text(g.live ? (g.detail ?? "On now") : g.startDate.map(Self.dayTime) ?? "")
                .font(CueType.body(12)).foregroundStyle(g.live ? Color(rgb: 0xFF5A6E) : .white.opacity(0.55))
            whereOn(g)
        }
        .multilineTextAlignment(.leading)
        .foregroundStyle(.white)
        .padding(14)
        .frame(width: 230, alignment: .leading)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(g.live ? Color(rgb: 0xFF5A6E).opacity(0.5) : .white.opacity(0.1)))
    }

    static func dayTime(_ d: Date) -> String {
        let time = Programme.clock.string(from: d)
        if Calendar.current.isDateInToday(d) { return "Today \(time)" }
        if Calendar.current.isDateInTomorrow(d) { return "Tomorrow \(time)" }
        return "\(d.formatted(.dateTime.weekday(.wide))) \(time)"
    }

    static func countdown(_ d: Date) -> String {
        let m = Int((d.timeIntervalSinceNow / 60).rounded())
        if m <= 0 { return "Starting" }
        if m < 60 { return "In \(m) min" }
        return m < 24 * 60 ? "In \(m / 60)h \(m % 60)m" : dayTime(d)
    }
}

// The leagues, and each one's teams to follow.
@MainActor
private struct TeamPicker: View {
    struct League: Decodable, Hashable { let key: String; let name: String }
    struct Answer: Decodable {
        let mine: [SportsAnswer.Mine]?
        let leagues: [League]?
        let teams: [SportsAnswer.Team]?
    }

    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    @State private var league = "nfl"
    @State private var leagues: [League] = []
    @State private var teams: [SportsAnswer.Team]?
    @State private var mine: [SportsAnswer.Mine] = []
    @State private var problem = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                SectionTitle(text: "Your teams", size: 22)
                Spacer()
                Button("Done") { dismiss() }.buttonStyle(PhonePill(compact: true))
            }
            Pills(options: leagues.map { ($0.key, $0.name) }, value: $league)
            if !problem.isEmpty { Text(problem).font(CueType.body(14.4)).foregroundStyle(Color(rgb: 0xF87171)) }
            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(teams ?? []) { t in
                        let on = mine.contains { $0.league == league && $0.id == t.id }
                        Button { follow(t, !on) } label: {
                            HStack(spacing: 12) {
                                Art(source: t.logo, edge: 32, card: false, fit: true).frame(width: 32, height: 32)
                                Text(t.name).font(CueType.body(16, 600))
                                Spacer()
                                CueIcon("star", size: 18, filled: on).foregroundStyle(on ? Color(rgb: 0xFACC15) : Color.cueDim)
                            }
                            .padding(.horizontal, 12)
                            .frame(height: 50)
                            .background(Color.white.opacity(on ? 0.12 : 0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                if teams == nil, problem.isEmpty { Spinner(size: 28, line: 3).padding(40) }
            }
            .scrollIndicators(.hidden)
        }
        .foregroundStyle(Color.cueText)
        .padding(20)
        .presentationBackground(Color(rgb: 0x18181B))
        .presentationCornerRadius(28)
        .preferredColorScheme(.dark)
        .task(id: league) {
            teams = nil
            problem = ""
            do {
                let a: Answer = try await cue.get("/api/live/sports/teams?league=\(league)")
                leagues = a.leagues ?? []
                mine = a.mine ?? []
                teams = a.teams ?? []
            } catch is CancellationError {
            } catch { problem = error.localizedDescription }
        }
    }

    private func follow(_ t: SportsAnswer.Team, _ on: Bool) {
        Task {
            do {
                let body: [String: Any]? = on ? ["name": t.name, "logo": t.logo ?? ""] : nil
                let a: Answer = try await cue.send(on ? "PUT" : "DELETE", "/api/live/sports/teams/\(league)/\(cue.query(t.id))", body: body)
                mine = a.mine ?? []
            } catch { problem = error.localizedDescription }
        }
    }
}
