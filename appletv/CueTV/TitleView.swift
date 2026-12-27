import SwiftUI

// A film's or a show's page, as on Fire TV: its picture across the top
// right fading into the page, the title big, its facts and story, the white
// Play pill with round buttons beside it (My List, thumbs), then a show's
// seasons and episodes, the cast, and more like it.
@MainActor
struct TitleView: View {
    @EnvironmentObject var cue: Cue
    let kind: String
    let tmdbId: Int
    @State private var title: WatchTitle?
    @State private var problem = ""
    @State private var retry = 0
    @State private var loadedRevision: Int?
    @FocusState private var primaryFocused: Bool
    // A fresh selection also distinguishes retry and A → B → A from an old load.
    private struct SeasonSelection: Equatable {
        let number: Int
        let sessionID: UUID
        let id = UUID()
    }
    @State private var season: SeasonSelection?
    @State private var episodes: [WatchEpisode] = []
    @State private var episodeProblem = ""
    @State private var savingEpisodes = false
    @State private var inList = false
    @State private var thumb = ""
    @State private var reminding = false
    @State private var updatingReminder = false
    @State private var nextNotify = false
    @State private var caption = ""
    // Add to a Collection: its sheet open.
    @State private var collecting = false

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
                                if let season {
                                    // Keep Cast and More Like This stationary while
                                    // the new season replaces the old one.
                                    Group {
                                        if !episodeProblem.isEmpty {
                                            HStack(spacing: 24) {
                                                Text(episodeProblem).foregroundStyle(Look.dim).lineLimit(3)
                                                Button("Try Again") { selectSeason(season.number) }
                                                    .buttonStyle(PillStyle())
                                                    .accessibilityIdentifier("title.retryEpisodes")
                                            }
                                            .padding(.leading, Look.gutter)
                                        } else if episodes.isEmpty {
                                            LoadingMark(size: 54).padding(.leading, Look.gutter)
                                        } else {
                                            episodeRow(t, selection: season)
                                        }
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .frame(height: EpisodeCard.height + 50)
                                }
                            }
                        }
                        if let people = t.people, !people.isEmpty {
                            castRow(people)
                        }
                        if let series = t.collection, series.parts.count > 1 {
                            CardRow(title: series.name, items: series.parts)
                        }
                        if let more = t.more, !more.isEmpty {
                            CardRow(title: "More Like This", items: Array(more.prefix(18)))
                        }
                    }
                    .padding(.bottom, 120)
                }
                .scrollClipDisabled()
                .transition(.opacity)
            } else if !problem.isEmpty {
                VStack(spacing: 28) {
                    Text(problem).foregroundStyle(Look.dim)
                    Button("Try Again") { retry += 1 }.buttonStyle(PillStyle(primary: true))
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                LoadingMark().frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .background(Look.background.ignoresSafeArea())
        .animation(.easeInOut(duration: 0.3), value: title == nil)
        .onAppear { CueTrace.note(.titleOpen) }
        .onChange(of: title != nil) { _, available in
            if available { primaryFocused = true }
        }
        .task(id: [cue.playbackChanges, retry]) { await load() }
        .task(id: season) { if let season { await loadEpisodes(season) } }
    }

    // ---- The top ----

    private func header(_ t: WatchTitle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Spacer().frame(height: 300)
            TitleLogo(kind: t.kind, tmdbId: t.tmdbId, title: t.title, known: t.logoUrl ?? "", size: 96, maxWidth: 760, maxHeight: 220)
                .traceFrame(.titleLogo)
            FactsLine(rating: t.rating, parts: [t.year.map(String.init) ?? "", t.certification ?? "", runtimeText(t.runtime),
                                                t.genres?.prefix(2).joined(separator: ", ") ?? ""])
                .traceFrame(.titleFacts)
                .padding(.top, 28)
            ScoresLine(ratings: t.ratings).padding(.top, 14)
            if let o = t.overview, !o.isEmpty {
                Text(o).font(.system(size: 24)).foregroundStyle(.white.opacity(0.85))
                    .lineLimit(3).lineSpacing(8).traceFrame(.titleText)
                    .frame(width: 1100, alignment: .leading)
                    .padding(.top, 20)
            }
            if let n = t.nextEpisode {
                // A show's next episode not out yet: when it's coming.
                Text(nextLine(n)).font(.system(size: 22, weight: .semibold)).foregroundStyle(cue.accentColor)
                    .lineLimit(1).padding(.top, 16)
            }
            if let note = t.notOut ?? t.theaterNote, !note.isEmpty {
                Text(note).font(.system(size: 22, weight: .semibold)).foregroundStyle(Color(red: 0.96, green: 0.77, blue: 0.09))
                    .padding(.top, 16)
            }
            if let series = t.collection, let label = series.label {
                // In a film series: which part, and how many were seen.
                Text(label).font(.system(size: 22, weight: .semibold)).foregroundStyle(cue.accentColor)
                    .lineLimit(1).padding(.top, 16)
            }
            if let d = t.directors, !d.isEmpty {
                (Text(t.kind == "tv" ? "Created by  " : "Directed by  ").foregroundColor(Look.dim) + Text(d.prefix(2).joined(separator: ", ")))
                    .font(.system(size: 20))
                    .padding(.top, 16)
            }
            HStack(spacing: 24) {
                if t.notOut?.isEmpty == false {
                    // Not out to stream yet: nothing to play, so be told when it is.
                    Button { changeReminder(t, on: !reminding) } label: {
                        Label(reminding ? "Reminding You" : "Remind Me", systemImage: reminding ? "bell.fill" : "bell")
                    }
                    .buttonStyle(PillStyle(primary: true))
                    .focused($primaryFocused)
                } else {
                    Button { play(t) } label: { Label(playLabel(t), systemImage: "play.fill") }
                        .buttonStyle(PillStyle(primary: true))
                        .focused($primaryFocused)
                        .accessibilityIdentifier("title.play")
                    if let series = t.collection, let next = series.continue, next.tmdbId != t.tmdbId, let words = series.continueLabel {
                        // The film to watch next in the series, when it isn't this one.
                        Button {
                            cue.playing = PlayRequest(kind: "movie", tmdbId: next.tmdbId, season: 0, episode: 0, title: next.title, subtitle: "", start: -1)
                        } label: { Label(words, systemImage: "play") }
                            .buttonStyle(PillStyle())
                            .accessibilityIdentifier("title.seriesContinue")
                    }
                    if reminding {
                        Button { changeReminder(t, on: false) } label: {
                            Label("Dismiss Reminder", systemImage: "bell.slash")
                        }
                        .buttonStyle(PillStyle())
                        .accessibilityIdentifier("title.dismissReminder")
                    }
                }
                round(inList ? "In My List" : "Add to My List", inList ? "checkmark" : "plus", on: inList) {
                    Task {
                        let on = !inList
                        if (try? await cue.setInList(t.kind, t.tmdbId, on)) != nil { inList = on }
                    }
                }
                round("Add to a collection", "square.stack", on: false) { collecting = true }
                    .sheet(isPresented: $collecting) {
                        CollectionPicker(kind: t.kind, tmdbId: t.tmdbId, title: t.title).environmentObject(cue)
                    }
                // Every version found, to pick the one to play.
                if (t.notOut ?? "").isEmpty {
                    round("Choose a version", "list.bullet", on: false) { cue.chooseVersion = true; play(t) }
                }
                if let n = t.nextEpisode {
                    // Notify Me: told once the next episode can be watched here.
                    round(nextNotify ? "We’ll tell you when S\(n.season):E\(n.episode) is ready to watch" : "Notify me when S\(n.season):E\(n.episode) is ready to watch",
                          nextNotify ? "bell.fill" : "bell", on: nextNotify) {
                        let on = !nextNotify
                        Task { [session = cue.sessionID] in
                            if await cue.setEpisodeNotify(t.tmdbId, n.season, n.episode, on, session: session) { nextNotify = on }
                        }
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

    private func nextLine(_ n: WatchEpisode) -> String {
        var line = "Next: S\(n.season):E\(n.episode)"
        if !n.title.isEmpty, n.title.range(of: #"^Episode \d+$"#, options: .regularExpression) == nil { line += " · \(n.title)" }
        return line + " · " + (n.coming ?? "Coming soon")
    }

    // Notify Me on an episode not out yet: here at once, undone if Cue says no.
    private func toggleNotify(_ t: WatchTitle, _ e: WatchEpisode) {
        let on = e.notify != true
        func set(_ v: Bool) {
            if let i = episodes.firstIndex(where: { $0.id == e.id }) { episodes[i].notify = v }
        }
        set(on)
        Task { [session = cue.sessionID] in
            if !(await cue.setEpisodeNotify(t.tmdbId, e.season, e.episode, on, session: session)) { set(!on) }
        }
    }

    private func changeReminder(_ t: WatchTitle, on: Bool) {
        guard !updatingReminder else { return }
        updatingReminder = true
        Task { [session = cue.sessionID] in
            defer { updatingReminder = false }
            if await cue.setRemind(t.kind, t.tmdbId, on, session: session), session == cue.sessionID {
                reminding = on
                if !on { primaryFocused = true }
            }
        }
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
                    Button(s.name.isEmpty ? "Season \(s.number)" : s.name) { selectSeason(s.number) }
                        .buttonStyle(ChoiceStyle(selected: season?.number == s.number, accent: cue.accentColor))
                        .accessibilityIdentifier("title.season.\(s.number)")
                        .accessibilityAddTraits(season?.number == s.number ? .isSelected : [])
                }
                // The whole season watched (or not) at once.
                let aired = episodes.filter { $0.aired != false }
                if let season, !aired.isEmpty {
                    let all = aired.allSatisfy { $0.finished == true }
                    Button(all ? "Mark Season Unwatched" : "Mark Season Watched") { mark(aired, !all, for: season) }
                        .disabled(savingEpisodes)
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

    private func episodeRow(_ t: WatchTitle, selection: SeasonSelection) -> some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(alignment: .top, spacing: 32) {
                ForEach(episodes) { e in
                    EpisodeCard(episode: e) {
                        guard current(selection), e.season == selection.number else { return }
                        if e.aired == false { toggleNotify(t, e); return }
                        cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: e.season, episode: e.episode,
                                                  title: t.title, subtitle: "S\(e.season):E\(e.episode) · \(e.title)", start: -1)
                    }
                    .contextMenu {
                        Button(e.finished == true ? "Mark as Not Watched" : "Mark as Watched") {
                            mark([e], e.finished != true, for: selection)
                        }
                        .disabled(savingEpisodes || e.aired == false)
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
                        CastCard(person: p)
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
        // Up Next may have advanced beyond the episode originally opened.
        // Keep the current row and its focus while refreshing the resume button.
        let revision = cue.playbackChanges
        guard loadedRevision != revision else { return }
        problem = ""
        let session = cue.sessionID
        do {
            let t = try await cue.title(kind, tmdbId)
            guard !Task.isCancelled, cue.stage == .ready, cue.sessionID == session,
                  revision == cue.playbackChanges else { return }
            if title == nil { CueTrace.note(.titleReady) }
            title = t
            loadedRevision = revision
            inList = t.inList ?? false
            thumb = t.thumb ?? ""
            reminding = t.reminding ?? false
            nextNotify = t.nextEpisode?.notify ?? false
            if t.notOut == nil {
                // What Play will start, made ready on the server now.
                if kind == "tv" {
                    let s = t.resumeSeason ?? t.seasons?.first(where: { $0.number > 0 })?.number ?? 1
                    cue.lookAhead(kind: "tv", tmdbId: tmdbId, season: s, episode: t.resumeEpisode ?? 1)
                } else {
                    cue.lookAhead(kind: "movie", tmdbId: tmdbId, season: 0, episode: 0)
                }
            }
            if kind == "tv" {
                if let season, t.seasons?.contains(where: { $0.number == season.number }) == true {
                    self.season = SeasonSelection(number: season.number, sessionID: session)
                } else {
                    selectSeason(t.resumeSeason ?? t.seasons?.first(where: { $0.number > 0 })?.number ?? t.seasons?.first?.number ?? 1)
                }
            }
        } catch {
            guard !Task.isCancelled, cue.stage == .ready, cue.sessionID == session else { return }
            if title == nil { CueTrace.note(.titleError); problem = error.localizedDescription }
            else { cue.say("Couldn’t refresh the resume position.") }
        }
    }

    private func selectSeason(_ number: Int) {
        guard season?.number != number || !episodeProblem.isEmpty else { return }
        // Remove the previous season's actions before the new task starts.
        episodes = []
        episodeProblem = ""
        season = SeasonSelection(number: number, sessionID: cue.sessionID)
    }

    private func current(_ selection: SeasonSelection) -> Bool {
        !Task.isCancelled && cue.stage == .ready && cue.sessionID == selection.sessionID && season == selection
    }

    private func loadEpisodes(_ selection: SeasonSelection) async {
        guard current(selection) else { return }
        episodeProblem = ""
        do {
            let list = try await cue.season(tmdbId, selection.number)
            guard current(selection) else { return }
            episodes = list.filter { $0.season == selection.number }
            if episodes.isEmpty { episodeProblem = "No episodes available for this season." }
        } catch {
            guard current(selection) else { return }
            episodeProblem = error.localizedDescription
        }
    }

    // Show only confirmed changes, including when part of a season update fails.
    private func mark(_ list: [WatchEpisode], _ on: Bool, for selection: SeasonSelection) {
        guard current(selection), !savingEpisodes else { return }
        let changing = list.filter { $0.season == selection.number && $0.aired != false && ($0.finished == true) != on }
        guard !changing.isEmpty else { return }
        savingEpisodes = true
        Task {
            defer { savingEpisodes = false }
            for e in changing {
                guard current(selection) else { return }
                do {
                    try await cue.setEpisodeWatched(tmdbId, season: e.season, episode: e.episode, runtime: e.runtime, on)
                } catch {
                    if current(selection) { cue.say("Couldn’t save the change to episode \(e.episode).") }
                    return
                }
                guard current(selection), let i = episodes.firstIndex(where: { $0.id == e.id }) else { return }
                episodes[i].finished = on
                episodes[i].progress = on ? 1 : nil
            }
        }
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
    static let height: CGFloat = 360
    @EnvironmentObject var cue: Cue
    @Environment(\.accessibilityReduceMotion) private var still
    let episode: WatchEpisode
    let onPlay: () -> Void
    @FocusState private var focused: Bool

    var body: some View {
        let e = episode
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
                    // Not out yet: dimmed, with its day, and a bell once Notify Me is on.
                    Color.black.opacity(0.5)
                    Chip(text: (e.coming ?? "Coming soon").uppercased()).padding(14).frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    Image(systemName: e.notify == true ? "bell.circle.fill" : "bell.circle")
                        .font(.system(size: 34))
                        .foregroundStyle(e.notify == true ? Color.black : Color.white, e.notify == true ? cue.accentColor : Color.black.opacity(0.4))
                        .padding(14)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                }
            }
            .frame(width: 448, height: 252)
            .background(Look.panel)
        }
        .buttonStyle(CaptionedCardStyle(scale: 1.08, caption: caption))
        .accessibilityIdentifier("episode.\(e.season).\(e.episode)")
        .accessibilityLabel(Text("Season \(e.season), episode \(e.episode), \(e.title)"))
        .accessibilityValue(e.aired == false ? (e.coming ?? "Coming soon") + (e.notify == true ? ", notifying you" : "") : e.finished == true ? "Watched" : "")
        .accessibilityHint(e.aired == false ? (e.notify == true ? "Stops the notification" : "Notifies you when it's ready to watch") : "")
        .focused($focused)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("\(episode.episode). \(episode.title)")
                .font(.system(size: 22, weight: .semibold)).foregroundStyle(.white).lineLimit(1)
                .opacity(focused ? 1 : 0.8)
            if episode.aired == false {
                // Highlighted, it says what Select does.
                Text(focused ? (episode.notify == true ? "We’ll tell you when it’s ready · Select to stop" : "Select: notify me when it’s ready")
                     : episode.notify == true ? "We’ll tell you when it’s ready" : (episode.coming ?? "Coming soon"))
                    .foregroundStyle(cue.accentColor).font(.system(size: 19, weight: .semibold)).lineLimit(1)
            } else {
                HStack(spacing: 12) {
                    if let r = episode.runtime, r > 0 { Text(runtimeText(r)).lineLimit(1).fixedSize() }
                    if let o = episode.overview { Text(o).lineLimit(2) }
                }
                .foregroundStyle(Look.dim)
                .font(.system(size: 19))
            }
        }
        .padding(.top, 20)
        .offset(y: focused && !still ? 10 : 0)
        .frame(width: 448, height: Self.height - 252, alignment: .topLeading)
        .animation(still ? nil : Look.settle, value: focused)
    }
}

// One link owns both the face and the caption. Back returns to this actor.
@MainActor
struct CastCard: View {
    @Environment(\.accessibilityReduceMotion) private var still
    let person: Person
    @FocusState private var focused: Bool

    var body: some View {
        NavigationLink(value: PersonRoute(id: person.id, name: person.name)) {
            ZStack {
                Color(white: 0.27)
                Text(String(person.name.prefix(1))).font(.system(size: 64, weight: .light)).foregroundStyle(.white.opacity(0.6))
                if let u = person.photo, !u.isEmpty { Artwork(url: u, quiet: true) }
            }
            .frame(width: 192, height: 232)
        }
        .buttonStyle(CaptionedCardStyle(scale: 1.08, caption: caption))
        .accessibilityIdentifier("title.cast")
        .accessibilityLabel(Text(person.name))
        .accessibilityValue(person.character ?? "")
        .focused($focused)
    }

    private var caption: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(person.name).font(.system(size: 22, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                .opacity(focused ? 1 : 0.8)
            if let c = person.character, !c.isEmpty {
                Text(c).font(.system(size: 19)).foregroundStyle(Look.dim).lineLimit(1)
            }
        }
        .padding(.top, 18)
        .offset(y: focused && !still ? 10 : 0)
        .frame(width: 192, height: 84, alignment: .topLeading)
        .animation(still ? nil : Look.settle, value: focused)
    }
}
