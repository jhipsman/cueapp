import SwiftUI

// Where a tab has got to: the titles opened, one over another, so Back
// returns through them.
@MainActor
final class Nav: ObservableObject {
    @Published var path = NavigationPath()
}

// Opening a card opens its page, Continue Watching and new episodes too:
// Resume (or Play) is there, with the episodes, so nothing starts by
// surprise.
@MainActor
func openCard(_ card: WatchCard, cue: Cue, nav: Nav) {
    nav.path.append(card)
}

// A tab's own navigation: its page, and titles opened from it.
@MainActor
struct BrowseStack<Content: View>: View {
    @StateObject private var nav = Nav()
    @ViewBuilder var content: () -> Content

    var body: some View {
        NavigationStack(path: $nav.path) {
            content()
                .navigationDestination(for: WatchCard.self) { c in
                    TitleView(kind: c.kind, tmdbId: c.tmdbId)
                }
        }
        .environmentObject(nav)
    }
}

// Home (and Shows and Movies, with only set), laid out as on Fire TV: the
// highlighted title's logo, facts and story at the top over its picture
// (drawn behind the whole screen), the featured title's Play, My List and
// More Info under it, and the rows sliding up beneath.
@MainActor
struct HomeView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @Environment(\.setBackdrop) private var setBackdrop
    @Environment(\.pageReady) private var pageReady
    let only: String?
    @State private var home: WatchHome?
    @State private var problem = ""
    @State private var spot: WatchCard?    // where the highlight is
    @State private var settled: WatchCard? // what the banner shows (spot, once it rests)

    var body: some View {
        Group {
            if let home {
                let rows = rowsOf(home)
                let featured = featuredOf(home, rows)
                VStack(alignment: .leading, spacing: 0) {
                    if let c = settled ?? featured {
                        HomeBanner(card: c)
                    } else {
                        Spacer().frame(height: 120)
                    }
                    ScrollView(.vertical) {
                        LazyVStack(alignment: .leading, spacing: 10) {
                            if let f = featured {
                                FeaturedActions(card: f) { spot = f }
                            }
                            ForEach(Array(rows.enumerated()), id: \.element.id) { i, r in
                                CardRow(title: r.title, items: r.items, wide: r.key == "continue" || r.key == "new-episodes",
                                        removable: r.key == "continue" || r.key == "new-episodes") { c in
                                    openCard(c, cue: cue, nav: nav)
                                }
                                // What's on live, after what you're watching.
                                if only == nil && i == 0 {
                                    OnNowRow()
                                }
                            }
                        }
                        .padding(.top, 10)
                        .padding(.bottom, 300)
                    }
                    .scrollClipDisabled()
                }
                .environment(\.cardFocus, { spot = $0 })
                // The banner follows the highlight once it rests, so moving
                // quickly along a row doesn't redraw it for every poster.
                .task(id: spot?.id ?? featured?.id ?? "") {
                    try? await Task.sleep(nanoseconds: 300_000_000)
                    if Task.isCancelled { return }
                    withAnimation(.easeInOut(duration: 0.3)) { settled = spot ?? featured }
                    setBackdrop((spot ?? featured)?.backdropUrl)
                }
            } else if !problem.isEmpty {
                VStack(spacing: 30) {
                    Text(problem).multilineTextAlignment(.center).foregroundStyle(Look.dim)
                    Button("Try Again") { Task { await load() } }.buttonStyle(PillStyle(primary: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                ProgressView().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task { if home == nil { await load() } }
        // Something changed here (taken off Continue Watching, Not for Me): again, in place.
        .onChange(of: cue.homeChanges) { Task { await load(quietly: true) } }
    }

    private func load(quietly: Bool = false) async {
        if !quietly { problem = "" }
        do {
            let h = try await cue.home()
            withAnimation(.easeInOut(duration: 0.3)) { home = h }
            // A moment for Play to be laid out and take the highlight.
            try? await Task.sleep(nanoseconds: 600_000_000)
            pageReady()
        } catch {
            if !quietly { problem = error.localizedDescription }
        }
    }

    private func rowsOf(_ h: WatchHome) -> [WatchRow] {
        var seen = Set<String>()
        return h.rows.compactMap { r in
            guard seen.insert(r.key).inserted else { return nil }
            let items = only == nil ? r.items : r.items.filter { $0.kind == only }
            return items.isEmpty ? nil : WatchRow(key: r.key, title: r.title, items: items)
        }
    }

    // Home's own pick, or the first title with a picture that isn't being watched.
    private func featuredOf(_ h: WatchHome, _ rows: [WatchRow]) -> WatchCard? {
        if let hero = h.hero, only == nil || hero.kind == only { return hero }
        return rows.flatMap(\.items).first { $0.backdropUrl != nil && !$0.resumes }
    }
}

// The top of Home: the highlighted title's logo (or name), its facts and
// story, sitting on its picture with no card around it. The old words go
// before the new ones arrive, so two titles never show at once.
@MainActor
struct HomeBanner: View {
    let card: WatchCard

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            Color.clear
            VStack(alignment: .leading, spacing: 20) {
                TitleLogo(kind: card.kind, tmdbId: card.tmdbId, title: card.title, known: card.logoUrl,
                          size: 64, maxWidth: 600, maxHeight: 180)
                FactsLine(rating: card.rating, parts: [card.year.map(String.init) ?? "", card.kind == "tv" ? "Series" : "Movie",
                                                       card.season.flatMap { s in card.episode.map { String(format: "S%02dE%02d", s, $0) } } ?? ""])
                if let o = card.overview, !o.isEmpty {
                    Text(o).font(.system(size: 24)).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2).lineSpacing(6)
                        .frame(width: 880, alignment: .leading)
                }
            }
            .padding(.leading, Look.gutter + 4)
            .padding(.bottom, 36)
            .id(card.id)
            .transition(.asymmetric(insertion: .opacity.combined(with: .offset(y: 20)).animation(.easeOut(duration: 0.35).delay(0.13)),
                                    removal: .opacity.animation(.easeOut(duration: 0.11))))
        }
        .frame(height: 452)
        .padding(.top, 16)
    }
}

// The featured title's buttons, as on the big streaming apps: Play (a film
// from the start or where you were; a show from where you are), My List and
// More Info.
@MainActor
struct FeaturedActions: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    let card: WatchCard
    var onFocus: () -> Void
    @State private var info: WatchTitle?
    @State private var inList = false
    @FocusState private var focused: Int?

    var body: some View {
        HStack(spacing: 24) {
            Button { play() } label: {
                Label(card.resumes || (info?.resumePosition ?? 0) > 0 || info?.resumeEpisode != nil ? "Resume" : "Play",
                      systemImage: "play.fill")
            }
            .buttonStyle(PillStyle(primary: true))
            .focused($focused, equals: 0)
            Button {
                let want = !inList
                inList = want
                Task { if (try? await cue.setInList(card.kind, card.tmdbId, want)) == nil { inList = !want } }
            } label: {
                Label(inList ? "In My List" : "My List", systemImage: inList ? "checkmark" : "plus")
            }
            .buttonStyle(PillStyle())
            .focused($focused, equals: 1)
            Button("More Info") { nav.path.append(card) }
                .buttonStyle(PillStyle())
                .focused($focused, equals: 2)
        }
        .padding(.leading, Look.gutter)
        .padding(.vertical, 16)
        .focusSection()
        .onChange(of: focused) { if focused != nil { onFocus() } }
        .task(id: card.id) {
            if let t = try? await cue.title(card.kind, card.tmdbId) {
                info = t
                inList = t.inList ?? false
            }
        }
    }

    private func play() {
        if card.kind == "movie" || card.episode != nil {
            cue.play(card)
        } else if let s = info?.resumeSeason, let e = info?.resumeEpisode {
            cue.playing = PlayRequest(kind: "tv", tmdbId: card.tmdbId, season: s, episode: e, title: card.title, subtitle: "S\(s):E\(e)", start: -1)
        } else if info != nil {
            cue.playing = PlayRequest(kind: "tv", tmdbId: card.tmdbId, season: 1, episode: 1, title: card.title, subtitle: "S1:E1", start: -1)
        } else {
            nav.path.append(card)
        }
    }
}

// What's on live now: a channel's logo and its show (with how far through)
// for Favorites, or the first channels. Selecting one plays it.
@MainActor
struct OnNowRow: View {
    @EnvironmentObject var cue: Cue
    @State private var channels: [Channel] = []
    @State private var playing: Channel?

    var body: some View {
        Group {
            if !channels.isEmpty {
                VStack(alignment: .leading, spacing: 18) {
                    Text("On Now")
                        .font(.system(size: 28, weight: .semibold))
                        .foregroundStyle(.white.opacity(0.95))
                        .padding(.leading, Look.gutter + 4)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 30) {
                            ForEach(channels) { ch in
                                Button { playing = ch } label: { OnNowCard(channel: ch) }
                                    .buttonStyle(LiftStyle(scale: 1.06))
                            }
                        }
                        .padding(.horizontal, Look.gutter)
                        .padding(.top, 24)
                        .padding(.bottom, 40)
                    }
                    .scrollClipDisabled()
                }
                .focusSection()
            }
        }
        .task {
            guard channels.isEmpty, let live = try? await cue.channels(), live.configured, let all = live.channels else { return }
            let favs = all.filter(\.favorite)
            channels = Array((favs.isEmpty ? all : favs).filter { $0.now != nil }.prefix(20))
        }
        .fullScreenCover(item: $playing) { ch in
            PlayerScreen(channel: ch).environmentObject(cue)
        }
    }
}

@MainActor
struct OnNowCard: View {
    @EnvironmentObject var cue: Cue
    let channel: Channel

    var body: some View {
        HStack(spacing: 18) {
            Logo(channel: channel).frame(width: 120, height: 70)
            VStack(alignment: .leading, spacing: 6) {
                Text(channel.name).font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                Text(channel.now?.title ?? "").font(.callout.weight(.semibold)).lineLimit(1)
                if let now = channel.now {
                    ProgressView(value: now.progress()).tint(cue.accentColor)
                }
                if let next = channel.next, let at = next.startDate {
                    Text("\(Programme.clock.string(from: at))  \(next.title)").font(.caption2).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
        .padding(18)
        .frame(width: 520, height: 150, alignment: .leading)
        .background(channelColor(channel.id).opacity(0.5))
    }
}

// Year, score and kind, in a line.
struct MetaLine: View {
    let year: Int?
    let rating: Double?
    let kind: String
    let extra: String?

    var body: some View {
        HStack(spacing: 22) {
            if let y = year { Text(String(y)) }
            if let r = rating, r > 0 {
                Label(String(format: "%.1f", r), systemImage: "star.fill").labelStyle(.titleAndIcon)
            }
            Text(kind == "tv" ? "Series" : "Movie")
            if let e = extra, !e.isEmpty { Text(e) }
        }
        .font(.callout)
        .foregroundStyle(.white.opacity(0.8))
    }
}

// Search: Apple's own search keyboard, posters as you type.
@MainActor
struct SearchView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @State private var query = ""
    @State private var results: [WatchCard] = []

    var body: some View {
        ScrollView {
            if query.isEmpty {
                // Not sure what to look for: ask.
                NavigationLink(value: AskRoute()) {
                    Label("Ask Cue for something to watch", systemImage: "sparkles")
                }
                .buttonStyle(PillStyle(primary: true))
                .padding(.top, 30)
            }
            PosterGrid(items: results) { openCard($0, cue: cue, nav: nav) }
        }
        .navigationDestination(for: AskRoute.self) { _ in AskView() }
        .searchable(text: $query, prompt: "Movies and shows")
        .task(id: query) {
            let q = query.trimmingCharacters(in: .whitespaces)
            guard q.count >= 2 else { results = []; return }
            try? await Task.sleep(nanoseconds: 350_000_000)
            if Task.isCancelled { return }
            if let r = try? await cue.search(q) { results = r }
        }
    }
}

// My List: the titles saved for later.
@MainActor
struct MyListView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    @State private var items: [WatchCard]?

    var body: some View {
        ScrollView {
            Text("My List").font(.system(size: 56, weight: .bold))
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, Look.gutter).padding(.top, 30)
            if let items, items.isEmpty {
                Text("Nothing here yet. Add titles with My List on their page.")
                    .foregroundStyle(.secondary)
                    .padding(80)
            } else if let items {
                PosterGrid(items: items) { openCard($0, cue: cue, nav: nav) }
            } else {
                ProgressView().padding(80)
            }
        }
        .task {
            if let h = try? await cue.home() {
                items = h.rows.first { $0.key == "my-list" }?.items ?? []
            } else {
                items = []
            }
        }
    }
}

@MainActor
struct PosterGrid: View {
    let items: [WatchCard]
    var onOpen: (WatchCard) -> Void

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(224), spacing: 48), count: 6), alignment: .leading, spacing: 56) {
            ForEach(items) { c in
                PosterCard(card: c, onOpen: onOpen)
            }
        }
        .padding(.horizontal, Look.gutter)
        .padding(.vertical, 40)
    }
}
