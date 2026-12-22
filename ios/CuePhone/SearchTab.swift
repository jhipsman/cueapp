import SwiftUI

// Search, as in the web app: the box is in the header. Before typing,
// picks for you and the coloured genre tiles; while typing, what's on Live
// TV and every film, show and person that matches. And a genre's page,
// which goes on as you scroll.

struct LiveHits: Decodable {
    struct Hit: Decodable, Identifiable {
        let channel: Channel
        let show: Programme?
        let onNow: Bool
        var id: String { "\(channel.id)-\(show?.start ?? "")" }
    }
    let hits: [Hit]?
}

@MainActor
struct SearchPage: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var search: SearchText
    @EnvironmentObject var family: Household
    @State private var answer: SearchAnswer?
    @State private var answered = ""
    @State private var picks: WatchRow?
    @State private var live: [LiveHits.Hit] = []
    @State private var follows: [String] = []
    @State private var kind = "all"
    @State private var problem = ""
    @State private var attempt = 0

    private var query: String { search.text.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        CuePage {
            if query.isEmpty { opening } else { results }
        }
        .task {
            guard picks == nil else { return }
            picks = try? await cue.searchRows("").sections.first { $0.key == "recommended" }
        }
        .task(id: "\(attempt)|\(query)") { await look() }
        .task(id: family.liveTV) {
            if family.liveTV, let f: [String] = try? await cue.get("/api/live/follows") { follows = f }
        }
    }

    // ---- Before typing ----

    @ViewBuilder
    private var opening: some View {
        VStack(alignment: .leading, spacing: 14) {
            PageTitle(text: "Search")
            Pills(options: kindPills, value: $kind)
            DimText("Type a title, an actor or a channel above, or start from a genre.")
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 26)
        if let picks {
            let items = ofKind(picks.items)
            if !items.isEmpty { Shelf(row: WatchRow(key: "search-recommended", title: picks.title, items: items), titleSize: 20).padding(.bottom, 20) }
        }
        GenreTiles(kind: kind)
    }

    // ---- What was found ----

    @ViewBuilder
    private var results: some View {
        let sections = (answer?.sections ?? []).filter { !$0.items.isEmpty }
        let found = unique(sections.flatMap(\.items))
        let rows = sections.map { WatchRow(key: $0.key, title: $0.title, items: ofKind($0.items)) }.filter { !$0.items.isEmpty }
        let shows = live.filter { $0.show != nil }
        let following = follows.contains { $0.lowercased() == query.lowercased() }
        VStack(alignment: .leading, spacing: 0) {
            if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; attempt += 1 }
            }
            if !found.isEmpty {
                VStack(alignment: .leading, spacing: 14) {
                    let other = answer?.didYouMean ?? ""
                    PageTitle(text: other.isEmpty ? "Results for “\(answered)”" : "Showing results for “\(other)”")
                    Pills(options: kindPills, value: $kind,
                          counts: ["all": found.count, "movie": found.filter { $0.kind == "movie" }.count, "tv": found.filter { $0.kind == "tv" }.count])
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
            }
            if answer == nil, problem.isEmpty { GridSkeleton().padding(.top, 10) }
            if answer != nil, rows.isEmpty, live.isEmpty {
                DimText("Nothing found for “\(answered)”\(kind == "all" ? "" : kind == "movie" ? " in movies" : " in shows").").padding(.horizontal, 16)
            }
            if family.liveTV, !shows.isEmpty || following { followBox(following) }
            if !follows.isEmpty { followed }
            hits("On now", shows.filter(\.onNow))
            if rows.count == 1 {
                if !live.isEmpty { SectionTitle(text: "Movies and shows").padding(.horizontal, 16).padding(.bottom, 14) }
                PosterGrid(cards: rows[0].items, row: "search")
            } else {
                LazyVStack(alignment: .leading, spacing: 24) {
                    ForEach(rows) { Shelf(row: $0, titleSize: 20) }
                }
            }
            hits("Coming up on Live TV", shows.filter { !$0.onNow }).padding(.top, 24)
            hits("Channels", live.filter { $0.show == nil })
        }
    }

    private func followBox(_ on: Bool) -> some View {
        HStack(spacing: 12) {
            CueIcon("clock", size: 18)
            (on ? Text("Following ") + Text("“\(query)”").font(CueType.body(15, 700)) + Text(": you get a reminder whenever it’s on Live TV.")
                : Text("Get a reminder whenever ") + Text("“\(query)”").font(CueType.body(15, 700)) + Text(" is on Live TV."))
                .font(CueType.body(15))
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Button(on ? "Unfollow" : "Follow") { follow(query, !on) }.buttonStyle(PhonePill(primary: !on, compact: true))
        }
        .padding(14)
        .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).strokeBorder(Color.white.opacity(0.1)))
        .padding(.horizontal, 16)
        .padding(.bottom, 16)
    }

    private var followed: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                Text("Following:").font(CueType.body(13)).foregroundStyle(Color.cueDim)
                ForEach(follows, id: \.self) { f in
                    HStack(spacing: 2) {
                        Button(f) { search.text = f }.font(CueType.body(13.6))
                        Button { follow(f, false) } label: { CueIcon("x", size: 12).frame(width: 28, height: 32) }
                            .accessibilityLabel("Stop following \(f)")
                    }
                    .foregroundStyle(Color.cueText)
                    .padding(.leading, 12)
                    .background(Capsule().fill(Color.white.opacity(0.08)))
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.bottom, 18)
    }

    @ViewBuilder
    private func hits(_ title: String, _ list: [LiveHits.Hit]) -> some View {
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                SectionTitle(text: title).padding(.bottom, 4)
                ForEach(list) { hit($0) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 26)
        }
    }

    private func hit(_ h: LiveHits.Hit) -> some View {
        Button {
            PlayerHost.shared.playLive(h.channel, cue: cue, list: live.map(\.channel))
        } label: {
            HStack(spacing: 14) {
                ChannelLogo(channel: h.channel, width: 76, height: 48, radius: 8)
                VStack(alignment: .leading, spacing: 2) {
                    if h.onNow {
                        HStack(spacing: 5) {
                            Circle().fill(Color.cueAccent).frame(width: 7, height: 7)
                            Text("LIVE").font(CueType.body(11.2, 800)).tracking(0.6)
                        }
                    }
                    Text(h.show?.title ?? h.channel.name).font(CueType.body(16, 700)).lineLimit(1)
                    Text(h.show.map { "\(h.channel.name) · \(Self.when($0, h.onNow))" }
                        ?? h.channel.now.map { "Now: \($0.title)" } ?? "Channel \(h.channel.num)")
                        .font(CueType.body(13.3)).foregroundStyle(Color.cueDim).lineLimit(1)
                }
                Spacer(minLength: 0)
            }
            .foregroundStyle(Color.cueText)
            .padding(.horizontal, 14)
            .frame(minHeight: 80)
            .padding(.vertical, 6)
            .background(Color(rgb: 0x171719), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(h.onNow ? Color.cueAccent.opacity(0.35) : Color.white.opacity(0.07)))
        }
        .buttonStyle(PressStyle())
    }

    // "Ends 8:45 PM", "Today 7:30 PM", "Tomorrow 1:00 PM" or the weekday.
    static func when(_ p: Programme, _ onNow: Bool) -> String {
        if onNow { return p.stopDate.map { "Ends \(Programme.clock.string(from: $0))" } ?? "" }
        guard let start = p.startDate else { return "" }
        let time = Programme.clock.string(from: start)
        if Calendar.current.isDateInToday(start) { return "Today \(time)" }
        if Calendar.current.isDateInTomorrow(start) { return "Tomorrow \(time)" }
        return "\(start.formatted(.dateTime.weekday(.wide))) \(time)"
    }

    private func ofKind(_ list: [WatchCard]) -> [WatchCard] { kind == "all" ? list : list.filter { $0.kind == kind } }

    private func unique(_ list: [WatchCard]) -> [WatchCard] {
        var seen = Set<String>()
        return list.filter { seen.insert("\($0.kind)-\($0.tmdbId)").inserted }
    }

    private func look() async {
        let q = query
        guard !q.isEmpty else {
            answer = nil
            live = []
            problem = ""
            return
        }
        // Wait for a pause in typing, so each letter doesn't start a search.
        do { try await Task.sleep(for: .milliseconds(280)) } catch { return }
        async let onAir: LiveHits? = family.liveTV ? try? cue.get("/api/live/search?q=\(cue.query(q))") : nil
        do {
            let a = try await cue.searchRows(q)
            guard !Task.isCancelled else { return }
            answer = a
            answered = q
            problem = ""
        } catch is CancellationError {
            return
        } catch {
            if !Task.isCancelled { problem = error.localizedDescription; answer = nil }
        }
        let found = await onAir?.hits ?? []
        if !Task.isCancelled { live = found }
    }

    private func follow(_ phrase: String, _ on: Bool) {
        Task {
            do {
                let _: Empty? = try await cue.send(on ? "PUT" : "DELETE", "/api/live/follows", body: ["phrase": phrase])
                follows = try await cue.get("/api/live/follows")
            } catch { cue.say(error.localizedDescription) }
        }
    }
}

// ---- Genres ----

// The genres Search offers, with their colours, as on the web (TMDB's ids).
struct Genre: Hashable {
    let name: String
    let movie: Int?
    let tv: Int?
    let from: UInt32
    let to: UInt32

    static let all: [Genre] = [
        .init(name: "Action", movie: 28, tv: 10759, from: 0xFF512F, to: 0xDD2476),
        .init(name: "Comedy", movie: 35, tv: 35, from: 0xF7B733, to: 0xFC4A1A),
        .init(name: "Drama", movie: 18, tv: 18, from: 0x614385, to: 0x516395),
        .init(name: "Sci-Fi", movie: 878, tv: 10765, from: 0x00C6FF, to: 0x0072FF),
        .init(name: "Documentary", movie: 99, tv: 99, from: 0x11998E, to: 0x38EF7D),
        .init(name: "Family", movie: 10751, tv: 10751, from: 0x56AB2F, to: 0xA8E063),
        .init(name: "Animation", movie: 16, tv: 16, from: 0xEE9CA7, to: 0xC471ED),
        .init(name: "Crime", movie: 80, tv: 80, from: 0x434343, to: 0x8E0E00),
        .init(name: "Mystery", movie: 9648, tv: 9648, from: 0x141E30, to: 0x4B6CB7),
        .init(name: "Thriller", movie: 53, tv: nil, from: 0x232526, to: 0xB31217),
        .init(name: "Romance", movie: 10749, tv: nil, from: 0xFF758C, to: 0xFF7EB3),
        .init(name: "Reality", movie: nil, tv: 10764, from: 0xF857A6, to: 0xFF5858),
        .init(name: "Kids", movie: 10751, tv: 10762, from: 0x36D1DC, to: 0x5B86E5),
        .init(name: "Fantasy", movie: 14, tv: 10765, from: 0x8E2DE2, to: 0x4A00E0),
        .init(name: "History & War", movie: 10752, tv: 10768, from: 0x7F5A3C, to: 0xC0874F),
        .init(name: "Western", movie: 37, tv: 37, from: 0xC79081, to: 0xDFA579),
    ]
}

// Two across, each with a big soft circle in the corner.
@MainActor
struct GenreTiles: View {
    var kind = "all"

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Browse by genre")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 9), GridItem(.flexible())], spacing: 9) {
                ForEach(Genre.all.filter { kind == "all" || (kind == "movie" ? $0.movie : $0.tv) != nil }, id: \.self) { g in
                    NavigationLink(value: PhoneRoute.genre(g)) {
                        Text(g.name)
                            .font(CueType.body(18.4, 800))
                            .foregroundStyle(.white)
                            .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .bottomLeading)
                            .frame(height: 99, alignment: .bottomLeading)
                            .background {
                                GeometryReader { box in
                                    let d = box.size.width * 0.7
                                    LinearGradient.corner(g.from, g.to)
                                    Circle().fill(Color.white.opacity(0.14))
                                        .frame(width: d, height: d)
                                        .position(x: box.size.width * 1.22 - d / 2, y: d / 2 - box.size.height * 0.4)
                                    LinearGradient(colors: [.clear, .black.opacity(0.25)], startPoint: .center, endPoint: .bottom)
                                }
                            }
                            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .buttonStyle(PressStyle())
                }
            }
        }
        .padding(.horizontal, 16)
    }
}

// A genre's films and shows, mixed, loading more as you scroll (up to the
// 20 pages Cue gives).
@MainActor
struct GenrePage: View {
    @EnvironmentObject var cue: Cue
    let genre: Genre
    @State private var kind = "all"
    @State private var cards: [WatchCard] = []
    @State private var seen = Set<String>()
    @State private var page = 0
    @State private var done = false
    @State private var loading = false
    @State private var problem = ""

    var body: some View {
        CuePage(back: "Search") {
            VStack(alignment: .leading, spacing: 14) {
                PageTitle(text: genre.name)
                if genre.movie != nil, genre.tv != nil { Pills(options: kindPills, value: $kind) }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 22)
            PosterGrid(cards: cards, row: "genre")
            if !problem.isEmpty {
                LoadProblem(message: problem) { problem = ""; Task { await more() } }
            } else if !done {
                if cards.isEmpty {
                    GridSkeleton()
                } else {
                    LazyVStack {
                        Spinner(size: 28, line: 3)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 24)
                            .onAppear { Task { await more() } }
                            .id("\(kind)-\(page)")
                    }
                }
            }
        }
        .task(id: kind) {
            cards = []; seen = []; page = 0; done = false; problem = ""; loading = false
            await more()
        }
    }

    // The next page of films and shows, mixed one by one.
    private func more() async {
        guard !loading, !done else { return }
        loading = true
        let next = page + 1
        let wanted = kind
        async let films = list("movie", kind == "tv" ? nil : genre.movie, next)
        async let shows = list("tv", kind == "movie" ? nil : genre.tv, next)
        do {
            let (f, s) = try await (films, shows)
            guard wanted == kind else { return }
            var added: [WatchCard] = []
            for i in 0..<max(f.count, s.count) {
                for c in [i < f.count ? f[i] : nil, i < s.count ? s[i] : nil].compactMap({ $0 }) where seen.insert(c.id).inserted {
                    added.append(c)
                }
            }
            cards += added
            page = next
            if added.isEmpty || next >= 20 { done = true }
        } catch is CancellationError {
        } catch {
            if wanted == kind { problem = error.localizedDescription }
        }
        if wanted == kind { loading = false }
    }

    private func list(_ kind: String, _ id: Int?, _ page: Int) async throws -> [WatchCard] {
        guard let id else { return [] }
        return try await cue.get("/api/watch/genre?kind=\(kind)&genre=\(id)&page=\(page)")
    }
}
