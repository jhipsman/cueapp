import Foundation

// What Cue sends, as in Watch's own pages (web/src/api.ts).

// A profile's colours, chosen in Watch's Settings (Colors): its accent,
// how much it glows (off, soft or strong) and the background behind every
// page (graphite, midnight, black, slate or tinted).
struct Theme: Decodable {
    let accent: String?
    let background: String?
    let glow: String?
}

struct Profile: Decodable, Identifiable {
    let id: Int
    let name: String
    let avatar: String
    let hasPin: Bool
    let theme: Theme?
}

struct Profiles: Decodable {
    let profiles: [Profile]
    let active: Int?
    let liveTV: Bool?
}

struct Programme: Decodable, Hashable {
    let title: String
    let desc: String?
    let start: String
    let stop: String
    // Read once, when the guide arrives: the guide asks for these many
    // times a draw, and reading a date from text is slow.
    let startDate: Date?
    let stopDate: Date?

    private enum CodingKeys: String, CodingKey { case title, desc, start, stop }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        title = try c.decode(String.self, forKey: .title)
        desc = try c.decodeIfPresent(String.self, forKey: .desc)
        start = try c.decode(String.self, forKey: .start)
        stop = try c.decode(String.self, forKey: .stop)
        startDate = Programme.date(start)
        stopDate = Programme.date(stop)
    }

    // How far through it is, 0 to 1.
    func progress(at now: Date = Date()) -> Double {
        guard let a = startDate, let b = stopDate, b > a else { return 0 }
        return min(1, max(0, now.timeIntervalSince(a) / b.timeIntervalSince(a)))
    }

    var times: String {
        guard let a = startDate, let b = stopDate else { return "" }
        return "\(Programme.clock.string(from: a)) – \(Programme.clock.string(from: b))"
    }

    // Recheck at Select time, even if the guide hasn't redrawn since a
    // programme boundary. Only the current programme opens a live stream.
    func playbackNotice(at now: Date) -> String? {
        guard let startDate, let stopDate, startDate < stopDate else { return "Airtime unavailable." }
        if now >= stopDate { return "\(title) ended at \(Programme.clock.string(from: stopDate))." }
        if now < startDate { return "\(title) starts at \(Programme.clock.string(from: startDate))." }
        return nil
    }

    // A single guide can contain thousands of timestamps. These immutable
    // strategies are also safe to share with the background reply decoder.
    private static let plain = Date.ISO8601FormatStyle()
    private static let fractional = Date.ISO8601FormatStyle(includingFractionalSeconds: true)
    static let clock: DateFormatter = {
        let f = DateFormatter()
        f.timeStyle = .short
        f.dateStyle = .none
        return f
    }()

    static func date(_ s: String) -> Date? { (try? plain.parse(s)) ?? (try? fractional.parse(s)) }
}

struct Channel: Decodable, Identifiable, Hashable {
    let id: String
    let num: Int
    let name: String
    let category: String
    let logo: String?
    var favorite: Bool
    let now: Programme?
    let next: Programme?
    // Hidden by this profile (it waits under Hidden), and its place in Favorites (0: not set).
    var hidden: Bool? = nil
    var favPos: Int? = nil
    // From Cue's channel catalog: where it's from, what it shows, its
    // language, a copy of another channel, a heading in the provider's
    // list, and its place in the usual order (0: the big networks).
    var country: String? = nil
    var topic: String? = nil
    var language: String? = nil
    var copyOf: String? = nil
    var divider: Bool? = nil
    var rank: Double? = nil
}

// One of a profile's own channel lists, in its own order.
struct ChannelGroup: Decodable, Hashable {
    let id: Int
    let name: String
    let items: [String]?
}

struct Category: Decodable, Hashable {
    let id: String
    let name: String
}

struct LiveChannels: Decodable {
    let configured: Bool
    let categories: [Category]?
    let channels: [Channel]?
    let guideLoading: Bool?
    struct Country: Decodable, Hashable { let code: String; let name: String }
    struct Topic: Decodable, Hashable { let key: String; let name: String }
    struct Language: Decodable, Hashable { let name: String }
    var countries: [Country]? = nil
    var homeCountry: String? = nil
    var topics: [Topic]? = nil
    var languages: [Language]? = nil
    var lists: [ChannelGroup]? = nil

    var onNow: [Channel] {
        let visible = (channels ?? []).filter { $0.hidden != true && $0.now != nil }
        let favorites = visible.filter(\.favorite).sorted {
            let a = $0.favPos ?? 0, b = $1.favPos ?? 0
            return (a > 0 ? a : Int.max) < (b > 0 ? b : Int.max)
        }
        return Array((favorites.isEmpty ? visible : favorites).prefix(20))
    }
}

struct LiveGuide: Decodable {
    let programmes: [String: [Programme]]
    let guideLoading: Bool?
}

struct LivePlay: Decodable {
    let id: String
    let name: String
    let url: String      // through Cue
    let direct: String?  // the provider's own HLS address
}

// ---- Movies and shows ----

struct WatchCard: Decodable, Hashable, Identifiable {
    let kind: String // "movie" or "tv"
    let tmdbId: Int
    let title: String
    let year: Int?
    let overview: String?
    let posterUrl: String?
    let backdropUrl: String?
    let rating: Double?
    let progress: Double? // 0 to 1, on Continue Watching
    let season: Int?
    let episode: Int?
    let episodeTitle: String?
    let isNew: Bool?
    let logoUrl: String? // the Home banner only ("" when there is none)
    let soon: Bool?      // not out anywhere yet (Coming soon)
    let quiet: Bool?     // never promote automatically, even on the screensaver
    let outDate: String? // on Coming soon: the day it streams ("2026-03-04"), when known
    // Continue Watching: a film Cue reminded you to finish, and what's left ("48 min left").
    var finishNudge: String? = nil
    var part: Int? = nil       // in a film series' films: its place in the series
    var watched: Bool? = nil   // in a film series' films: seen already
    var inTheaters: Bool? = nil // showing in theaters only
    var outNow: Bool? = nil     // on Out now: one this profile asked about
    var top10: Bool? = nil      // in a Top 10 today
    var reminding: Bool? = nil  // this profile asked to be told when it's out
    var notReady: Bool? = nil   // checked, and no version of it plays yet

    enum CodingKeys: String, CodingKey {
        case kind, tmdbId, title, year, overview, posterUrl, backdropUrl, rating, progress, season, episode, episodeTitle, logoUrl
        case soon, outDate, quiet, finishNudge, part, watched, inTheaters, outNow, top10, reminding, notReady
        case isNew = "new"
    }

    var id: String { "\(kind)-\(tmdbId)-\(season ?? 0)-\(episode ?? 0)" }
    // A title being watched: playing it carries on.
    var resumes: Bool { progress != nil || episode != nil }
    var canFeature: Bool { quiet != true && soon != true && backdropUrl?.isEmpty == false }
    var episodeLine: String {
        guard let s = season, let e = episode else { return "" }
        return "S\(s):E\(e)" + (episodeTitle.map { " · \($0)" } ?? "")
    }
}

struct WatchRow: Decodable, Identifiable, Equatable {
    let key: String
    let title: String
    let items: [WatchCard]
    var id: String { key }

    var wide: Bool { key == "continue" || key == "new-episodes" }
}

// What a search finds: its rows, and the spelling that found them when the
// search as typed found nothing.
struct SearchAnswer: Decodable {
    let didYouMean: String?
    let sections: [WatchRow]
}

// A movie can appear in several rows, sometimes with different progress
// or artwork. A title ID by itself can't restore the poster that was opened.
struct ShelfPosition: Equatable {
    let row: String
    let item: String

    static let windowSize = 25

    static func window(around index: Int, count: Int) -> Range<Int> {
        let size = min(count, windowSize)
        let start = min(max(0, index - size / 2), count - size)
        return start..<(start + size)
    }

    func card(in rows: [WatchRow]) -> WatchCard? {
        rows.first { $0.id == row }?.items.first { $0.id == item }
    }

    // Keep the same poster as the catalog fills in. On removal prefer the
    // next card in that slot, then the previous one. Only change shelves
    // if the entire row disappeared.
    func retained(from old: [WatchRow], in rows: [WatchRow]) -> Self? {
        guard !rows.isEmpty else { return nil }
        if card(in: rows) != nil { return self }
        guard let y = old.firstIndex(where: { $0.id == row }) else { return nil }
        let next = rows.first { $0.id == row } ?? rows[min(y, rows.count - 1)]
        guard !next.items.isEmpty else { return nil }
        let x = old[y].items.firstIndex { $0.id == item } ?? 0
        return Self(row: next.id, item: next.items[min(x, next.items.count - 1)].id)
    }
}

// Keep a single identifier per visible catalog row (never a view,
// focus object or image) even when a preview replaces the page.
struct ShelfHistory {
    private(set) var selection: ShelfPosition?
    private(set) var remembered: [String: String] = [:]

    mutating func select(_ position: ShelfPosition?) {
        selection = position
        if let position { remembered[position.row] = position.item }
    }

    mutating func update(from old: [WatchRow], to rows: [WatchRow]) {
        let next = selection?.retained(from: old, in: rows)
        remembered = remembered.filter { key, value in
            ShelfPosition(row: key, item: value).card(in: rows) != nil
        }
        select(next)
    }
}

// A service's Top 10 today: films and shows mixed, and each alone.
struct TopList: Decodable, Identifiable {
    let key: String
    let name: String
    let logo: String?
    let items: [WatchCard]
    let movies: [WatchCard]?
    let shows: [WatchCard]?
    var id: String { key }
}

struct WatchHome: Decodable {
    let hero: WatchCard?
    let rows: [WatchRow]
    let partial: Bool?
    var top10: [TopList]? = nil // what's most watched on each service now

    // Each snapshot replaces the previous one. Keep IDs stable within a
    // strip, and allow the same movie to appear on different shelves.
    func visibleRows(only: String?, showReleases: Bool = true) -> [WatchRow] {
        var keys = Set<String>()
        return rows.compactMap { row in
            guard showReleases || row.key != "out-now" else { return nil }
            var seen = Set<String>()
            let items = row.items.filter { (only == nil || $0.kind == only) && seen.insert($0.id).inserted }
            guard !items.isEmpty, keys.insert(row.key).inserted else { return nil }
            return WatchRow(key: row.key, title: row.title, items: items)
        }
    }

    // Apply an acknowledged dismissal immediately, even if the subsequent
    // catalog refresh is slow. A title can still belong to several shelves.
    func dismissingRelease(_ kind: String, _ id: Int) -> WatchHome {
        let remaining = rows.compactMap { row -> WatchRow? in
            guard row.key == "out-now" else { return row }
            let kept = row.items.filter { $0.kind != kind || $0.tmdbId != id }
            return kept.isEmpty ? nil : WatchRow(key: row.key, title: row.title, items: kept)
        }
        return WatchHome(hero: hero, rows: remaining, partial: partial, top10: top10)
    }

    func featured(only: String?, in visible: [WatchRow]) -> WatchCard? {
        if let hero, hero.canFeature, only == nil || hero.kind == only { return hero }
        return visible.lazy.flatMap(\.items).first { $0.canFeature && !$0.resumes }
    }
}

struct SaverSlide: Identifiable, Equatable {
    let card: WatchCard
    let line: String
    let detail: String
    var id: String { "\(card.kind)-\(card.tmdbId)" }
}

// Yours (where you stopped, new episodes, your list) and ones you haven't
// watched (trending, the rest of Home), taken in turn, a new one first;
// the new ones shuffled each time. Twenty at most.
func saverSlides(_ home: WatchHome, showReleases: Bool) -> [SaverSlide] {
    let rows = home.visibleRows(only: nil, showReleases: showReleases)
    var mine: [SaverSlide] = []
    var fresh: [SaverSlide] = []
    var seen = Set<String>()
    func add(_ to: inout [SaverSlide], _ c: WatchCard, _ line: String, _ detail: String) {
        guard c.canFeature, seen.insert("\(c.kind)-\(c.tmdbId)").inserted else { return }
        to.append(SaverSlide(card: c, line: line, detail: detail))
    }
    func kindYear(_ c: WatchCard) -> String {
        [c.year.map(String.init), c.kind == "tv" ? "Series" : "Movie"].compactMap { $0 }.joined(separator: " · ")
    }
    let yours: Set<String> = ["continue", "new-episodes", "my-list"]
    for r in rows where yours.contains(r.key) {
        for c in r.items.prefix(8) {
            switch r.key {
            case "new-episodes": add(&mine, c, "New episode", c.episodeLine)
            case "continue" where c.progress == nil && c.episode == nil:
                // The next film in a series ("Up next · Part 3 of 5").
                add(&mine, c, "Next in the series", c.episodeTitle ?? "")
            case "continue":
                let percent = Int(min(1, max(0, c.progress ?? 0)) * 100)
                add(&mine, c, "You stopped here", c.episodeLine.isEmpty ? "\(percent)% watched" : c.episodeLine)
            default: add(&mine, c, "On your list", kindYear(c))
            }
        }
    }
    for r in rows where !yours.contains(r.key) {
        for c in r.items.prefix(10) {
            add(&fresh, c, r.key.hasPrefix("trending") ? "Trending this week" : r.title, kindYear(c))
        }
    }
    fresh.shuffle()
    var out: [SaverSlide] = []
    var i = 0
    while out.count < 20 && (i < fresh.count || i < mine.count) {
        if i < fresh.count { out.append(fresh[i]) }
        if i < mine.count && out.count < 20 { out.append(mine[i]) }
        i += 1
    }
    return out
}

struct SeasonInfo: Decodable, Hashable {
    let number: Int
    let name: String
    let episodes: Int
}

struct WatchTitle: Decodable {
    let kind: String
    let tmdbId: Int
    let title: String
    let year: Int?
    let overview: String?
    let posterUrl: String?
    let backdropUrl: String?
    let rating: Double?
    let tagline: String?
    let runtime: Int?
    let genres: [String]?
    let certification: String?
    let seasons: [SeasonInfo]?
    let inList: Bool?
    let resumeSeason: Int?
    let resumeEpisode: Int?
    let resumePosition: Double?
    let more: [WatchCard]?
    let logoUrl: String?
    let directors: [String]?
    let ratings: Ratings?
    let thumb: String?       // this profile's: "up", "down" or none
    let notOut: String?      // not out to stream yet: when it's coming (no Play then)
    let theaterNote: String? // in theaters now (it still plays)
    let reminding: Bool?     // this profile asked to be told when it's out
    let people: [Person]?    // the cast, with photos
    let nextEpisode: WatchEpisode? // a show's next episode not out yet: when, and Notify Me
    let collection: FilmSeries?    // the film series it's in
    var networks: [String]? = nil  // the services or channels it's on
}

// A film's series: its films in order, where this one sits and how far the
// profile is through it ("Part 2 of 5 · 3 watched"), and the film to watch
// next with its button's words ("Continue with Part 3").
struct FilmSeries: Decodable {
    let id: Int
    let name: String
    let parts: [WatchCard]
    let label: String?
    let watched: Int?
    let `continue`: WatchCard?
    let continueLabel: String?
}

struct Person: Decodable, Hashable, Identifiable {
    let id: Int
    let name: String
    let character: String?
    let photo: String?
}

// Top 10: the list for the choices made.
struct TopPage: Decodable {
    struct Service: Decodable, Identifiable, Hashable {
        let key: String
        let name: String
        let logo: String?
        var id: String { key }
    }
    let title: String
    let items: [WatchCard]
    var services: [Service]? = nil
    var genres: [String]? = nil
    var countries: [String: String]? = nil
}

// Ask Cue's answer: what it says, a heading over the titles it picked, and
// a title to open when asked for one by name.
struct AskAnswer: Decodable {
    struct Target: Decodable { let kind: String; let tmdbId: Int }
    let reply: String
    let heading: String?
    let cards: [WatchCard]
    let play: Target?
    let open: Target?
}

// Scores from IMDb, Rotten Tomatoes and Metacritic (when Cue has an OMDb key).
struct Ratings: Decodable, Hashable {
    let imdb: String?
    let rottenTomatoes: String?
    let metacritic: String?
}

struct WatchEpisode: Decodable, Hashable, Identifiable {
    init(season: Int, episode: Int, title: String, overview: String?, runtime: Int?, stillUrl: String?) {
        self.season = season; self.episode = episode; self.title = title; self.overview = overview
        self.runtime = runtime; self.stillUrl = stillUrl; aired = true; progress = nil; finished = nil
        coming = nil; notify = nil
    }

    let season: Int
    let episode: Int
    let title: String
    let overview: String?
    let runtime: Int?
    let stillUrl: String?
    let aired: Bool?
    var progress: Double?
    var finished: Bool?
    let coming: String?  // not out yet: "Coming Friday", "Coming Jan 9", "Coming soon"
    var notify: Bool?    // this profile asked to be told when it can be watched
    var id: String { "\(season)-\(episode)" }
}

struct WatchProgress: Decodable {
    let position: Double
    let duration: Double
    let finished: Bool
}

struct PlayAnswer: Decodable {
    let title: String?
    let url: String
    let streamUrl: String?
    let release: String?
    let quality: String?
    let option: Int?
    let options: Int?
    let youtube: String?
    let convert: String?
    var thumbs: String? = nil // a token for /api/thumb: frames for the time bar
}

// One version in the version list (GET /api/play/versions/...), in Play's
// order: option 1 is the one Play picks by itself. Played with pick=id.
struct VersionRow: Decodable, Identifiable, Hashable, Sendable {
    let option: Int
    let id: String
    let release: String
    var sizeBytes: Int64? = nil
    let source: String
    var resolution: String? = nil // "4K", "1080p"…
    var hdr: String? = nil // "Dolby Vision", "HDR10+", "HDR"
    var audio: String? = nil // "DD+ Atmos 5.1"…
    var video: String? = nil // "HEVC", "AV1", "H.264"
    var kind: String? = nil // "WEB-DL", "BluRay", "Remux"…
    var edition: String? = nil
    var languages: [String]? = nil
    var youtube: Bool? = nil

    // "WEB-DL · HEVC · DD+ Atmos 5.1 · Extended"
    var details: String {
        [kind, video, audio, edition, languages?.joined(separator: ", ")].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    // "18.4 GB", "740 MB"
    var size: String {
        guard let b = sizeBytes, b > 0 else { return "" }
        let gb = Double(b) / 1_073_741_824
        return gb >= 1 ? String(format: "%.1f GB", gb) : "\(b / 1_048_576) MB"
    }
}

struct VersionList: Decodable, Sendable {
    let title: String
    let versions: [VersionRow]
}

struct ConvertInfo: Decodable {
    let duration: Double
    let hls: String
}

// A film or episode to play. start < 0: where it was left off, if anywhere.
struct PlayRequest: Identifiable, Hashable {
    let id = UUID()
    let kind: String
    let tmdbId: Int
    let season: Int
    let episode: Int
    let title: String
    let subtitle: String
    let start: Double

    init(kind: String, tmdbId: Int, season: Int, episode: Int, title: String, subtitle: String, start: Double) {
        self.kind = kind
        self.tmdbId = tmdbId
        // Cue stores movie progress at 0/0, including playback from Home.
        self.season = kind == "movie" ? 0 : season
        self.episode = kind == "movie" ? 0 : episode
        self.title = title
        self.subtitle = subtitle
        self.start = start
    }
}

struct Segment: Decodable {
    let start: Double
    let end: Double
}

// Where a title's intro, recap and credits are (seconds), when known.
struct Skips: Decodable {
    var intro: Segment?
    var recap: Segment?
    var creditsStart: Double?
    var creditsFromEnd: Double?
    // Marked by the household on purpose (More › Mark the Intro, Credits
    // Start Here): offered to forget, and marked credits are taken as they
    // are, however long.
    var introMarked: Bool?
    var creditsMarked: Bool?
}
