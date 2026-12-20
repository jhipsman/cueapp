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

// Search: Apple's own search keyboard, posters as you type.
@MainActor
struct SearchView: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.pageReady) private var pageReady
    @State private var query = ""
    @State private var results: [WatchCard] = []
    @State private var loadedTerm: String?
    @State private var waiting = false
    @State private var issue = ""
    @State private var retry = 0
    @Environment(\.pageEntry) private var entry
    @FocusState private var askFocused: Bool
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
                if !issue.isEmpty {
                    Text(issue).foregroundStyle(Look.dim)
                    Button("Try Again") { retry += 1 }.buttonStyle(PillStyle())
                } else if waiting {
                    LoadingMark(size: 48).padding(40)
                } else if term.count >= 2 && results.isEmpty {
                    Text("No matches for “\(term)”").foregroundStyle(Look.dim).padding(40)
                }
                PosterGrid(items: results)
            }
        }
        .navigationDestination(for: AskRoute.self) { _ in AskView() }
        .onAppear { pageReady() }
        .onChange(of: askFocused) { _, active in
            if active { CueTrace.note(.askFocus) }
        }
        .task(id: "\(retry):\(term)") {
            let q = term
            // Returning from a title must leave the focused result in place.
            guard loadedTerm != q else { return }
            loadedTerm = nil
            results = []
            issue = ""
            waiting = q.count >= 2
            guard waiting else { return }
            do {
                try await Task.sleep(for: .milliseconds(250))
                let matches = try await cue.search(q)
                guard !Task.isCancelled, q == term else { return }
                results = matches
                loadedTerm = q
            } catch {
                guard !Task.isCancelled, q == term else { return }
                issue = error.localizedDescription
            }
            waiting = false
        }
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
