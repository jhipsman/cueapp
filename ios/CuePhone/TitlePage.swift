import SwiftUI

// A title's page, as in the web app on a phone: the picture behind the
// header, scores and facts, Play and the round buttons, a show's episodes,
// the cast, its film series and more like it. Opening it asks Cue to find
// the version Play will use, so Play starts at once (Cue.lookAhead).

@MainActor
struct TitlePage: View {
    @EnvironmentObject var cue: Cue
    let kind: String
    let id: Int
    @State private var title: WatchTitle?
    @State private var problem = ""
    @State private var inList = false
    @State private var thumb = ""
    @State private var reminding = false
    @State private var offRow = false
    @State private var collecting = false
    @State private var expanded = false
    @State private var tint: Color?

    var body: some View {
        CuePage(picture: title?.backdropUrl, tint: tint, bleed: problem.isEmpty, back: "Back") {
            if let t = title {
                hero(t)
                below(t)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }
            } else {
                Skeleton(radius: 0).frame(height: 400)
            }
        }
        .sheet(isPresented: $collecting) {
            CollectionSheet(kind: kind, id: id, name: title?.title ?? "")
                .environmentObject(cue)
        }
        .task { if title == nil { await load() } }
        .task {
            let c = await cue.colour(kind, id)
            if !Task.isCancelled { withAnimation(.easeOut(duration: 0.8)) { tint = c } }
        }
        .onChange(of: cue.playbackChanges) { _, _ in Task { await reload() } }
    }

    // ---- The top ----

    private func hero(_ t: WatchTitle) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            TitleMark(title: t.title, logo: t.logoUrl)
            facts(t)
            if let o = t.overview, !o.isEmpty {
                Text(o)
                    .font(CueType.body(15.2))
                    .lineSpacing(3)
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(expanded ? nil : 3)
                    .padding(.top, 12)
                    .onTapGesture { withAnimation(.cueSettle(0.3)) { expanded.toggle() } }
            }
            if let d = t.directors, !d.isEmpty {
                (Text(t.kind == "tv" ? "Created by " : "Directed by ").foregroundColor(Color.cueDim) + Text(d.prefix(2).joined(separator: ", ")))
                    .font(CueType.body(13.12))
                    .padding(.top, 10)
            }
            if let s = t.collection, let label = s.label, !label.isEmpty {
                IconLabel("\(s.name) · \(label)", "film")
                    .font(CueType.body(14))
                    .foregroundStyle(Color(rgb: 0xD6D7DA))
                    .padding(.top, 10)
            }
            if t.kind == "tv", let next = t.nextEpisode {
                NextUp(show: t.tmdbId, next: next).padding(.top, 12)
            }
            if let note = t.theaterNote, !note.isEmpty {
                HStack(alignment: .top, spacing: 8) {
                    CueIcon("film", size: 16).padding(.top, 2)
                    Text("\(note). What’s found now is usually a camera recording.")
                }
                .font(CueType.body(14, 600))
                .foregroundStyle(Color(rgb: 0xF5C518))
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(rgb: 0xF5C518).opacity(0.16), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .padding(.top, 12)
            }
            actions(t).padding(.top, 16)
        }
        .padding(.horizontal, 16)
        .padding(.top, ScreenSize.insets.top + 108)
        .padding(.bottom, 54)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(alignment: .top) {
            HeroPicture(source: t.backdropUrl ?? t.posterUrl, from: 0.55, to: 1, sideFade: true)
                .frame(height: (t.kind == "tv" ? 401 : 431) + ScreenSize.insets.top - 12)
        }
    }

    private func facts(_ t: WatchTitle) -> some View {
        Flow(spacing: 12, lineSpacing: 6) {
            if let v = t.ratings?.imdb, !v.isEmpty { score("IMDb", v, Color(rgb: 0xF5C518), .black) }
            if let v = t.ratings?.rottenTomatoes, !v.isEmpty { score("RT", v, Color(rgb: 0xFA320A), .white) }
            if t.ratings?.imdb?.isEmpty != false, let r = t.rating, r > 0 {
                score("TMDB", String(format: "%.1f", r), Color(rgb: 0x0D9FBF), .white)
            }
            if let y = t.year { Text(String(y)) }
            if let c = t.certification, !c.isEmpty {
                Text(c)
                    .font(CueType.body(12.8))
                    .padding(.horizontal, 6)
                    .overlay(RoundedRectangle(cornerRadius: 3).strokeBorder(Color.white.opacity(0.5)))
            }
            if t.kind == "movie", let r = t.runtime, r > 0 { Text(CueDates.length(r)) }
            if t.kind == "tv", let n = t.seasons?.count, n > 0 { Text("\(n) season\(n == 1 ? "" : "s")") }
        }
        .font(CueType.body(13.6))
        .foregroundStyle(Color(rgb: 0xD6D7DA))
        .padding(.top, 8)
    }

    private func score(_ name: String, _ value: String, _ fill: Color, _ ink: Color) -> some View {
        HStack(spacing: 5) {
            ScoreBadge(name: name, fill: fill, ink: ink)
            Text(value).font(CueType.body(13.6, 700))
        }
    }

    // Only a show with an episode to carry on from names it.
    private func started(_ t: WatchTitle) -> Bool {
        guard t.kind == "tv", let s = t.resumeSeason, let e = t.resumeEpisode else { return false }
        return s != t.seasons?.first?.number || e != 1 || resuming(t)
    }

    private func resuming(_ t: WatchTitle) -> Bool { (t.resumePosition ?? 0) > 30 }

    private func actions(_ t: WatchTitle) -> some View {
        let notOut = t.notOut ?? ""
        return Flow(spacing: 10, lineSpacing: 10) {
            if !notOut.isEmpty {
                Button { remind(t) } label: { IconLabel(reminding ? "Reminding you" : "Remind me", reminding ? "check" : "clock", size: 20) }
                    .buttonStyle(PhonePill(primary: true))
                IconLabel(notOut, "calendar")
                    .font(CueType.body(14.4))
                    .foregroundStyle(Color(rgb: 0xD6D7DA))
                    .frame(minHeight: 46)
            } else {
                Button { play(t) } label: {
                    IconLabel(resuming(t) ? "Resume" : started(t) ? "Play S\(t.resumeSeason ?? 1):E\(t.resumeEpisode ?? 1)" : "Play", "play", size: 22)
                }
                .buttonStyle(PhonePill(primary: true))
                if let c = t.collection?.continue, c.tmdbId != t.tmdbId, let words = t.collection?.continueLabel {
                    Button { cue.play(c) } label: { IconLabel(words, "play", size: 18) }
                        .buttonStyle(PhonePill())
                }
            }
            RoundIcon(icon: inList ? "check" : "plus", on: inList, line: 2.5, label: inList ? "In My List" : "Add to My List") { toggleList(t) }
            RoundIcon(icon: "layers", size: 19, label: "Add to a collection") { collecting = true }
            if (t.notOut ?? "").isEmpty {
                RoundIcon(icon: "list", size: 19, label: "Choose a version") { cue.chooseVersion = true; play(t) }
            }
            if t.theaterNote?.isEmpty == false {
                RoundIcon(icon: reminding ? "check" : "clock", on: reminding, size: 18, label: "Remind me when it streams") { remind(t) }
            }
            RoundIcon(icon: "thumbs-up", on: thumb == "up", label: "I like this") { setThumb(t, "up") }
            RoundIcon(icon: "thumbs-down", on: thumb == "down", label: "Not for me") { setThumb(t, "down") }
            if resuming(t) || started(t) {
                RoundIcon(icon: offRow ? "check" : "x", on: offRow, size: 18, label: "Remove from Continue Watching") { hide(t) }
                    .disabled(offRow)
            }
        }
    }

    // ---- Under it ----

    @ViewBuilder
    private func below(_ t: WatchTitle) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            if let g = t.genres, !g.isEmpty { fact("Genres: ", g.joined(separator: ", ")) }
            if let n = t.networks, !n.isEmpty { fact("On: ", n.joined(separator: ", ")) }
        }
        .padding(.horizontal, 16)
        VStack(alignment: .leading, spacing: 0) {
            if let people = t.people, !people.isEmpty { cast(people).padding(.top, 10) }
            if t.kind == "tv", let seasons = t.seasons, !seasons.isEmpty {
                EpisodeList(show: t, seasons: seasons).padding(.top, 30)
            }
            if let s = t.collection, !s.parts.isEmpty {
                Shelf(row: WatchRow(key: "series", title: s.name, items: s.parts)).padding(.top, 30)
            }
            if let more = t.more, !more.isEmpty {
                SectionTitle(text: "More like this").padding(.horizontal, 16).padding(.top, 28).padding(.bottom, 14)
                PosterGrid(cards: Array(more.prefix(18)))
            }
        }
    }

    private func fact(_ name: String, _ value: String) -> some View {
        (Text(name).foregroundColor(Color.cueDim) + Text(value).foregroundColor(Color(rgb: 0xD6D7DA)))
            .font(CueType.body(16))
    }

    private func cast(_ people: [Person]) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            SectionTitle(text: "Cast").padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(people) { p in
                        NavigationLink(value: PhoneRoute.person(id: p.id, name: p.name)) {
                            VStack(alignment: .leading, spacing: 2) {
                                ZStack {
                                    Color.white.opacity(0.07)
                                    Text(String(p.name.prefix(1))).font(CueType.body(32, 800)).foregroundStyle(Color.white.opacity(0.4))
                                    Art(source: p.photo, edge: 120)
                                }
                                .frame(width: 96, height: 115)
                                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                .padding(.bottom, 6)
                                Text(p.name).font(CueType.body(14.08, 700)).foregroundStyle(Color.cueText).lineLimit(2)
                                if let c = p.character, !c.isEmpty {
                                    Text(c).font(CueType.body(12.48)).foregroundStyle(Color.white.opacity(0.55)).lineLimit(2)
                                }
                            }
                            .multilineTextAlignment(.leading)
                            .frame(width: 96, alignment: .leading)
                        }
                        .buttonStyle(PressStyle())
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    // ---- Doing things ----

    private func play(_ t: WatchTitle) {
        if t.kind == "tv" {
            let s = t.resumeSeason ?? t.seasons?.first { $0.number > 0 }?.number ?? 1
            let e = t.resumeEpisode ?? 1
            cue.playing = PlayRequest(kind: "tv", tmdbId: t.tmdbId, season: s, episode: e, title: t.title, subtitle: "S\(s):E\(e)", start: -1)
        } else {
            cue.playing = PlayRequest(kind: "movie", tmdbId: t.tmdbId, season: 0, episode: 0, title: t.title, subtitle: "", start: -1)
        }
    }

    private func load() async {
        problem = ""
        do {
            let t = try await cue.title(kind, id)
            show(t)
            if t.notOut?.isEmpty != false {
                let tv = t.kind == "tv"
                cue.lookAhead(kind: t.kind, tmdbId: t.tmdbId,
                              season: tv ? (t.resumeSeason ?? t.seasons?.first { $0.number > 0 }?.number ?? 1) : 0,
                              episode: tv ? (t.resumeEpisode ?? 1) : 0)
            }
        } catch is CancellationError {
        } catch {
            problem = error.localizedDescription
        }
    }

    // After playing: the Resume button and the episodes' progress.
    private func reload() async {
        guard title != nil, let t = try? await cue.title(kind, id) else { return }
        show(t)
    }

    private func show(_ t: WatchTitle) {
        title = t
        inList = t.inList == true
        thumb = t.thumb ?? ""
        reminding = t.reminding == true
    }

    private func toggleList(_ t: WatchTitle) {
        let on = !inList
        inList = on
        Task {
            do { try await cue.setInList(t.kind, t.tmdbId, on) } catch {
                inList = !on
                cue.say("Couldn’t update My List. Try again.")
            }
        }
    }

    private func remind(_ t: WatchTitle) {
        let on = !reminding
        reminding = on
        Task { if !(await cue.setRemind(t.kind, t.tmdbId, on, session: cue.sessionID)) { reminding = !on } }
    }

    private func setThumb(_ t: WatchTitle, _ value: String) {
        let before = thumb
        thumb = thumb == value ? "" : value
        let now = thumb
        Task {
            do { try await cue.setThumb(t.kind, t.tmdbId, now) } catch {
                thumb = before
                cue.say("Couldn’t save that. Try again.")
            }
        }
    }

    private func hide(_ t: WatchTitle) {
        offRow = true
        Task {
            do { try await cue.hideFromContinue(t.kind, t.tmdbId) } catch { offRow = false }
        }
    }
}

// A line of things that wraps when it's full.
struct Flow: Layout {
    var spacing: CGFloat = 10
    var lineSpacing: CGFloat = 10

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) -> CGSize {
        let lines = arrange(proposal.width ?? .infinity, subviews)
        return CGSize(width: proposal.width ?? lines.map(\.width).max() ?? 0,
                      height: lines.map(\.height).reduce(0, +) + lineSpacing * CGFloat(max(0, lines.count - 1)))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Void) {
        var y = bounds.minY
        for line in arrange(bounds.width, subviews) {
            var x = bounds.minX
            for i in line.items {
                let size = fit(subviews[i], bounds.width)
                subviews[i].place(at: CGPoint(x: x, y: y + (line.height - size.height) / 2), proposal: ProposedViewSize(size))
                x += size.width + spacing
            }
            y += line.height + lineSpacing
        }
    }

    private struct Line { var items: [Int] = []; var width: CGFloat = 0; var height: CGFloat = 0 }

    // Something wider than the line gets the line's width, not more.
    private func fit(_ view: LayoutSubview, _ width: CGFloat) -> CGSize {
        let size = view.sizeThatFits(.unspecified)
        return size.width > width ? view.sizeThatFits(ProposedViewSize(width: width, height: nil)) : size
    }

    private func arrange(_ width: CGFloat, _ subviews: Subviews) -> [Line] {
        var lines: [Line] = [Line()]
        for i in subviews.indices {
            let size = fit(subviews[i], width)
            let last = lines[lines.count - 1]
            if !last.items.isEmpty, last.width + spacing + size.width > width + 0.5 { lines.append(Line()) }
            let n = lines.count - 1
            lines[n].width += (lines[n].items.isEmpty ? 0 : spacing) + size.width
            lines[n].height = max(lines[n].height, size.height)
            lines[n].items.append(i)
        }
        return lines
    }
}

// A show's next episode not out yet: when it's coming, and Notify me.
@MainActor
private struct NextUp: View {
    @EnvironmentObject var cue: Cue
    let show: Int
    let next: WatchEpisode
    @State private var chosen: Bool?

    var body: some View {
        let on = chosen ?? (next.notify == true)
        Flow(spacing: 10, lineSpacing: 6) {
            HStack(spacing: 8) {
                CueIcon("calendar", size: 16)
                (Text("S\(next.season):E\(next.episode)").font(CueType.body(14.4, 700)) + Text(name) + Text(" · \(next.coming ?? "Coming soon")"))
                    .lineLimit(2)
            }
            Button {
                chosen = !on
                Task {
                    if !(await cue.setEpisodeNotify(show, next.season, next.episode, !on, session: cue.sessionID)) { chosen = on }
                }
            } label: { IconLabel(on ? "We’ll tell you" : "Notify me", on ? "check" : "bell", size: 15) }
                .buttonStyle(PhonePill(primary: on, compact: true))
        }
        .font(CueType.body(14.4))
        .foregroundStyle(Color(rgb: 0xD6D7DA))
    }

    private var name: String {
        next.title.isEmpty || next.title.range(of: #"^Episode \d+$"#, options: .regularExpression) != nil ? "" : " · \(next.title)"
    }
}

// ---- Seasons and episodes ----

@MainActor
private struct EpisodeList: View {
    @EnvironmentObject var cue: Cue
    let show: WatchTitle
    let seasons: [SeasonInfo]
    @State private var season: Int?
    @State private var episodes: [WatchEpisode]?

    var body: some View {
        let chosen = season ?? show.resumeSeason ?? seasons.first?.number ?? 1
        let aired = (episodes ?? []).filter { $0.aired != false }
        let all = !aired.isEmpty && aired.allSatisfy { $0.finished == true }
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                SectionTitle(text: "Episodes", size: 20.8)
                if seasons.count == 1 { DimText(seasons[0].name) }
            }
            .padding(.horizontal, 16)
            if seasons.count > 1 {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(seasons, id: \.number) { s in
                            let on = s.number == chosen
                            Button { season = s.number } label: {
                                Text(s.name.isEmpty ? "Season \(s.number)" : s.name)
                                    .font(CueType.body(14.4))
                                    .foregroundStyle(on ? Color(rgb: 0x0B0B0C) : Color.cueText)
                                    .padding(.horizontal, 16)
                                    .frame(height: 40)
                                    .background(Capsule().fill(on ? Color(rgb: 0xF4F4F5) : .clear))
                                    .overlay(Capsule().strokeBorder(Color.white.opacity(on ? 0 : 0.2)))
                                    .contentShape(Capsule())
                            }
                            .buttonStyle(PressStyle())
                            .accessibilityAddTraits(on ? .isSelected : [])
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .scrollIndicators(.hidden)
            }
            if !aired.isEmpty {
                Button { mark(aired, !all) } label: { IconLabel(all ? "Mark season unwatched" : "Mark season watched", "check", size: 15) }
                    .buttonStyle(PhonePill(compact: true))
                    .padding(.horizontal, 16)
            }
            if let episodes {
                if episodes.isEmpty {
                    DimText("TMDB has no episodes for this season yet.").padding(.horizontal, 16)
                }
                LazyVStack(spacing: 0) {
                    ForEach(episodes) { row($0) }
                }
            } else {
                Skeleton().frame(height: 300).padding(.horizontal, 16)
            }
        }
        .task(id: chosen) {
            if episodes?.first?.season != chosen { episodes = nil }
            await load(chosen)
        }
        .onChange(of: cue.playbackChanges) { _, _ in Task { await load(chosen) } }
    }

    private func load(_ n: Int) async {
        do {
            let list = try await cue.season(show.tmdbId, n)
            if !Task.isCancelled { episodes = list }
        } catch is CancellationError {
        } catch { if episodes == nil { episodes = [] } }
    }

    private func row(_ e: WatchEpisode) -> some View {
        let aired = e.aired != false
        let done = e.finished == true
        return HStack(spacing: 12) {
            Button { play(e) } label: {
                HStack(spacing: 14) {
                    ZStack(alignment: .bottom) {
                        Color.cuePanel
                        Art(source: e.stillUrl, edge: 130)
                        if let p = e.progress, p > 0 {
                            GeometryReader { g in
                                Color.white.opacity(0.25)
                                Color.cueAccent.frame(width: g.size.width * (done ? 1 : min(1, p)))
                            }
                            .frame(height: 4)
                        }
                    }
                    .frame(width: 120, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Text(e.title).font(CueType.body(16, 700)).foregroundStyle(Color.cueText)
                            Spacer(minLength: 0)
                            Text(aired ? CueDates.length(e.runtime) : (e.coming ?? "Coming soon"))
                                .font(CueType.body(13.6))
                                .foregroundStyle(Color.cueDim)
                                .layoutPriority(1)
                        }
                        if let o = e.overview, !o.isEmpty {
                            Text(o).font(CueType.body(13.6)).foregroundStyle(Color(rgb: 0xC9CACE))
                        }
                    }
                    .lineLimit(1)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PressStyle())
            .disabled(!aired)
            .accessibilityLabel("Episode \(e.episode), \(e.title)")
            if aired {
                round("check", on: done, label: done ? "Mark episode \(e.episode) not watched" : "Mark episode \(e.episode) watched") { mark([e], !done) }
            } else {
                round("bell", on: e.notify == true, label: e.notify == true ? "Stop notifying me" : "Notify me when it’s ready to watch") { notify(e, e.notify != true) }
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 16)
        .opacity(aired ? 1 : 0.6)
        .overlay(alignment: .bottom) { Color.white.opacity(0.1).frame(height: 1).padding(.horizontal, 16) }
    }

    private func round(_ icon: String, on: Bool, label: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            CueIcon(icon, size: 16)
                .foregroundStyle(on ? Color.cueOnAccent : Color.white)
                .frame(width: 36, height: 36)
                .background(Circle().fill(on ? Color.cueAccent : .clear))
                .overlay(Circle().strokeBorder(Color.white.opacity(on ? 0 : 0.35)))
                .frame(width: 40, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PressStyle())
        .accessibilityLabel(label)
    }

    private func play(_ e: WatchEpisode) {
        cue.playing = PlayRequest(kind: "tv", tmdbId: show.tmdbId, season: e.season, episode: e.episode, title: show.title,
                                  subtitle: "S\(e.season):E\(e.episode) · \(e.title)", start: e.finished == true ? 0 : -1)
    }

    // Here at once, then on the server, one after another.
    private func mark(_ list: [WatchEpisode], _ on: Bool) {
        let changing = list.filter { ($0.finished == true) != on }
        for e in changing { set(e, on) }
        Task {
            var failed = false
            for e in changing {
                do { try await cue.setEpisodeWatched(show.tmdbId, season: e.season, episode: e.episode, runtime: e.runtime, on) }
                catch { failed = true; set(e, !on) }
            }
            if failed { cue.say("Couldn’t update that. Try again.") }
        }
    }

    private func set(_ e: WatchEpisode, _ on: Bool) {
        guard let i = episodes?.firstIndex(where: { $0.id == e.id }) else { return }
        episodes?[i].finished = on
        episodes?[i].progress = on ? 1 : 0
    }

    private func notify(_ e: WatchEpisode, _ on: Bool) {
        let change = { (v: Bool) in
            if let i = episodes?.firstIndex(where: { $0.id == e.id }) { episodes?[i].notify = v }
        }
        change(on)
        Task { if !(await cue.setEpisodeNotify(show.tmdbId, e.season, e.episode, on, session: cue.sessionID)) { change(!on) } }
    }
}

// ---- Add to a collection ----

@MainActor
struct CollectionSheet: View {
    @EnvironmentObject var cue: Cue
    @Environment(\.dismiss) private var dismiss
    let kind: String
    let id: Int
    let name: String
    @State private var list: [OwnCollection]?
    @State private var inside = Set<Int>()
    @State private var new = ""
    @State private var problem = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                HStack {
                    SectionTitle(text: "Add to a collection")
                    Spacer()
                    Button("Done") { dismiss() }.buttonStyle(PhonePill(compact: true))
                }
                DimText(name)
                if let list {
                    ForEach(list.filter { $0.view == nil }) { c in
                        let on = inside.contains(c.id)
                        Button { set(c, !on) } label: {
                            HStack(spacing: 12) {
                                CueIcon(on ? "check" : "plus", size: 18)
                                Text(c.name).font(CueType.body(16, 600))
                                Spacer()
                            }
                            .foregroundStyle(on ? Color.cueInk : Color.cueText)
                            .padding(.horizontal, 16)
                            .frame(height: 50)
                            .background(on ? Color.white : Color.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(PressStyle())
                    }
                } else if problem.isEmpty {
                    Spinner(size: 28, line: 3).frame(maxWidth: .infinity)
                }
                HStack(spacing: 10) {
                    TextField("", text: $new, prompt: Text("A new collection").foregroundColor(Color.cueDim))
                        .font(CueType.body(16))
                        .submitLabel(.done)
                        .onSubmit(create)
                        .padding(.horizontal, 14)
                        .frame(height: 46)
                        .background(Color.black.opacity(0.35), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).strokeBorder(Color.white.opacity(0.18)))
                    Button("Create", action: create)
                        .buttonStyle(PhonePill(primary: true))
                        .disabled(new.trimmingCharacters(in: .whitespaces).isEmpty)
                }
                if !problem.isEmpty {
                    Text(problem).font(CueType.body(14.4)).foregroundStyle(Color(rgb: 0xF87171))
                }
            }
            .padding(20)
        }
        .font(CueType.body(16))
        .foregroundStyle(Color.cueText)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(Color(rgb: 0x18181B))
        .presentationCornerRadius(28)
        .preferredColorScheme(.dark)
        .task { await load() }
    }

    private func load() async {
        do {
            let c: [OwnCollection] = try await cue.get("/api/watch/collections?kind=\(kind)&tmdbId=\(id)")
            list = c
            inside = Set(c.filter { $0.has == true }.map(\.id))
        } catch is CancellationError {
        } catch { problem = error.localizedDescription }
    }

    private func set(_ c: OwnCollection, _ on: Bool) {
        if on { inside.insert(c.id) } else { inside.remove(c.id) }
        Task {
            do {
                let _: Empty? = try await cue.send(on ? "PUT" : "DELETE", "/api/watch/collections/\(c.id)/titles/\(kind)/\(id)", body: nil)
                cue.homeChanges += 1
            } catch {
                if on { inside.remove(c.id) } else { inside.insert(c.id) }
                problem = error.localizedDescription
            }
        }
    }

    private func create() {
        let name = String(new.trimmingCharacters(in: .whitespaces).prefix(40))
        guard !name.isEmpty else { return }
        new = ""
        Task {
            do {
                let _: OwnCollection = try await cue.send("POST", "/api/watch/collections", body: ["name": name, "add": ["kind": kind, "tmdbId": id]])
                await load()
            } catch { problem = error.localizedDescription; new = name }
        }
    }
}

// ---- People ----

struct PersonDetails: Decodable {
    struct Award: Decodable, Hashable {
        let name: String
        let work: String?
        let year: Int?
        let won: Bool?
    }
    struct Awards: Decodable {
        let summary: String?
        let wins: [Award]?
        let nominations: [Award]?
    }
    let id: Int
    let name: String
    let photo: String?
    let biography: String?
    let born: String?
    let died: String?
    let birthplace: String?
    let knownFor: String?
    let credits: [WatchCard]?
    let roles: [WatchCard]?
    let awards: Awards?
}

@MainActor
struct PersonPage: View {
    @EnvironmentObject var cue: Cue
    let id: Int
    @State private var person: PersonDetails?
    @State private var inCue: Set<String>?
    @State private var problem = ""
    @State private var expanded = false
    @State private var allAwards = false
    @State private var view = "known"
    @State private var kind = "all"

    var body: some View {
        CuePage(back: "Back") {
            if let p = person {
                head(p)
                awards(p)
                VStack(alignment: .leading, spacing: 10) {
                    Pills(options: [("known", "Known for"), ("all", "Every role"), ("cue", inCue.map { s in "In Cue · \((p.roles ?? []).filter { s.contains("\($0.kind)-\($0.tmdbId)") }.count)" } ?? "In Cue")], value: $view)
                    Pills(options: kindPills, value: $kind)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 22)
                titles(p)
            } else if !problem.isEmpty {
                LoadProblem(message: problem) { Task { await load() } }
            } else {
                Skeleton().frame(height: 220).padding(16)
            }
        }
        .task { if person == nil { await load() } }
    }

    private func head(_ p: PersonDetails) -> some View {
        VStack(spacing: 14) {
            ZStack {
                Color.white.opacity(0.07)
                Text(String(p.name.prefix(1))).font(CueType.body(48, 800)).foregroundStyle(Color.white.opacity(0.4))
                Art(source: p.photo?.replacingOccurrences(of: "/w185/", with: "/w300/"), edge: 210)
            }
            .frame(width: 140, height: 140 * 1.4)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            PageTitle(text: p.name).multilineTextAlignment(.center)
            Text(line(p)).font(CueType.body(15)).foregroundStyle(Color.cueDim).multilineTextAlignment(.center)
            if let a = p.awards?.summary, !a.isEmpty { Text("🏆 \(a)").font(CueType.body(15, 600)) }
            if let bio = p.biography, !bio.isEmpty {
                Text(bio)
                    .font(CueType.body(15.2))
                    .lineSpacing(3)
                    .foregroundStyle(Color.white.opacity(0.86))
                    .lineLimit(expanded ? nil : 6)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .onTapGesture { withAnimation(.cueSettle(0.3)) { expanded.toggle() } }
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 16)
    }

    private func line(_ p: PersonDetails) -> String {
        let job = p.knownFor == "Acting" ? "Actor" : p.knownFor
        let end = CueDates.day(p.died) ?? Date()
        let age = CueDates.day(p.born).flatMap { Calendar.current.dateComponents([.year], from: $0, to: end).year }
        let born = CueDates.short(p.born).map { d in "Born \(d)" + (p.died == nil && age != nil ? " (\(age!))" : "") }
        return [job, born, CueDates.short(p.died).map { "Died \($0)" }, p.birthplace].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    @ViewBuilder
    private func awards(_ p: PersonDetails) -> some View {
        let all = (p.awards?.wins ?? []) + (p.awards?.nominations ?? [])
        if !all.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                SectionTitle(text: "Awards")
                ForEach(Array((allAwards ? all : Array(all.prefix(8))).enumerated()), id: \.offset) { _, a in
                    VStack(alignment: .leading, spacing: 1) {
                        Text((a.won == true ? "Won" : "Nominated") + (a.year.map { " · \($0)" } ?? ""))
                            .font(CueType.body(13, 700))
                            .foregroundStyle(a.won == true ? Color(rgb: 0xF5C518) : Color.cueDim)
                        Text(a.name).font(CueType.body(15))
                        if let w = a.work, !w.isEmpty { Text(w).font(CueType.body(13)).foregroundStyle(Color.cueDim) }
                    }
                }
                if all.count > 8 {
                    Button(allAwards ? "Fewer" : "All \(all.count)") { allAwards.toggle() }.buttonStyle(PhonePill(compact: true))
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 26)
        }
    }

    @ViewBuilder
    private func titles(_ p: PersonDetails) -> some View {
        if view == "known" {
            let list = ofKind(p.credits ?? [])
            if list.isEmpty { DimText("Nothing here to watch.").padding(.horizontal, 16) }
            PosterGrid(cards: list)
        } else {
            let roles = ofKind(p.roles ?? []).filter { view != "cue" || inCue?.contains("\($0.kind)-\($0.tmdbId)") == true }
            if roles.isEmpty {
                DimText(view == "cue" ? "None of their films or shows are in Cue yet." : "No roles listed.").padding(.horizontal, 16)
            }
            LazyVStack(alignment: .leading, spacing: 14) {
                ForEach(byYear(roles), id: \.0) { year, list in
                    SectionTitle(text: year).padding(.horizontal, 16).padding(.top, 12)
                    PosterGrid(cards: list)
                }
            }
        }
    }

    private func ofKind(_ list: [WatchCard]) -> [WatchCard] { kind == "all" ? list : list.filter { $0.kind == kind } }

    private func byYear(_ roles: [WatchCard]) -> [(String, [WatchCard])] {
        var out: [(String, [WatchCard])] = []
        for c in roles {
            let y = c.soon == true || c.year == nil ? "Coming" : String(c.year ?? 0)
            if let i = out.firstIndex(where: { $0.0 == y }) { out[i].1.append(c) } else { out.append((y, [c])) }
        }
        return out
    }

    private func load() async {
        problem = ""
        struct Keys: Decodable { let keys: [String]? }
        do { person = try await cue.get("/api/watch/person/\(id)") }
        catch is CancellationError {}
        catch { problem = error.localizedDescription }
        if let k: Keys = try? await cue.get("/api/watch/person/\(id)/in-cue") { inCue = Set(k.keys ?? []) }
    }
}
