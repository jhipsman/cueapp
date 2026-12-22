import SwiftUI

// A title's page: the picture big, Play or Resume, My List and thumbs,
// a show's seasons and episodes, its film series, the cast and More Like
// This. Opening it asks Cue to find the version Play will use, so Play
// starts at once (Cue.lookAhead, as on Apple TV).

extension View {
    // Where cards and cast lead, from any tab.
    func cueDestinations() -> some View {
        navigationDestination(for: TitleRoute.self) { TitlePage(route: $0) }
            .navigationDestination(for: CastRoute.self) { CastPage(route: $0) }
    }
}

@MainActor
struct TitlePage: View {
    @EnvironmentObject var cue: Cue
    let route: TitleRoute
    @State private var title: WatchTitle?
    @State private var problem = ""
    @State private var inList = false
    @State private var thumb = ""
    @State private var reminding = false
    @State private var season: Int?
    @State private var episodes: [WatchEpisode] = []
    @State private var loadingEpisodes = false
    @State private var expanded = false

    var body: some View {
        ScrollView {
            if let t = title {
                content(t)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }
                    .padding(.top, 160)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 260)
            }
        }
        .scrollIndicators(.hidden)
        .ignoresSafeArea(edges: .top)
        .background(CueBackdrop())
        .navigationTitle(route.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbarBackground(.hidden, for: .navigationBar)
        .task { if title == nil { await load() } }
        .onChange(of: cue.playbackChanges) { _, _ in
            Task { await reloadProgress() }
        }
    }

    @ViewBuilder
    private func content(_ t: WatchTitle) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            header(t)
            VStack(alignment: .leading, spacing: 14) {
                actions(t)
                if let note = t.theaterNote, !note.isEmpty {
                    Label(note, systemImage: "ticket").font(.footnote).foregroundStyle(Color.cueDim)
                }
                if let tagline = t.tagline, !tagline.isEmpty {
                    Text(tagline).font(.subheadline.italic()).foregroundStyle(Color.cueWhite.opacity(0.85))
                }
                if let overview = t.overview, !overview.isEmpty {
                    Text(overview)
                        .font(.subheadline)
                        .foregroundStyle(Color.cueWhite.opacity(0.85))
                        .lineLimit(expanded ? nil : 4)
                        .onTapGesture { withAnimation(.cueSettle(0.3)) { expanded.toggle() } }
                }
                if let d = t.directors, !d.isEmpty {
                    Text("Directed by \(d.joined(separator: ", "))")
                        .font(.footnote)
                        .foregroundStyle(Color.cueDim)
                }
                if let r = t.ratings { RatingsLine(ratings: r) }
            }
            .padding(.horizontal, 16)

            if let next = t.nextEpisode, let coming = next.coming {
                Label("Next episode \(coming.lowercased())", systemImage: "calendar")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 16)
            }
            if t.kind == "tv", let seasons = t.seasons, !seasons.isEmpty {
                episodesSection(t, seasons: seasons)
            }
            if let series = t.collection, !series.parts.isEmpty {
                Shelf(row: WatchRow(key: "series", title: series.label.map { "\(series.name) · \($0)" } ?? series.name, items: series.parts))
            }
            if let people = t.people, !people.isEmpty {
                castRow(people)
            }
            if let more = t.more, !more.isEmpty {
                Shelf(row: WatchRow(key: "more", title: "More Like This", items: more))
            }
        }
        .padding(.bottom, 32)
    }

    private func header(_ t: WatchTitle) -> some View {
        ZStack(alignment: .bottomLeading) {
            GeometryReader { g in
                Art(source: t.backdropUrl ?? t.posterUrl, edge: max(g.size.width, g.size.height), card: false)
                    .frame(width: g.size.width, height: g.size.height)
                    .clipped()
            }
            LinearGradient(colors: [.clear, Color.cueBackground.opacity(0.7), Color.cueBackground],
                           startPoint: .init(x: 0.5, y: 0.4), endPoint: .bottom)
            VStack(alignment: .leading, spacing: 8) {
                if let logo = t.logoUrl, !logo.isEmpty {
                    Art(source: logo, edge: 260, card: false, fit: true)
                        .frame(maxWidth: 240, maxHeight: 84, alignment: .leading)
                } else {
                    Text(t.title).font(.system(size: 30, weight: .bold)).lineLimit(3)
                }
                Text(facts(t))
                    .font(.footnote.weight(.medium))
                    .foregroundStyle(Color.cueDim)
            }
            .padding(.horizontal, 16)
        }
        .frame(height: 360)
    }

    private func facts(_ t: WatchTitle) -> String {
        var parts: [String] = []
        if let y = t.year { parts.append(String(y)) }
        if let c = t.certification, !c.isEmpty { parts.append(c) }
        if let r = t.runtime, r > 0 { parts.append(r >= 60 ? "\(r / 60)h \(r % 60)m" : "\(r)m") }
        if t.kind == "tv", let n = t.seasons?.filter({ $0.number > 0 }).count, n > 0 {
            parts.append(n == 1 ? "1 Season" : "\(n) Seasons")
        }
        if let g = t.genres, !g.isEmpty { parts.append(g.prefix(2).joined(separator: ", ")) }
        if let r = t.rating, r > 0 { parts.append(String(format: "★ %.1f", r)) }
        return parts.joined(separator: " · ")
    }

    @ViewBuilder
    private func actions(_ t: WatchTitle) -> some View {
        if let notOut = t.notOut, !notOut.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                Label(notOut, systemImage: "calendar").font(.subheadline.weight(.medium))
                Button {
                    let on = !reminding
                    reminding = on
                    Task {
                        if !(await cue.setRemind(t.kind, t.tmdbId, on, session: cue.sessionID)) { reminding = !on }
                    }
                } label: {
                    Label(reminding ? "Reminder Set" : "Remind Me", systemImage: reminding ? "bell.fill" : "bell")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(PhonePill(primary: !reminding))
            }
        } else {
            Button { play(t) } label: {
                Label(playLabel(t), systemImage: "play.fill").frame(maxWidth: .infinity)
            }
            .buttonStyle(PhonePill(primary: true))
        }
        HStack(spacing: 10) {
            Button { toggleList(t) } label: {
                Label("My List", systemImage: inList ? "checkmark" : "plus").frame(maxWidth: .infinity)
            }
            Button { setThumb(t, thumb == "up" ? "" : "up") } label: {
                Image(systemName: thumb == "up" ? "hand.thumbsup.fill" : "hand.thumbsup").frame(width: 28)
            }
            Button { setThumb(t, thumb == "down" ? "" : "down") } label: {
                Image(systemName: thumb == "down" ? "hand.thumbsdown.fill" : "hand.thumbsdown").frame(width: 28)
            }
        }
        .buttonStyle(PhonePill())
    }

    private func playLabel(_ t: WatchTitle) -> String {
        if t.kind == "tv", let s = t.resumeSeason, let e = t.resumeEpisode { return "Resume S\(s):E\(e)" }
        if (t.resumePosition ?? 0) > 0 { return "Resume" }
        return "Play"
    }

    private func play(_ t: WatchTitle) {
        if t.kind == "tv" {
            let s = t.resumeSeason ?? t.seasons?.first(where: { $0.number > 0 })?.number ?? 1
            let e = t.resumeEpisode ?? 1
            cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: s, episode: e, title: t.title, subtitle: "S\(s):E\(e)", start: -1)
        } else {
            cue.playing = PlayRequest(kind: "movie", tmdbId: t.tmdbId, season: 0, episode: 0, title: t.title, subtitle: "", start: -1)
        }
    }

    // ---- Seasons and episodes ----

    @ViewBuilder
    private func episodesSection(_ t: WatchTitle, seasons: [SeasonInfo]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Menu {
                ForEach(seasons, id: \.number) { s in
                    Button(s.name.isEmpty ? "Season \(s.number)" : s.name) { choose(season: s.number) }
                }
            } label: {
                HStack(spacing: 6) {
                    Text(seasonName(seasons)).font(.title3.bold())
                    Image(systemName: "chevron.down").font(.footnote.bold())
                }
                .foregroundStyle(Color.cueWhite)
            }
            .padding(.horizontal, 16)
            if loadingEpisodes && episodes.isEmpty {
                ProgressView().frame(maxWidth: .infinity).padding(20)
            }
            LazyVStack(alignment: .leading, spacing: 16) {
                ForEach(episodes) { ep in
                    EpisodeRow(episode: ep, show: t, onPlay: { playEpisode(t, ep) }, onMark: { mark(t, ep) })
                }
            }
            .padding(.horizontal, 16)
        }
    }

    private func seasonName(_ seasons: [SeasonInfo]) -> String {
        guard let n = season, let s = seasons.first(where: { $0.number == n }) else { return "Episodes" }
        return s.name.isEmpty ? "Season \(n)" : s.name
    }

    private func choose(season n: Int) {
        guard let t = title else { return }
        season = n
        Task { await loadEpisodes(t.tmdbId, n) }
    }

    private func loadEpisodes(_ id: Int, _ n: Int) async {
        loadingEpisodes = true
        defer { loadingEpisodes = false }
        if let list = try? await cue.season(id, n), season == n {
            episodes = list
        }
    }

    private func playEpisode(_ t: WatchTitle, _ ep: WatchEpisode) {
        guard ep.aired != false else { return }
        let resume = (ep.finished == true) ? 0.0 : -1.0
        cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: ep.season, episode: ep.episode,
                                  title: t.title, subtitle: "S\(ep.season):E\(ep.episode) · \(ep.title)", start: resume)
    }

    private func mark(_ t: WatchTitle, _ ep: WatchEpisode) {
        let on = ep.finished != true
        Task {
            do {
                try await cue.setEpisodeWatched(t.tmdbId, season: ep.season, episode: ep.episode, runtime: ep.runtime, on)
                if let i = episodes.firstIndex(where: { $0.id == ep.id }) {
                    episodes[i].finished = on
                    episodes[i].progress = on ? 1 : nil
                }
            } catch {
                cue.say("Couldn’t update that episode. Try again.")
            }
        }
    }

    private func castRow(_ people: [Person]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Cast").font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { p in
                        NavigationLink(value: CastRoute(id: p.id, name: p.name)) {
                            VStack(spacing: 6) {
                                ZStack {
                                    Circle().fill(Color.cuePanel)
                                    Text(String(p.name.prefix(1))).font(.title2.bold()).foregroundStyle(Color.cueDim)
                                    Art(source: p.photo, edge: 80)
                                }
                                .frame(width: 76, height: 76)
                                .clipShape(Circle())
                                Text(p.name).font(.caption.weight(.semibold)).lineLimit(2)
                                if let c = p.character, !c.isEmpty {
                                    Text(c).font(.caption2).foregroundStyle(Color.cueDim).lineLimit(1)
                                }
                            }
                            .multilineTextAlignment(.center)
                            .foregroundStyle(Color.cueWhite)
                            .frame(width: 84)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    // ---- Loading and changes ----

    private func load() async {
        problem = ""
        do {
            let t = try await cue.title(route.kind, route.id)
            title = t
            inList = t.inList == true
            thumb = t.thumb ?? ""
            reminding = t.reminding == true
            if t.notOut == nil || t.notOut?.isEmpty == true {
                let s = t.kind == "tv" ? (t.resumeSeason ?? t.seasons?.first(where: { $0.number > 0 })?.number ?? 1) : 0
                let e = t.kind == "tv" ? (t.resumeEpisode ?? 1) : 0
                cue.lookAhead(kind: t.kind, tmdbId: t.tmdbId, season: s, episode: e)
            }
            if t.kind == "tv", let seasons = t.seasons, !seasons.isEmpty {
                let n = t.resumeSeason ?? seasons.first(where: { $0.number > 0 })?.number ?? seasons[0].number
                season = n
                await loadEpisodes(t.tmdbId, n)
            }
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    // After playing: the Resume button and the episodes' progress.
    private func reloadProgress() async {
        guard title != nil, let t = try? await cue.title(route.kind, route.id) else { return }
        title = t
        if let n = season { await loadEpisodes(t.tmdbId, n) }
    }

    private func toggleList(_ t: WatchTitle) {
        let on = !inList
        inList = on
        Task {
            do {
                try await cue.setInList(t.kind, t.tmdbId, on)
                cue.say(on ? "Added to My List." : "Removed from My List.")
            } catch {
                inList = !on
                cue.say("Couldn’t update My List. Try again.")
            }
        }
    }

    private func setThumb(_ t: WatchTitle, _ value: String) {
        let before = thumb
        thumb = value
        Task {
            do { try await cue.setThumb(t.kind, t.tmdbId, value) } catch { thumb = before }
        }
    }
}

// An episode: its picture with progress, its name and what happens in it.
// Tap to play; Watched and Notify Me sit on the right.
@MainActor
private struct EpisodeRow: View {
    @EnvironmentObject var cue: Cue
    let episode: WatchEpisode
    let show: WatchTitle
    let onPlay: () -> Void
    let onMark: () -> Void
    @State private var notify: Bool?

    var body: some View {
        let aired = episode.aired != false
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                Button(action: onPlay) {
                    ZStack(alignment: .bottom) {
                        Color.cuePanel
                        Art(source: episode.stillUrl, edge: 150)
                        if aired {
                            Image(systemName: "play.fill")
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(.white)
                                .frame(width: 30, height: 30)
                                .background(.ultraThinMaterial, in: Circle())
                                .frame(maxWidth: .infinity, maxHeight: .infinity)
                        }
                        if let p = episode.progress, p > 0, episode.finished != true {
                            ProgressLine(fraction: p, accent: cue.accentColor).padding(6)
                        }
                    }
                    .frame(width: 136, height: 77)
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(PressStyle())
                .disabled(!aired)
                VStack(alignment: .leading, spacing: 3) {
                    Text("\(episode.episode). \(episode.title)")
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(2)
                    HStack(spacing: 6) {
                        if let r = episode.runtime, r > 0 { Text("\(r)m") }
                        if let coming = episode.coming, !aired { Text(coming) }
                        if episode.finished == true { Label("Watched", systemImage: "checkmark.circle.fill").labelStyle(.titleAndIcon) }
                    }
                    .font(.caption)
                    .foregroundStyle(Color.cueDim)
                }
                Spacer(minLength: 0)
                if aired {
                    Menu {
                        Button(action: onPlay) { Label("Play", systemImage: "play.fill") }
                        Button(action: onMark) {
                            Label(episode.finished == true ? "Mark Unwatched" : "Mark Watched",
                                  systemImage: episode.finished == true ? "circle" : "checkmark.circle")
                        }
                    } label: {
                        Image(systemName: "ellipsis").frame(width: 32, height: 32).foregroundStyle(Color.cueDim)
                    }
                } else {
                    let on = notify ?? episode.notify == true
                    Button {
                        notify = !on
                        Task {
                            if !(await cue.setEpisodeNotify(show.tmdbId, episode.season, episode.episode, !on, session: cue.sessionID)) {
                                notify = on
                            }
                        }
                    } label: {
                        Image(systemName: on ? "bell.fill" : "bell").frame(width: 32, height: 32)
                    }
                    .accessibilityLabel(on ? "Notification on" : "Notify me")
                }
            }
            if let o = episode.overview, !o.isEmpty {
                Text(o)
                    .font(.footnote)
                    .foregroundStyle(Color.cueWhite.opacity(0.7))
                    .lineLimit(3)
            }
        }
        .opacity(aired ? 1 : 0.75)
    }
}

private struct RatingsLine: View {
    let ratings: Ratings

    var body: some View {
        HStack(spacing: 14) {
            if let v = ratings.imdb, !v.isEmpty { Text("IMDb \(v)") }
            if let v = ratings.rottenTomatoes, !v.isEmpty { Text("🍅 \(v)") }
            if let v = ratings.metacritic, !v.isEmpty { Text("Metacritic \(v)") }
        }
        .font(.footnote.weight(.semibold))
        .foregroundStyle(Color.cueDim)
    }
}

// ---- People ----

struct CastRoute: Hashable {
    let id: Int
    let name: String
}

struct CastDetails: Decodable, Sendable {
    let id: Int
    let name: String
    let photo: String?
    let biography: String?
    let born: String?
    let birthplace: String?
    let knownFor: String?
    let credits: [WatchCard]?
}

@MainActor
struct CastPage: View {
    @EnvironmentObject var cue: Cue
    let route: CastRoute
    @State private var page: CastDetails?
    @State private var problem = ""
    @State private var expanded = false

    var body: some View {
        ScrollView {
            if let p = page {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(alignment: .top, spacing: 16) {
                        ZStack {
                            Color.cuePanel
                            Art(source: p.photo, edge: 160)
                        }
                        .frame(width: 110, height: 150)
                        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(p.name).font(.title2.bold())
                            if let k = p.knownFor, !k.isEmpty { Text(k).font(.subheadline).foregroundStyle(Color.cueDim) }
                            if let b = p.born, !b.isEmpty { Text("Born \(b)").font(.footnote).foregroundStyle(Color.cueDim) }
                            if let b = p.birthplace, !b.isEmpty { Text(b).font(.footnote).foregroundStyle(Color.cueDim) }
                        }
                    }
                    .padding(.horizontal, 16)
                    if let bio = p.biography, !bio.isEmpty {
                        Text(bio)
                            .font(.subheadline)
                            .foregroundStyle(Color.cueWhite.opacity(0.85))
                            .lineLimit(expanded ? nil : 5)
                            .onTapGesture { withAnimation(.cueSettle(0.3)) { expanded.toggle() } }
                            .padding(.horizontal, 16)
                    }
                    if let credits = p.credits, !credits.isEmpty {
                        PosterGrid(cards: credits)
                    }
                }
                .padding(.vertical, 16)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }.padding(.top, 120)
            } else {
                ProgressView().frame(maxWidth: .infinity).padding(.top, 200)
            }
        }
        .background(CueBackdrop())
        .navigationTitle(route.name)
        .navigationBarTitleDisplayMode(.inline)
        .task { if page == nil { await load() } }
    }

    private func load() async {
        problem = ""
        do { page = try await cue.get("/api/watch/person/\(route.id)") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
    }
}

// Posters in a grid, three or more across.
@MainActor
struct PosterGrid: View {
    let cards: [WatchCard]

    var body: some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 140), spacing: 10)], spacing: 14) {
            ForEach(cards) { card in
                CardLink(card: card) {
                    GeometryReader { g in
                        Poster(card: card, width: g.size.width)
                    }
                    .aspectRatio(2 / 3, contentMode: .fit)
                }
                .buttonStyle(PressStyle())
                .contextMenu { CardMenu(card: card, row: "grid") }
            }
        }
        .padding(.horizontal, 16)
    }
}
