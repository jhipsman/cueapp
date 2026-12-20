// Standalone Swift tests for the models used by the actual tvOS target.
// Run tools/appletv/check.sh. No Apple frameworks or live accounts required.
import Foundation

@main
struct HomeTests {
    static func lines(_ records: [String]) -> AsyncStream<String> {
        AsyncStream { output in
            for record in records { output.yield(record) }
            output.finish()
        }
    }

    @MainActor
    static func main() async throws {
        checkPlayer()
        checkLivePlayback()
        let card = #"{"kind":"movie","title":"Café 🎞","tmdbId":10,"backdropUrl":"/image"}"#
        let show = #"{"kind":"tv","title":"Series","tmdbId":2,"backdropUrl":"/image"}"#
        let quiet = #"{"kind":"movie","title":"Private","tmdbId":99,"backdropUrl":"/image","quiet":true}"#
        let later = #"{"kind":"movie","title":"Later","tmdbId":100,"backdropUrl":"/image","soon":true}"#
        let resume = #"{"kind":"tv","title":"Series","tmdbId":21,"backdropUrl":"/image","season":1,"episode":2,"progress":0.4}"#
        let history = #"{"key":"continue","title":"Continue","items":[\#(resume)]}"#
        let row = #"{"key":"list","title":"Titles","items":[\#(quiet),\#(later),\#(card),\#(card),\#(show)]}"#
        let first = #"{"partial":true,"rows":[\#(history)]}"#
        let next = #"{"partial":true,"hero":\#(card),"rows":[\#(history),\#(row)]}"#
        let final = #"{"hero":\#(card),"rows":[\#(history),\#(row),\#(row)]}"#
        var early: [WatchHome] = []
        let home = try await HomeStream.read(lines([first, "", next, final]), streaming: true) { early.append($0) }
        precondition(early.count == 2)
        precondition(early[0].visibleRows(only: "movie").isEmpty)
        precondition(early[0].featured(only: nil, in: early[0].rows) == nil)
        precondition(early[1].hero?.id == home.hero?.id && home.hero?.title == "Café 🎞")
        let all = home.visibleRows(only: nil)
        precondition(all.count == 2 && all[1].items.count == 4)
        precondition(!all[1].items[0].canFeature && !all[1].items[1].canFeature)
        let shows = home.visibleRows(only: "tv")
        precondition(home.featured(only: "tv", in: shows)?.tmdbId == 2)
        let movies = home.visibleRows(only: "movie")
        precondition(movies.count == 1 && movies[0].items.count == 3)
        let releases = WatchHome(hero: nil, rows: [
            WatchRow(key: "out-now", title: "Out now", items: movies[0].items), movies[0]
        ], partial: false)
        precondition(releases.visibleRows(only: nil).count == 2)
        let reminderOnly = WatchHome(hero: nil, rows: [releases.rows[0]], partial: false)
        precondition(saverSlides(reminderOnly, showReleases: false).isEmpty)
        precondition(saverSlides(reminderOnly, showReleases: true).map(\.card.tmdbId) == [10])
        // A second shelf can still feature a title with a hidden reminder.
        precondition(saverSlides(releases, showReleases: false).map(\.line) == ["Titles"])
        let large = #"{"kind":"movie","title":"Example","tmdbId":42,"backdropUrl":"/picture","progress":1e100}"#
        let stalled = try JSONDecoder().decode(WatchCard.self, from: Data(large.utf8))
        let resumed = WatchHome(hero: nil, rows: [WatchRow(key: "continue", title: "Resume", items: [stalled])], partial: false)
        precondition(saverSlides(resumed, showReleases: true).first?.detail == "100% watched")
        for kind in [nil, "movie"] as [String?] {
            let hidden = releases.visibleRows(only: kind, showReleases: false)
            precondition(hidden.count == 1 && hidden[0].key == "list" && hidden[0].items == movies[0].items)
        }
        let dismissed = releases.dismissingRelease("movie", 10)
        precondition(dismissed.rows[0].items.map(\.tmdbId) == [99, 100])
        precondition(dismissed.rows[1].items == movies[0].items)
        precondition(dismissed.dismissingRelease("tv", 99).rows[0].items.count == 2)
        let cleared = dismissed.dismissingRelease("movie", 99).dismissingRelease("movie", 100)
        precondition(cleared.rows.map(\.key) == ["list"])
        // A release also appears in My List. Dismissal should leave the
        // cursor beside the dismissed movie, not jump to its other copy.
        let original = ShelfPosition(row: "out-now", item: movies[0].items[1].id)
        let copy = ShelfPosition(row: "list", item: original.item)
        precondition(original != copy && original.card(in: releases.rows) == copy.card(in: releases.rows))
        precondition(copy.retained(from: movies, in: releases.rows) == copy)
        let middleRemoved = releases.dismissingRelease("movie", movies[0].items[1].tmdbId)
        precondition(original.retained(from: releases.rows, in: middleRemoved.rows) ==
                     ShelfPosition(row: "out-now", item: movies[0].items[2].id))
        precondition(original.retained(from: releases.rows, in: cleared.rows) == copy)
        precondition(original.retained(from: releases.rows, in: []) == nil)
        let last = ShelfPosition(row: "out-now", item: movies[0].items.last!.id)
        precondition(last.retained(from: releases.rows, in: dismissed.rows) == original)
        precondition(all[0].wide && !all[1].wide)
        var memory = ShelfHistory()
        memory.select(last)
        memory.select(copy)
        memory.select(nil)
        precondition(memory.selection == nil && memory.remembered.count == 2)
        precondition(memory.remembered["list"] == copy.item && memory.remembered["out-now"] == last.item)
        memory.select(last)
        memory.update(from: releases.rows, to: dismissed.rows)
        precondition(memory.selection == original && memory.remembered["out-now"] == original.item)
        memory.update(from: dismissed.rows, to: cleared.rows)
        precondition(memory.selection == copy && memory.remembered.count == 1)
        memory.update(from: cleared.rows, to: [])
        precondition(memory.selection == nil && memory.remembered.isEmpty)
        // In a long My List, each card must keep the same x position
        // as the neighbours mounted around it change.
        for count in [0, 1, 7, 24, 25, 26, 40, 1000] {
            for index in 0..<max(count, 1) {
                let range = ShelfPosition.window(around: index, count: count)
                precondition(range.count == min(count, 25))
                precondition(range.lowerBound >= 0 && range.upperBound <= count)
                if count == 0 { continue }
                for target in max(0, index - 8)...min(count - 1, index + 8) {
                    precondition(range.contains(target))
                }
                for pitch in [256, 480] {
                    let start = range.lowerBound * pitch
                    let end = (count - range.upperBound) * pitch
                    precondition(start + (index - range.lowerBound) * pitch == index * pitch)
                    precondition(start + range.count * pitch + end == count * pitch)
                }
            }
        }
        print("Shelf identity, duplicate titles, insertion, dismissal and removal passed")
        let legacy = try await HomeStream.read(lines(["{", "\"hero\":" + quiet + ",", "\"rows\":[" + row + "]", "}"]),
                                               streaming: false) { _ in preconditionFailure() }
        precondition(legacy.featured(only: nil, in: legacy.rows)?.tmdbId == 10)
        let empty = try await HomeStream.read(lines([#"{"rows":[]}"#]), streaming: true) { _ in preconditionFailure() }
        precondition(empty.rows.isEmpty)
        print("Home snapshots, filters, stable IDs, quiet titles and legacy servers passed")

        for broken in [[], [first], [first, "{"]] {
            var kept: WatchHome?
            do {
                _ = try await HomeStream.read(lines(broken), streaming: true) { kept = $0 }
                preconditionFailure("An incomplete stream must not replace a completed Home")
            } catch {
                precondition((kept != nil) == !broken.isEmpty)
            }
        }
        let cancelled = Task { @MainActor in
            try await HomeStream.read(lines([first, final]), streaming: true) { _ in
                withUnsafeCurrentTask { $0?.cancel() }
            }
        }
        do {
            _ = try await cancelled.value
            preconditionFailure("A cancelled reader published the final catalog")
        } catch is CancellationError {}
        precondition(HomeStream.needsProfile(status: 409, message: "Choose who's watching first."))
        precondition(!HomeStream.needsProfile(status: 403, message: "That isn't available on this profile."))
        precondition(!HomeStream.needsProfile(status: 409, message: "No stream available."))
        print("Interrupted Home, cancellation and profile conflicts passed")

        func request(_ kind: String, _ season: Int) -> PlayRequest {
            PlayRequest(kind: kind, tmdbId: 1, season: season, episode: 1, title: "Test", subtitle: "", start: -1)
        }
        let movie = request("movie", 1)
        precondition(movie.season == 0 && movie.episode == 0)
        let special = request("tv", 0)
        precondition(special.season == 0 && special.episode == 1)
        precondition(request("tv", 4).season == 4)
        let channels = (1...5).map { id in
            #"{"id":"\#(id)","name":"Test","num":\#(id),"category":"sport","hidden":\#(id == 3),"favPos":\#([0,2,1,4,0][id-1]),"favorite":\#(id != 5),"now":{"start":"2026-01-01T01:00:00Z","stop":"2026-01-01T02:00:00Z","title":"Live"}}"#
        }
        let live = #"{"configured":true,"channels":[\#(channels.joined(separator: ","))]}"#
        let replies = ReplyDecoder()
        guard let listing = await replies.read(LiveChannels.self, from: Data(live.utf8)) else {
            preconditionFailure("The background decoder rejected a valid channel listing")
        }
        let malformed = await replies.read(LiveChannels.self, from: Data("{}".utf8))
        precondition(malformed == nil)
        let abandoned = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return await replies.read(LiveChannels.self, from: Data(live.utf8))
        }
        let interrupted = await abandoned.value
        precondition(interrupted == nil)
        precondition(listing.onNow.map(\.num) == [2, 4, 1])
        var reordered = listing.channels!
        reordered.applyFavoriteOrder(["4", "2", "1"])
        precondition(reordered.map(\.favPos) == [3, 2, 4, 1, 0])
        let programme = listing.onNow[0].now!
        precondition(programme.playbackNotice(at: programme.startDate!.addingTimeInterval(-1))?.contains("starts") == true)
        precondition(programme.playbackNotice(at: programme.startDate!) == nil)
        precondition(programme.playbackNotice(at: programme.stopDate!)?.contains("ended") == true)
        print("Movie resume, season zero and visible favorite order passed")
        try checkGuide(channel: listing.onNow[0], first: programme)
    }
}

private func checkGuide(channel: Channel, first: Programme) throws {
    let reference = first.startDate!
    precondition(Programme.date("2025-12-31T20:00:00-05:00") == reference)
    precondition(Programme.date("2026-01-01T06:30:00.500+05:30") == reference.addingTimeInterval(0.5))
    precondition(Programme.date("2026-01-01T01:00:00.125000000Z") == reference.addingTimeInterval(0.125))
    precondition(Programme.date("not a time") == nil)
    let decoder = JSONDecoder()
    let partial = #"{"guideLoading":true,"programmes":{"2":[{"title":"New show","start":"2026-01-01T02:00:00Z","stop":"2026-01-01T03:00:00Z"}]}}"#
    var load = GuideRefresh(listings: ["1": [first], "2": [first], "3": [first]])
    load.include(try decoder.decode(LiveGuide.self, from: Data(partial.utf8)), for: ["1", "2"])
    precondition(load.needsRetry && load.listings["1"] == [first])
    let shows = load.listings["2"]!
    precondition(channel.airing(at: first.startDate!, in: shows) == first)
    precondition(channel.airing(at: first.stopDate!, in: []) == nil)
    precondition(channel.airing(at: first.stopDate!, in: shows)?.title == "New show")
    var failed = GuideRefresh(listings: load.listings)
    failed.include(nil, for: ["2"])
    precondition(failed.needsRetry && failed.listings == load.listings)
    let complete = try decoder.decode(LiveGuide.self, from: Data(#"{"programmes":{}}"#.utf8))
    failed.include(complete, for: ["1"])
    precondition(failed.needsRetry && failed.listings["1"] == nil)
    var recovered = GuideRefresh(listings: failed.listings)
    recovered.include(complete, for: ["2"])
    precondition(!recovered.needsRetry && recovered.listings == ["3": [first]])
    print("Delayed guide, partial batches, stale listings, programme rollover and retry passed")
}

private func checkLivePlayback() {
    let channels = (1...9).map(String.init)
    for old in MultiviewLayout.all {
        for new in MultiviewLayout.all {
            let diff = new.changes(from: old)
            let before = Set(old.rects.indices), after = Set(new.rects.indices)
            precondition(Set(diff.added) == after.subtracting(before))
            precondition(Set(diff.removed) == before.subtracting(after))
            let kept = Array(channels.prefix(old.rects.count))
            let filled = new.channels(from: kept, available: channels, adding: diff.added)
            precondition(filled == Array(channels.prefix(new.rects.count)))
        }
    }
    let nine = MultiviewLayout.named("nine"), two = MultiviewLayout.named("two")
    // Shrink, move channel 9 into the first tile, then restore all nine.
    var moved = channels
    moved[0] = "9"
    let restored = nine.channels(from: moved, available: channels, adding: nine.changes(from: two).added)
    precondition(restored == ["9", "2", "3", "4", "5", "6", "7", "8", "1"])
    // Never duplicate a stream when there are fewer channels than tiles.
    let sparse = nine.channels(from: ["", "1", "1", "hidden"], available: ["1", "1", "2", ""], adding: 2..<9)
    precondition(sparse == ["", "1", "2", "", "", "", "", "", ""])
    precondition(two.channels(from: ["1", "hidden"], available: ["1", "2"]) == ["1", ""])
    precondition(two.audio(in: sparse, preferred: 2, locked: true) == (1, false))
    precondition(two.audio(in: sparse, preferred: 1, locked: true) == (1, true))
    precondition(two.audio(in: [], preferred: -1, locked: true) == (0, false))
    let server = "https://cue.example"
    func routes(_ direct: String?, _ relay: String = "/api/live/hls") -> [String] {
        LivePlay(id: "1", name: "Channel", url: relay, direct: direct).sources(server: server).map(\.absoluteString)
    }
    let proxy = server + "/api/live/hls"
    let stream = "https://tv.example/guide.m3u8"
    precondition(routes(stream) == [stream, proxy] && routes(stream, "") == [stream])
    precondition(routes(proxy) == [proxy] && routes("invalid") == [proxy])
    precondition(routes(nil, "").isEmpty && routes("file:///bad", "").isEmpty)
    var live = PlaybackWatchdog(live: true)
    precondition(live.sample(time: 1, paused: false) == .playing)
    precondition(live.sample(time: 2, paused: false) == nil)
    precondition(live.sample(time: 2, paused: false) == nil)
    precondition(live.sample(time: 2, paused: false) == .stalled)
    precondition(live.sample(time: 3, paused: false) == .playing)
    for _ in 1...60 { precondition(live.sample(time: 3, paused: true) == nil) }
    for _ in 1...5 { precondition(live.sample(time: 3, paused: false) != .timeout) }
    precondition(live.sample(time: 3, paused: false) == .timeout)
    var conversion = PlaybackWatchdog(live: false, converted: true)
    for _ in 1...19 { precondition(conversion.sample(time: .nan, paused: false) != .timeout) }
    precondition(conversion.sample(time: 1, paused: false) == .playing)
    for _ in 1...9 { precondition(conversion.sample(time: 1, paused: false) != .timeout) }
    precondition(conversion.sample(time: 1, paused: false) == .timeout)
    print("Multiview layouts, distinct tiles, audio, live relay order, playback stalls, recovery and pause passed")
}

private func checkPlayer() {
    for mask in 0..<16 {
        let seekable = mask & 1 != 0, series = mask & 2 != 0
        let versions = mask & 4 != 0, next = mask & 8 != 0
        let row = PlaybackControl.row(seekable: seekable, series: series, versions: versions, next: next)
        precondition(row.first == .play && Set(row).count == row.count)
        precondition(row.contains(.start) == seekable && row.contains(.episodes) == series)
        precondition(row.contains(.version) == versions && row.contains(.next) == (series && next))
        precondition(row.firstIndex(of: .tracks)! + 1 == row.firstIndex(of: .speed))
        precondition(!row.contains(.timeline) && !row.contains(.skip))
    }
    print("All 16 combinations of player controls keep speed next to subtitles")
    let skips = Skips(intro: Segment(start: 40, end: 80), recap: Segment(start: 0, end: 40),
                      creditsStart: 1300, creditsFromEnd: 30)
    let timeline = PlayerTimeline(position: 45, duration: 1400, offset: 42)
    precondition(timeline.prompt(skips) == .init(label: "Skip Intro", end: 80))
    precondition(timeline.credits(skips) == 1300)
    precondition(timeline.credits(nil) == nil)
    let beforeEnd = PlayerTimeline(position: 1380, duration: 1400)
    precondition(!beforeEnd.offerNext(nil) && beforeEnd.credits(nil) == nil)
    let closing = PlayerTimeline(position: 1395, duration: 1400)
    precondition(closing.offerNext(nil) && closing.credits(nil) == nil)
    precondition(!timeline.offerNext(skips) && beforeEnd.offerNext(skips))
    let implausible = Skips(intro: nil, recap: nil, creditsStart: 1000, creditsFromEnd: 360)
    precondition(closing.credits(implausible) == nil)
    precondition(closing.credits(implausible, episode: false) == 1000)
    let relative = Skips(intro: nil, recap: nil, creditsStart: nil, creditsFromEnd: 125)
    precondition(closing.credits(relative, episode: false) == 1275)
    precondition(timeline.itemTime(80) == 38 && timeline.itemTime(41) == nil)
    precondition(timeline.itemTime(42) == 0 && timeline.target(-5) == 0 && timeline.target(1800) == 1399)
    precondition(PlayerTimeline(position: 0, duration: 100).prompt(skips)?.label == "Skip Recap")
    precondition(PlayerTimeline(position: 79, duration: 100).prompt(skips) == nil)
    precondition(PlayerTimeline(position: 100, duration: 100).credits(skips) == 70)
    precondition(!PlayerTimeline(position: 0, duration: 20).offerNext(nil))
    let restart = PlayerTimeline(position: 0, duration: 1400)
    precondition(restart.checkpoint(itemTime: 0, finished: false, restarted: true)?.at == 0)
    precondition(restart.checkpoint(itemTime: 0, finished: false, restarted: false) == nil)
    precondition(restart.checkpoint(itemTime: .nan, finished: false, restarted: true) == nil)
    precondition(timeline.checkpoint(itemTime: 0, finished: false, restarted: true) == nil)
    precondition(timeline.checkpoint(itemTime: 3, finished: false, restarted: false)?.at == 45)
    precondition(closing.checkpoint(itemTime: 1395, finished: true, restarted: false)?.at == 1400)
    let request = PlayRequest(kind: "tv", tmdbId: 27, season: 2, episode: 5, title: "Test", subtitle: "", start: -1)
    var lookup = SkipLookup()
    precondition(lookup.path(for: request, duration: .nan)?.hasSuffix("duration=0.0") == true)
    precondition(lookup.path(for: request, duration: 0) == nil)
    precondition(lookup.path(for: request, duration: timeline.duration) ==
        "/api/watch/skips/tv/27?season=2&episode=5&duration=1400.0")
    precondition(lookup.path(for: request, duration: 1400.01) == nil)
    lookup = SkipLookup()
    precondition(lookup.path(for: request, duration: 1520.375)?.hasSuffix("duration=1520.375") == true)
    precondition(lookup.path(for: request, duration: .infinity) == nil)
    let unknown = PlayerTimeline(position: .nan, duration: .infinity)
    precondition(unknown.credits(nil) == nil && unknown.fraction == 0 && unknown.position == 0)
    precondition(PlayerTimeline.time(3665) == "1:01:05" && PlayerTimeline.time(65.9) == "1:05")
    var countdown = NextCountdown()
    countdown.tick(at: 0, running: true)
    countdown.tick(at: 1, running: true)
    countdown.tick(at: 2, running: false)
    countdown.tick(at: 190, running: true)
    precondition(countdown.remaining == 19)
    for i in 191...212 { countdown.tick(at: Double(i), running: true) }
    precondition(countdown.remaining == 0)
    print("Title and HLS time, restart saves, duration lookups, skip prompts, credits and autoplay passed")
}
