import SwiftUI

// A film's or a show's page, as on Fire TV: its picture across the top
// right fading into the page, the title big, its facts and story, the white
// Play pill with round buttons beside it (My List, thumbs), then a show's
// seasons and episodes, the cast, and more like it.
@MainActor
struct TitleView: View {
    @EnvironmentObject var cue: Cue
    @EnvironmentObject var nav: Nav
    let kind: String
    let tmdbId: Int
    @State private var title: WatchTitle?
    @State private var problem = ""
    @State private var season = 0
    @State private var episodes: [WatchEpisode] = []
    @State private var inList = false
    @State private var thumb = ""
    @State private var reminding = false
    @State private var caption = ""

    var body: some View {
        ZStack(alignment: .topLeading) {
            Backdrop(url: title?.backdropUrl, width: 0.78, height: 0.9)
            if let t = title {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 44) {
                        header(t)
                        if kind == "tv", let seasons = t.seasons, !seasons.isEmpty {
                            VStack(alignment: .leading, spacing: 8) {
                                seasonPicker(seasons)
                                episodeRow(t)
                            }
                        }
                        if let people = t.people, !people.isEmpty {
                            castRow(people)
                        }
                        if let more = t.more, !more.isEmpty {
                            CardRow(title: "More Like This", items: Array(more.prefix(18))) { openCard($0, cue: cue, nav: nav) }
                        }
                    }
                    .padding(.bottom, 120)
                }
                .scrollClipDisabled()
                .transition(.opacity)
            } else if !problem.isEmpty {
                Text(problem).foregroundStyle(Look.dim).frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Look.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.3), value: title == nil)
        .task { await load() }
        .task(id: season) { await loadEpisodes() }
    }

    // ---- The top ----

    private func header(_ t: WatchTitle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 300)
            TitleLogo(kind: t.kind, tmdbId: t.tmdbId, title: t.title, known: t.logoUrl ?? "", size: 96, maxWidth: 760, maxHeight: 220)
            FactsLine(rating: t.rating, parts: [t.year.map(String.init) ?? "", t.certification ?? "", runtimeText(t.runtime),
                                                t.genres?.prefix(2).joined(separator: ", ") ?? ""])
                .padding(.top, 28)
            ScoresLine(ratings: t.ratings).padding(.top, 14)
            if let o = t.overview, !o.isEmpty {
                Text(o).font(.system(size: 24)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3).lineSpacing(8)
                    .frame(width: 1100, alignment: .leading)
                    .padding(.top, 20)
            }
            if let note = t.notOut ?? t.theaterNote, !note.isEmpty {
                Text(note).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.09))
                    .padding(.top, 16)
            }
            if let d = t.directors, !d.isEmpty {
                (Text(t.kind == "tv" ? "Created by  " : "Directed by  ").foregroundColor(Look.dim) + Text(d.prefix(2).joined(separator: ", ")))
                    .font(.system(size: 20))
                    .padding(.top, 16)
            }
            HStack(spacing: 24) {
                if t.notOut?.isEmpty == false {
                    // Not out to stream yet: nothing to play, so be told when it is.
                    Button {
                        Task {
                            let on = !reminding
                            if (try? await cue.setRemind(t.kind, t.tmdbId, on)) != nil { reminding = on }
                        }
                    } label: {
                        Label(reminding ? "Reminding You" : "Remind Me", systemImage: reminding ? "bell.fill" : "bell")
                    }
                    .buttonStyle(PillStyle(primary: true))
                } else {
                    Button { play(t) } label: { Label(playLabel(t), systemImage: "play.fill") }
                        .buttonStyle(PillStyle(primary: true))
                }
                round(inList ? "In My List" : "Add to My List", inList ? "checkmark" : "plus", on: inList) {
                    Task {
                        let on = !inList
                        if (try? await cue.setInList(t.kind, t.tmdbId, on)) != nil { inList = on }
                    }
                }
                thumbButton(t, "up")
                thumbButton(t, "down")
            }
            .padding(.top, 36)
            .focusSection()
            Text(caption).font(.system(size: 20)).foregroundStyle(Look.dim)
                .frame(height: 28).padding(.top, 14).padding(.leading, 8)
        }
        .padding(.leading, Look.gutter + 4)
    }

    private func round(_ label: String, _ icon: String, on: Bool, action: @escaping () -> Void) -> some View {
        RoundAction(label: label, icon: icon, on: on, caption: $caption, action: action)
    }

    // Thumbs up, or down (Not for Me: it leaves Home); pressing the one
    // that's on takes it off again.
    private func thumbButton(_ t: WatchTitle, _ which: String) -> some View {
        let on = thumb == which
        let icon = which == "up" ? "hand.thumbsup" : "hand.thumbsdown"
        let label = which == "up" ? (on ? "Liked" : "Like") : (on ? "Not for me (it stays off Home)" : "Not for me")
        return round(label, on ? icon + ".fill" : icon, on: on) {
            Task {
                let next = on ? "" : which
                if (try? await cue.setThumb(t.kind, t.tmdbId, next)) != nil { thumb = next }
            }
        }
    }

    private func playLabel(_ t: WatchTitle) -> String {
        if t.kind == "tv", let s = t.resumeSeason, let e = t.resumeEpisode {
            return "Resume S\(s):E\(e)"
        }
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

    private func seasonPicker(_ seasons: [SeasonInfo]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(seasons, id: \.number) { s in
                    Button(s.name) { season = s.number }
                        .buttonStyle(ChoiceStyle(selected: season == s.number, accent: cue.accentColor))
                }
                // The whole season watched (or not) at once.
                if !episodes.isEmpty {
                    let all = episodes.allSatisfy { $0.finished == true }
                    Button(all ? "Mark Season Unwatched" : "Mark Season Watched") { markSeason(!all) }
                        .buttonStyle(PillStyle(primary: false))
                        .padding(.leading, 16)
                }
            }
            .padding(.horizontal, Look.gutter - 8)
            .padding(.vertical, 12)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private func episodeRow(_ t: WatchTitle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 32) {
                ForEach(episodes) { e in
                    EpisodeCard(episode: e) {
                        cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: e.season, episode: e.episode,
                                                  title: t.title, subtitle: "S\(e.season):E\(e.episode) · \(e.title)", start: -1)
                    }
                    .contextMenu {
                        Button(e.finished == true ? "Mark as Not Watched" : "Mark as Watched") { mark([e], e.finished != true) }
                    }
                }
            }
            .padding(.horizontal, Look.gutter)
            .padding(.top, 20)
            .padding(.bottom, 30)
        }
        .scrollClipDisabled()
        .focusSection()
    }

    private func castRow(_ people: [Person]) -> some View {
        VStack(alignment: .leading, spacing: 20) {
            Text("Cast").font(.system(size: 28, weight: .semibold)).foregroundStyle(.white.opacity(0.95))
                .padding(.leading, Look.gutter + 4)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 32) {
                    ForEach(people.prefix(15)) { p in
                        CastCard(person: p) { nav.path.append(PersonRoute(id: p.id, name: p.name)) }
                    }
                }
                .padding(.horizontal, Look.gutter)
                .padding(.vertical, 24)
            }
            .scrollClipDisabled()
            .focusSection()
        }
    }

    // ---- Loading ----

    private func load() async {
        guard title == nil else { return }
        do {
            let t = try await cue.title(kind, tmdbId)
            title = t
            inList = t.inList ?? false
            thumb = t.thumb ?? ""
            reminding = t.reminding ?? false
            if kind == "tv" {
                season = t.resumeSeason ?? t.seasons?.first(where: { $0.number > 0 })?.number ?? t.seasons?.first?.number ?? 1
            }
        } catch {
            problem = error.localizedDescription
        }
    }

    // Marks episodes watched (or not), here at once and on the server.
    private func mark(_ list: [WatchEpisode], _ on: Bool) {
        let changing = list.filter { ($0.finished == true) != on }
        for e in changing {
            if let i = episodes.firstIndex(where: { $0.season == e.season && $0.episode == e.episode }) {
                episodes[i].finished = on
                episodes[i].progress = on ? 1 : nil
            }
        }
        Task {
            for e in changing {
                try? await cue.setEpisodeWatched(tmdbId, season: e.season, episode: e.episode, runtime: e.runtime, on)
            }
        }
    }

    private func markSeason(_ on: Bool) { mark(episodes, on) }

    private func loadEpisodes() async {
        guard kind == "tv", season > 0 || title?.seasons?.contains(where: { $0.number == 0 }) == true else { return }
        let list = (try? await cue.season(tmdbId, season)) ?? []
        withAnimation(.easeInOut(duration: 0.25)) { episodes = list }
    }
}

// A round button that says what it does underneath while highlighted.
@MainActor
struct RoundAction: View {
    let label: String
    let icon: String
    let on: Bool
    @Binding var caption: String
    let action: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        Button(action: action) {
            Image(systemName: icon).accessibilityLabel(label)
        }
        .buttonStyle(CircleStyle(on: on))
        .focused($focused)
        .onChange(of: focused) {
            if focused { caption = label } else if caption == label { caption = "" }
        }
        .onChange(of: label) { if focused { caption = label } }
    }
}

// An episode: its picture with the progress or a tick, its number and name,
// and its story underneath.
@MainActor
struct EpisodeCard: View {
    @EnvironmentObject var cue: Cue
    let episode: WatchEpisode
    let onPlay: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let e = episode
        VStack(alignment: .leading, spacing: 6) {
            Button(action: onPlay) {
                ZStack(alignment: .bottomLeading) {
                    Artwork(url: e.stillUrl, label: e.title)
                        .frame(width: 448, height: 252)
                        .clipped()
                    if let p = e.progress, p > 0, e.finished != true {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.25))
                            Capsule().fill(cue.accentColor).frame(width: 416 * min(p, 1))
                        }
                        .frame(height: 6)
                        .padding(.horizontal, 16).padding(.bottom, 12)
                    }
                    if e.finished == true {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 34))
                            .foregroundStyle(.white, cue.accentColor)
                            .padding(14)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                    }
                    if e.aired == false {
                        Chip(text: "COMING SOON").padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
                .frame(width: 448, height: 252)
                .background(Look.panel)
            }
            .buttonStyle(LiftStyle(scale: 1.08))
            .focused($focused)
            Text("\(e.episode). \(e.title)")
                .font(.system(size: 22, weight: .semibold)).lineLimit(1)
                .padding(.top, 16)
                .opacity(focused ? 1 : 0.8)
                .offset(y: focused ? 12 : 0)
            HStack(spacing: 12) {
                if let r = e.runtime, r > 0 { Text(runtimeText(r)).foregroundStyle(Look.dim) }
                if let o = e.overview { Text(o).foregroundStyle(Look.dim).lineLimit(2) }
            }
            .font(.system(size: 19))
            .offset(y: focused ? 12 : 0)
        }
        .frame(width: 448, alignment: .leading)
        .animation(Look.settle, value: focused)
    }
}

// Someone in the cast: their photo (or initial), name and part. Opens their page.
@MainActor
struct CastCard: View {
    let person: Person
    let onOpen: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Button(action: onOpen) {
                ZStack {
                    Color(white: 0.27)
                    Text(String(person.name.prefix(1))).font(.system(size: 64, weight: .light)).foregroundStyle(.white.opacity(0.6))
                    if let u = person.photo, !u.isEmpty {
                        Artwork(url: u, quiet: true)
                    }
                }
                .frame(width: 192, height: 232)
            }
            .buttonStyle(LiftStyle(scale: 1.08))
            .focused($focused)
            Text(person.name).font(.system(size: 22, weight: .medium)).lineLimit(1)
                .padding(.top, 14)
                .opacity(focused ? 1 : 0.8)
                .offset(y: focused ? 12 : 0)
            if let c = person.character, !c.isEmpty {
                Text(c).font(.system(size: 19)).foregroundStyle(Look.dim).lineLimit(1)
                    .offset(y: focused ? 12 : 0)
            }
        }
        .frame(width: 192, alignment: .leading)
        .animation(Look.settle, value: focused)
    }
}
