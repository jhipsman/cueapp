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
        let listing = try JSONDecoder().decode(LiveChannels.self, from: Data(live.utf8))
        precondition(listing.onNow.map(\.num) == [2, 4, 1])
        print("Movie resume, season zero and visible favorite order passed")
    }
}
