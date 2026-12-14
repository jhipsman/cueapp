import SwiftUI

// A film's or a show's page: the artwork big, Play (or Resume) and My List,
// a show's seasons and episodes, and more like it.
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

    var body: some View {
        Group {
            if let t = title {
                ScrollView(.vertical) {
                    VStack(alignment: .leading, spacing: 50) {
                        header(t)
                        if kind == "tv", let seasons = t.seasons, !seasons.isEmpty {
                            seasonPicker(seasons)
                            episodeRow(t)
                        }
                        if let more = t.more, !more.isEmpty {
                            CardRow(title: "More Like This", items: Array(more.prefix(18))) { openCard($0, cue: cue, nav: nav) }
                        }
                    }
                    .padding(.bottom, 80)
                }
                .ignoresSafeArea(edges: [.top, .horizontal])
            } else if !problem.isEmpty {
                Text(problem)
            } else {
                ProgressView()
            }
        }
        .background(Color.cueBackground.ignoresSafeArea())
        .task { await load() }
        .task(id: season) { await loadEpisodes() }
    }

    // ---- The top ----

    private func header(_ t: WatchTitle) -> some View {
        ZStack(alignment: .bottomLeading) {
            Artwork(url: t.backdropUrl)
                .frame(maxWidth: .infinity)
                .frame(height: 900)
                .clipped()
            LinearGradient(colors: [Color.cueBackground.opacity(0.97), Color.cueBackground.opacity(0.6), .clear],
                           startPoint: .leading, endPoint: .init(x: 0.75, y: 0.5))
            LinearGradient(colors: [Color.cueBackground, .clear], startPoint: .bottom, endPoint: .init(x: 0.5, y: 0.5))
            TintGlow(kind: t.kind, tmdbId: t.tmdbId)
            VStack(alignment: .leading, spacing: 20) {
                TitleLogo(kind: t.kind, tmdbId: t.tmdbId, title: t.title, known: t.logoUrl ?? "", size: 80, maxWidth: 820, maxHeight: 260)
                ScoresLine(ratings: t.ratings)
                MetaLine(year: t.year, rating: t.rating, kind: t.kind, extra: [t.certification, runtime(t.runtime), t.genres?.prefix(3).joined(separator: ", ")]
                    .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "   "))
                if let o = t.overview {
                    Text(o).lineLimit(4).frame(maxWidth: 1100, alignment: .leading).foregroundStyle(.white.opacity(0.9))
                }
                if let d = t.directors, !d.isEmpty {
                    (Text(t.kind == "tv" ? "Created by  " : "Directed by  ").foregroundColor(.gray) + Text(d.prefix(2).joined(separator: ", ")))
                        .font(.caption)
                }
                if let note = t.notOut ?? t.theaterNote, !note.isEmpty {
                    Text(note).font(.callout.weight(.semibold)).foregroundStyle(cue.accentColor)
                }
                HStack(spacing: 30) {
                    if t.notOut?.isEmpty == false {
                        // Not out to stream yet: nothing to play, so be told when it is.
                        Button {
                            Task {
                                let on = !reminding
                                if (try? await cue.setRemind(t.kind, t.tmdbId, on)) != nil { reminding = on }
                            }
                        } label: {
                            Label(reminding ? "Reminder Set" : "Remind Me", systemImage: reminding ? "bell.fill" : "bell")
                        }
                    } else {
                        Button { play(t) } label: { Label(playLabel(t), systemImage: "play.fill") }
                    }
                    Button {
                        Task {
                            let on = !inList
                            if (try? await cue.setInList(t.kind, t.tmdbId, on)) != nil { inList = on }
                        }
                    } label: {
                        Label(inList ? "In My List" : "My List", systemImage: inList ? "checkmark" : "plus")
                    }
                    thumbButton(t, "up")
                    thumbButton(t, "down")
                }
                .padding(.top, 10)
            }
            .padding(.leading, 80)
            .padding(.bottom, 40)
        }
    }

    // Thumbs up, or down (Not for Me: it leaves Home); pressing the one that's
    // on takes it off again.
    private func thumbButton(_ t: WatchTitle, _ which: String) -> some View {
        let on = thumb == which
        let icon = which == "up" ? "hand.thumbsup" : "hand.thumbsdown"
        return Button {
            Task {
                let next = on ? "" : which
                if (try? await cue.setThumb(t.kind, t.tmdbId, next)) != nil { thumb = next }
            }
        } label: {
            Image(systemName: on ? icon + ".fill" : icon)
                .accessibilityLabel(which == "up" ? "I Like This" : "Not for Me")
        }
    }

    private func runtime(_ m: Int?) -> String? {
        guard let m, m > 0 else { return nil }
        return m >= 60 ? "\(m / 60)h \(m % 60)m" : "\(m)m"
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
            let s = t.resumeSeason ?? t.seasons?.first?.number ?? 1
            let e = t.resumeEpisode ?? 1
            cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: s, episode: e, title: t.title, subtitle: "S\(s):E\(e)", start: -1)
        } else {
            cue.playing = PlayRequest(kind: "movie", tmdbId: t.tmdbId, season: 0, episode: 0, title: t.title, subtitle: "", start: -1)
        }
    }

    // ---- Seasons and episodes ----

    private func seasonPicker(_ seasons: [SeasonInfo]) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 24) {
                ForEach(seasons, id: \.number) { s in
                    Button { season = s.number } label: {
                        Text(s.name).fontWeight(season == s.number ? .bold : .regular)
                    }
                    .tint(season == s.number ? cue.accentColor : nil)
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 20)
        }
        .scrollClipDisabled()
    }

    private func episodeRow(_ t: WatchTitle) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 44) {
                ForEach(episodes) { e in
                    VStack(alignment: .leading, spacing: 12) {
                        Button {
                            cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: e.season, episode: e.episode,
                                                      title: t.title, subtitle: "S\(e.season):E\(e.episode) · \(e.title)", start: -1)
                        } label: {
                            ZStack(alignment: .bottomLeading) {
                                Artwork(url: e.stillUrl, label: e.title)
                                    .frame(width: 440, height: 248)
                                    .clipped()
                                if let p = e.progress, p > 0, e.finished != true {
                                    GeometryReader { g in
                                        VStack {
                                            Spacer()
                                            ZStack(alignment: .leading) {
                                                Rectangle().fill(Color.white.opacity(0.25))
                                                Rectangle().fill(cue.accentColor).frame(width: g.size.width * p)
                                            }
                                            .frame(height: 6)
                                        }
                                    }
                                }
                                if e.finished == true {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.title3)
                                        .foregroundStyle(cue.accentColor)
                                        .padding(12)
                                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                                }
                            }
                        }
                        .buttonStyle(.card)
                        Text("\(e.episode). \(e.title)").font(.callout.weight(.semibold)).lineLimit(1)
                        if let o = e.overview {
                            Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    .frame(width: 440, alignment: .leading)
                }
            }
            .padding(.horizontal, 80)
            .padding(.vertical, 30)
        }
        .scrollClipDisabled()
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

    private func loadEpisodes() async {
        guard kind == "tv", season > 0 || title?.seasons?.contains(where: { $0.number == 0 }) == true else { return }
        episodes = (try? await cue.season(tmdbId, season)) ?? []
    }
}
