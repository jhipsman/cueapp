import SwiftUI

// Where a tab has got to: the titles opened, one over another, so Back
// returns through them.
@MainActor
final class Nav: ObservableObject {
    @Published var path = NavigationPath()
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
                .navigationDestination(for: PersonRoute.self) { PersonView(person: $0) }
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
    @AppStorage("showReleaseReminders") private var showReleases = true
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var catalog: HomeCatalog
    @Environment(\.scenePhase) private var phase
    @Environment(\.pageReady) private var pageReady
    let only: String?
    @Binding var history: ShelfHistory
    @State private var resumeReady = false

    var body: some View {
        Group {
            if let home = catalog.home {
                let rows = home.visibleRows(only: only, showReleases: showReleases)
                let featured = home.featured(only: only, in: rows)
                if featured == nil && !rows.isEmpty && home.partial == true && catalog.problem == nil && !resumeReady {
                    // Continue Watching can arrive just before the hero.
                    // Don't give a poster initial focus and then insert the
                    // Play buttons above it. On a slow feed make the row
                    // usable on its own and respect any subsequent move.
                    loading.task {
                        do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
                        if !Task.isCancelled { resumeReady = true }
                    }
                } else if !rows.isEmpty || featured != nil {
                    HomeShelves(only: only, rows: rows, featured: featured, incomplete: home.partial == true,
                                history: $history)
                        .onAppear { pageReady() }
                } else if home.partial == true && catalog.problem == nil {
                    loading
                } else {
                    empty
                }
            } else if catalog.problem != nil {
                empty
            } else {
                loading
            }
        }
        .task(id: cue.homeChanges) { catalog.refresh(cue) }
        .onChange(of: phase) { _, p in if p == .active { catalog.refresh(cue) } }
    }

    private var loading: some View {
        LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var empty: some View {
        VStack(spacing: 30) {
            Text(catalog.problem ?? "No titles available yet.")
                .multilineTextAlignment(.center).foregroundStyle(Look.dim)
            Button("Try Again") { catalog.refresh(cue, retry: true) }
                .buttonStyle(PillStyle(primary: true))
                .accessibilityIdentifier("home.retry")
                .entryControl()
                .onAppear { pageReady() }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// Focus updates don't need to filter the whole catalog. A partial feed can
// start with just Continue Watching, which is usable before a hero exists.
@MainActor
private struct HomeShelves: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var catalog: HomeCatalog
    @EnvironmentObject var nav: Nav
    @Environment(\.setBackdrop) private var setBackdrop
    @Environment(\.pageEntry) private var entry
    @Environment(\.isEnabled) private var enabled
    let only: String?
    let rows: [WatchRow]
    let featured: WatchCard?
    let incomplete: Bool
    @Binding var history: ShelfHistory
    @State private var restore: ShelfPosition?
    @Namespace private var shelfScope
    @State private var live: [Channel] = []
    @State private var settled: WatchCard?
    private var spot: WatchCard? { history.selection?.card(in: rows) }

    // The live row must not change identity when a new first shelf arrives.
    private enum Shelf: Identifiable {
        case titles(WatchRow)
        case live

        enum ID: Hashable { case titles(String), live }
        var id: ID {
            switch self {
            case .titles(let row): return .titles(row.id)
            case .live: return .live
            }
        }
    }

    private var shelves: [Shelf] {
        var result = rows.map(Shelf.titles)
        if !live.isEmpty && !result.isEmpty { result.insert(.live, at: 1) }
        return result
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let c = settled ?? featured {
                HomeBanner(card: c)
            } else if incomplete && catalog.problem == nil {
                VStack(alignment: .leading, spacing: 16) {
                    Text(cue.profileName.isEmpty ? "Welcome back" : "Welcome back, \(cue.profileName)")
                        .font(.system(size: 54, weight: .bold)).lineLimit(1)
                    Text("Loading more titles…").font(.system(size: 26)).foregroundStyle(Look.dim)
                }
                .padding(.leading, Look.gutter)
                .padding(.bottom, 36)
                .frame(height: 468, alignment: .bottomLeading)
            } else {
                Spacer().frame(height: 120)
            }
            ScrollViewReader { column in
                ScrollView(.vertical) {
                    // Keep adjacent rows in the focus tree even if a fast
                    // swipe hasn't brought their artwork on screen yet.
                    VStack(alignment: .leading, spacing: 10) {
                        if let f = featured {
                            FeaturedActions(card: f, browsingRow: spot != nil, scope: shelfScope,
                                            onDown: enterFirstRow) { select(nil) }
                                .id(f.id)
                        }
                        ForEach(shelves) { shelf in
                            switch shelf {
                            case .live:
                                OnNowRow(channels: live) { select(nil) }
                            case .titles(let row):
                                CardRow(title: row.title, items: row.items, wide: row.wide,
                                        removable: row.wide, releaseReminder: row.key == "out-now",
                                        remembered: history.remembered[row.id],
                                        restore: restore?.row == row.id ? restore?.item : nil) { item in
                                    select(ShelfPosition(row: row.id, item: item))
                                }
                                .equatable()
                            }
                        }
                        if catalog.problem != nil {
                            Button("Retry Loading Titles") { catalog.refresh(cue, retry: true) }
                                .buttonStyle(PillStyle()).padding(.leading, Look.gutter)
                        }
                    }
                    .padding(.top, 10)
                    .padding(.bottom, 300)
                }
                // Scrolled headings and captions must stay below the fixed banner.
                .scrollClipDisabled(false)
                .clipped()
                .focusScope(shelfScope)
                .traceFrame(.shelfViewport, when: enabled && nav.path.isEmpty)
                .onChange(of: entry, initial: true) { _, request in
                    guard request != nil else { restore = nil; return }
                    // A different tab may have refreshed the shared catalog.
                    // Never send focus to a link that no longer exists.
                    history.update(from: rows, to: rows)
                    restore = history.selection
                }
                .onChange(of: rows) { previous, current in
                    let before = history.selection
                    history.update(from: previous, to: current)
                    if history.selection != before && enabled && nav.path.isEmpty { restore = history.selection }
                }
                .onChange(of: shelves.map(\.id)) { old, new in
                    guard enabled, nav.path.isEmpty, let target = history.selection else { return }
                    let key = Shelf.ID.titles(target.row)
                    if old.firstIndex(of: key) != new.firstIndex(of: key) { column.scrollTo(key, anchor: .center) }
                }
                .onChange(of: featured != nil) { _, _ in
                    guard enabled, nav.path.isEmpty, let target = history.selection else { return }
                    column.scrollTo(Shelf.ID.titles(target.row), anchor: .center)
                }
                .onChange(of: restore) { _, target in
                    if let target { column.scrollTo(Shelf.ID.titles(target.row), anchor: .center) }
                }
            }
        }
        .task {
            guard only == nil, live.isEmpty, let result = try? await cue.channels(),
                  result.configured, !Task.isCancelled else { return }
            live = result.onNow
        }
        .onDisappear { restore = nil }
        .task(id: spot ?? featured) {
            // Paint the initial backdrop at once. Skip transient highlights.
            if spot != nil {
                do { try await Task.sleep(for: .milliseconds(160)) } catch { return }
            }
            guard !Task.isCancelled else { return }
            settled = spot
            setBackdrop((spot ?? featured)?.backdropUrl)
        }
    }

    // On the first layout pass a downward move can scroll the entire
    // viewport instead of finding the first link. Use the same request
    // as a menu return, leaving every row enabled from the start.
    private func enterFirstRow() {
        guard enabled, nav.path.isEmpty, let row = rows.first, let first = row.items.first else { return }
        restore = ShelfPosition(row: row.id, item: history.remembered[row.id] ?? first.id)
    }

    private func select(_ position: ShelfPosition?) {
        restore = nil
        history.select(position)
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
                    .traceFrame(.banner)
                FactsLine(rating: card.rating, parts: [card.year.map(String.init) ?? "", card.kind == "tv" ? "Series" : "Movie",
                                                       card.season.flatMap { s in card.episode.map { String(format: "S%02dE%02d", s, $0) } } ?? ""])
                    .traceFrame(.facts)
                if let o = card.overview, !o.isEmpty {
                    Text(o).font(.system(size: 24)).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2).lineSpacing(6).traceFrame(.synopsis)
                        .frame(width: 880, alignment: .leading)
                }
            }
            .padding(.leading, Look.gutter + 4)
            .padding(.bottom, 36)
            .id(card.id)
            .transition(.identity)
            .transaction { $0.animation = nil }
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
    @Environment(\.pageEntry) private var entry
    let card: WatchCard
    let browsingRow: Bool
    let scope: Namespace.ID
    let onDown: () -> Void
    var onFocus: () -> Void
    @State private var handledEntry: UUID?
    @State private var info: WatchTitle?
    @State private var inList = false
    @State private var editingList = false
    @FocusState private var focused: Int?

    var body: some View {
        HStack(spacing: 24) {
            Button { CueTrace.note(.playAction); play() } label: {
                Label(card.resumes || (info?.resumePosition ?? 0) > 0 || info?.resumeEpisode != nil ? "Resume" : "Play",
                      systemImage: "play.fill")
            }
            .buttonStyle(PillStyle(primary: true))
            .focused($focused, equals: 0)
            .prefersDefaultFocus(!browsingRow, in: scope)
            .accessibilityIdentifier("featured.play.\(card.kind)")
            .onMoveCommand { direction in
                if direction == .down, focused == 0 { onDown() }
            }
            Button {
                guard !editingList else { return }
                CueTrace.note(.listAction)
                let want = !inList
                editingList = true
                Task {
                    defer { editingList = false }
                    do {
                        try await cue.setInList(card.kind, card.tmdbId, want)
                        inList = want
                    } catch is CancellationError {
                        return
                    } catch {
                        cue.say("Couldn’t update My List. Please try again.")
                    }
                }
            } label: {
                Label(inList ? "In My List" : "My List", systemImage: inList ? "checkmark" : "plus")
            }
            .buttonStyle(PillStyle())
            .focused($focused, equals: 1)
            .accessibilityIdentifier("featured.list")
            .disabled(info == nil)
            Button("More Info") { CueTrace.note(.infoAction); nav.path.append(card) }
                .buttonStyle(PillStyle())
                .focused($focused, equals: 2)
                .accessibilityIdentifier("featured.info")
        }
        .padding(.leading, Look.gutter)
        .padding(.vertical, 16)
        .focusSection()
        .onChange(of: focused) { _, control in
            guard let control else { return }
            CueTrace.note(control == 0 ? .playFocus : control == 1 ? .listFocus : .infoFocus)
            onFocus()
        }
        .task(id: entry) {
            guard let entry, handledEntry != entry else { return }
            handledEntry = entry
            // A delayed hero must never pull focus off Continue Watching.
            if !browsingRow { focused = 0 }
        }
        .task(id: cue.playbackChanges) {
            if let t = try? await cue.title(card.kind, card.tmdbId), !Task.isCancelled {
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
    let channels: [Channel]
    let onFocus: () -> Void
    @FocusState private var focusedChannel: String?
    @State private var playing: Channel?

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("On Now")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.leading, Look.gutter + 4)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 30) {
                    ForEach(channels) { ch in
                        Button { CueTrace.note(.channelAction); playing = ch } label: { OnNowCard(channel: ch) }
                            .focused($focusedChannel, equals: ch.id)
                            .buttonStyle(LiftStyle(scale: 1.06))
                            .accessibilityIdentifier("home.channel")
                    }
                }
                .padding(.horizontal, Look.gutter)
                .padding(.top, 24)
                .padding(.bottom, 40)
            }
            .scrollClipDisabled()
        }
        .focusSection()
        .onChange(of: focusedChannel) { _, id in
            if id != nil {
                CueTrace.note(.channelFocus)
                onFocus()
            }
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
        .frame(width: 520, alignment: .leading)
        .frame(minHeight: 150, alignment: .leading)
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

// Search: Apple's own search keyboard, and posters as you type: the best
// matches, then more like the best one. Before anything's typed, titles
// picked for the profile and every genre as a coloured tile (as on the
// phone and the Fire TV).
struct SearchGenre: Hashable {
    let name: String
    let movie: Int?
    let tv: Int?
    let from: UInt32
    let to: UInt32

    static let all: [SearchGenre] = [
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

    var colours: [Color] { [Self.colour(from), Self.colour(to)] }
    private static func colour(_ hex: UInt32) -> Color {
        Color(red: Double(hex >> 16 & 0xFF) / 255, green: Double(hex >> 8 & 0xFF) / 255, blue: Double(hex & 0xFF) / 255)
    }
}

@MainActor
struct SearchView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.pageReady) private var pageReady
    @State private var query = ""
    @State private var rows: [WatchRow] = []
    @State private var didYouMean: String?
    @State private var loadedTerm: String?
    @State private var waiting = false
    @State private var issue = ""
    @State private var retry = 0
    @State private var picks: WatchRow?
    @State private var genre: SearchGenre?
    @State private var genreItems: [WatchCard]?
    @Environment(\.pageEntry) private var entry
    @FocusState private var askFocused: Bool
    @FocusState private var focusedGenre: String?
    @State private var handledEntry: UUID?
    private var term: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        VStack(alignment: .leading, spacing: 32) {
            // Keep both controls in the page's focus hierarchy. The tvOS
            // searchable presentation can take over the whole navigation stack.
            HStack(spacing: 44) {
                NavigationLink(value: AskRoute()) {
                    Label("Ask Cue", systemImage: "sparkles")
                }
                .buttonStyle(PillStyle(primary: true))
                .focused($askFocused)
                .accessibilityIdentifier("search.ask")
                .traceFrame(.askButton)
                TextField("Movies and shows", text: $query)
                    .accessibilityIdentifier("search.field")
                    .traceFrame(.queryBox)
            }
            .padding(.horizontal, Look.gutter)
            // The pinned score occupies the top-right corner. Leave the
            // search field, including its focused border, below it.
            .padding(.top, 116)
            .focusSection()
            .task(id: entry) {
                guard let entry, entry != handledEntry else { return }
                handledEntry = entry
                askFocused = true
            }
            ScrollView {
                if term.count < 2 {
                    if let genre {
                        genrePage(genre)
                    } else {
                        start
                    }
                } else if !issue.isEmpty {
                    Text(issue).foregroundStyle(Look.dim)
                    Button("Try Again") { retry += 1 }.buttonStyle(PillStyle())
                } else if waiting {
                    LoadingMark(size: 48).padding(40)
                } else if rows.isEmpty {
                    Text("No matches for “\(term)”").foregroundStyle(Look.dim).padding(40)
                } else {
                    found
                }
            }
        }
        .navigationDestination(for: AskRoute.self) { _ in AskView() }
        .onAppear { pageReady() }
        // Back from a genre: the tiles, with the highlight on its tile.
        .onExitCommand(perform: backToGenres)
        .onChange(of: askFocused) { _, active in
            if active { CueTrace.note(.askFocus) }
        }
        .task {
            // Quietly nothing when the server is older than this.
            if picks == nil, let answer = try? await cue.searchRows("") {
                picks = answer.sections.first { !$0.items.isEmpty }
            }
        }
        .task(id: genre) {
            guard let g = genre else { return }
            genreItems = nil
            async let films = genreCards("movie", g.movie)
            async let shows = genreCards("tv", g.tv)
            let (f, s) = await (films, shows)
            guard !Task.isCancelled, genre == g else { return }
            // Films and shows taking turns, most popular first.
            var mixed: [WatchCard] = []
            var seen = Set<String>()
            for i in 0..<max(f.count, s.count) {
                var pair: [WatchCard] = []
                if i < f.count { pair.append(f[i]) }
                if i < s.count { pair.append(s[i]) }
                for c in pair where seen.insert(c.id).inserted { mixed.append(c) }
            }
            genreItems = mixed
        }
        .task(id: "\(retry):\(term)") {
            let q = term
            // Returning from a title must leave the focused result in place.
            guard loadedTerm != q else { return }
            loadedTerm = nil
            rows = []
            didYouMean = nil
            issue = ""
            waiting = q.count >= 2
            guard waiting else { return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                let answer = try await cue.searchRows(q)
                guard !Task.isCancelled, q == term else { return }
                rows = answer.sections.filter { !$0.items.isEmpty }
                didYouMean = answer.didYouMean
                loadedTerm = q
            } catch {
                guard !Task.isCancelled, q == term else { return }
                issue = error.localizedDescription
            }
            waiting = false
        }
    }

    private var backToGenres: (() -> Void)? {
        guard let name = genre?.name, term.count < 2 else { return nil }
        return {
            genre = nil
            Task { @MainActor in
                try? await Task.sleep(for: .milliseconds(60))
                focusedGenre = name
            }
        }
    }

    private func genreCards(_ kind: String, _ id: Int?) async -> [WatchCard] {
        guard let id else { return [] }
        return (try? await cue.genre(kind, id)) ?? []
    }

    // Nothing typed: the profile's picks, then the genres.
    private var start: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let picks {
                CardRow(title: picks.title, items: picks.items)
            }
            Text("Browse by Genre")
                .font(.system(size: 28, weight: .semibold))
                .foregroundStyle(.white.opacity(0.95))
                .padding(.leading, Look.gutter + 4)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 40), count: 4), alignment: .leading, spacing: 40) {
                ForEach(SearchGenre.all, id: \.name) { g in
                    Button { genre = g } label: { GenreTile(genre: g) }
                        .buttonStyle(LiftStyle(scale: 1.06))
                        .focused($focusedGenre, equals: g.name)
                        .accessibilityIdentifier("search.genre.\(g.name)")
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.top, 20)
            .padding(.bottom, 60)
            .focusSection()
        }
    }

    private func genrePage(_ g: SearchGenre) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 18) {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(LinearGradient(colors: g.colours, startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 26, height: 26)
                Text(g.name).font(.system(size: 40, weight: .bold))
                    .accessibilityIdentifier("search.genre.heading")
            }
            .padding(.leading, Look.gutter + 4)
            if let genreItems {
                PosterGrid(items: genreItems)
            } else {
                LoadingMark(size: 48).padding(40)
            }
        }
    }

    // What a search found: one kind of answer as a grid, several as rows.
    @ViewBuilder private var found: some View {
        if let didYouMean {
            Text("Showing results for “\(didYouMean)”")
                .font(.system(size: 26, weight: .semibold)).foregroundStyle(Look.dim)
                .padding(.leading, Look.gutter + 4)
        }
        if rows.count == 1 {
            PosterGrid(items: rows[0].items)
        } else {
            VStack(alignment: .leading, spacing: 8) {
                ForEach(rows) { row in
                    CardRow(title: row.title, items: row.items)
                }
            }
        }
    }
}

// A genre's tile: its name on its colours, with a soft circle in the
// corner (as on the phone).
private struct GenreTile: View {
    let genre: SearchGenre

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            LinearGradient(colors: genre.colours, startPoint: .topLeading, endPoint: .bottomTrailing)
            GeometryReader { geo in
                Circle().fill(.white.opacity(0.14))
                    .frame(width: geo.size.width * 0.6, height: geo.size.width * 0.6)
                    .offset(x: geo.size.width * 0.58, y: -geo.size.width * 0.22)
            }
            LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
            Text(genre.name)
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                .lineLimit(1)
                .padding(.horizontal, 22).padding(.bottom, 16)
        }
        .frame(height: 150)
        .frame(maxWidth: .infinity)
        .clipped()
    }
}

// Keep a failed page actionable with the remote. A network error should
// never be displayed as a successful, empty collection.
struct CatalogStatus: View {
    let problem: String
    let retry: () -> Void

    var body: some View {
        if problem.isEmpty {
            LoadingMark(size: 48)
        } else {
            VStack(alignment: .leading, spacing: 24) {
                Text(problem).foregroundStyle(Look.dim).lineLimit(3)
                Button("Try Again", action: retry).buttonStyle(PillStyle(primary: true))
            }
        }
    }
}

// My List: the titles saved for later.
@MainActor
struct MyListView: View {
    @EnvironmentObject var cue: Cue
    @State private var items: [WatchCard]?
    @State private var problem = ""
    @State private var retry = 0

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
                PosterGrid(items: items)
            } else {
                CatalogStatus(problem: problem) { retry += 1 }.padding(80)
            }
        }
        .task(id: [cue.homeChanges, retry]) {
            problem = ""
            do {
                let h = try await cue.home()
                guard !Task.isCancelled else { return }
                items = h.rows.first { $0.key == "my-list" }?.items ?? []
            } catch {
                guard !Task.isCancelled else { return }
                if items == nil { problem = error.localizedDescription }
                else { cue.say("Couldn’t refresh My List.") }
            }
        }
    }
}

@MainActor
struct PosterGrid: View {
    let items: [WatchCard]

    var body: some View {
        LazyVGrid(columns: Array(repeating: GridItem(.fixed(224), spacing: 48), count: 6), alignment: .leading, spacing: 56) {
            ForEach(items) { c in
                PosterCard(card: c)
            }
        }
        .padding(.horizontal, Look.gutter)
        .padding(.vertical, 40)
    }
}
