import Foundation
import SwiftUI

// Talking to Cue: the server's address, signing in (a cookie, kept by the
// system), and the profile this Apple TV is on (sent with every request,
// as Watch in a browser does).

struct CueError: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

@MainActor
final class Cue: ObservableObject {
    enum Stage { case starting, signIn, profiles, ready }

    @Published var stage: Stage = .starting
    @Published var server: String
    @Published var profileName: String
    @Published var accent: String
    // What's playing full screen (a film or an episode); Root shows it.
    @Published var playing: PlayRequest?
    // Goes up when what Home shows has changed here (a title taken off
    // Continue Watching, a thumb): Home loads again.
    @Published var homeChanges = 0
    // Files Apple's player can't open (MKV) play in Infuse, when it's
    // installed, instead of being converted by Cue as they play.
    @Published var useInfuse: Bool {
        didSet { defaults.set(useInfuse, forKey: "useInfuse") }
    }
    private(set) var profileToken: String

    static let userAgent = "CueAppleTV/1"
    private let defaults = UserDefaults.standard

    init() {
        let saved = UserDefaults.standard
        server = saved.string(forKey: "server") ?? ""
        profileToken = saved.string(forKey: "profileToken") ?? ""
        profileName = saved.string(forKey: "profileName") ?? ""
        accent = saved.string(forKey: "accent") ?? ""
        useInfuse = saved.object(forKey: "useInfuse") as? Bool ?? true
    }

    // On opening: signed in already, and on a profile?
    func start() async {
        guard !server.isEmpty else { stage = .signIn; return }
        do {
            let _: Me = try await get("/api/auth/me")
            stage = profileToken.isEmpty ? .profiles : .ready
        } catch {
            stage = .signIn
        }
    }

    // "cuetv.me" becomes "https://cuetv.me"; no slash at the end.
    static func tidy(_ address: String) -> String {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !s.lowercased().hasPrefix("http://") && !s.lowercased().hasPrefix("https://") {
            s = "https://" + s
        }
        while s.hasSuffix("/") { s.removeLast() }
        return s
    }

    func signIn(server address: String, username: String, password: String) async throws {
        server = Cue.tidy(address)
        defaults.set(server, forKey: "server")
        let me: Me = try await send("POST", "/api/auth/login", body: ["username": username, "password": password])
        // Two-step sign-in is on: the password alone doesn't sign in.
        if me.twoStep == true {
            throw CueError(message: "This account uses two-step sign-in, which the Apple TV app can't do yet. Turn it off in Settings on the web, or sign in with another account.")
        }
        stage = .profiles
    }

    func profiles() async throws -> Profiles { try await get("/api/profiles") }

    func choose(_ p: Profile, pin: String = "") async throws {
        let picked: Picked = try await send("POST", "/api/profiles/\(p.id)/select", body: ["pin": pin])
        profileToken = picked.token
        profileName = picked.profile.name
        accent = picked.profile.theme?.accent ?? ""
        defaults.set(profileToken, forKey: "profileToken")
        defaults.set(profileName, forKey: "profileName")
        defaults.set(accent, forKey: "accent")
        stage = .ready
    }

    func switchProfile() {
        profileToken = ""
        defaults.removeObject(forKey: "profileToken")
        stage = .profiles
    }

    func signOut() async {
        let _: Empty? = try? await send("POST", "/api/auth/logout", body: [:])
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        switchProfile()
        stage = .signIn
    }

    // ---- Movies and shows (Watch) ----

    func home() async throws -> WatchHome { try await get("/api/watch/home") }

    func search(_ q: String) async throws -> [WatchCard] { try await get("/api/watch/search?q=\(query(q))") }

    func title(_ kind: String, _ id: Int) async throws -> WatchTitle { try await get("/api/watch/\(kind)/\(id)") }

    // The main colour of a title's picture, for the glow behind it (nil until
    // known, or when there's no picture), looked up once.
    private var colours: [String: Color] = [:]
    func colour(_ kind: String, _ id: Int) async -> Color? {
        let key = "\(kind)-\(id)"
        if let c = colours[key] { return c }
        struct Answer: Decodable { let colour: String }
        guard let a: Answer = try? await get("/api/watch/extras/\(kind)/\(id)") else { return nil }
        let p = a.colour.split(separator: ",").compactMap { Double($0.trimmingCharacters(in: .whitespaces)) }
        guard p.count == 3 else { return nil }
        let c = Color(red: p[0] / 255, green: p[1] / 255, blue: p[2] / 255)
        colours[key] = c
        return c
    }

    // A title's logo artwork ("" when it has none), looked up once.
    private var logos: [String: String] = [:]
    func logo(_ kind: String, _ id: Int) async -> String {
        let key = "\(kind)-\(id)"
        if let u = logos[key] { return u }
        struct Answer: Decodable { let url: String }
        guard let a: Answer = try? await get("/api/watch/logo/\(kind)/\(id)") else { return "" }
        logos[key] = a.url
        return a.url
    }

    func season(_ id: Int, _ n: Int) async throws -> [WatchEpisode] { try await get("/api/watch/tv/\(id)/season/\(n)") }

    func next(_ id: Int, season: Int, episode: Int) async throws -> WatchEpisode {
        try await get("/api/watch/tv/\(id)/next?season=\(season)&episode=\(episode)")
    }

    // The version to play. client=web asks for the conversion token too, for
    // files Apple's player can't open (MKV), which Cue converts as it plays.
    func playAnswer(_ r: PlayRequest, option: Int) async throws -> PlayAnswer {
        let path = r.kind == "tv" ? "/api/play/tmdb/tv/\(r.tmdbId)/\(r.season)/\(r.episode)" : "/api/play/tmdb/movie/\(r.tmdbId)"
        return try await get("\(path)?option=\(option)&client=web")
    }

    func progress(_ r: PlayRequest) async -> WatchProgress? {
        try? await get("/api/watch/progress/\(r.kind)/\(r.tmdbId)?season=\(r.season)&episode=\(r.episode)")
    }

    func skips(_ r: PlayRequest) async -> Skips? {
        try? await get("/api/watch/skips/\(r.kind)/\(r.tmdbId)?season=\(r.season)&episode=\(r.episode)&duration=0")
    }

    func convertInfo(_ token: String) async throws -> ConvertInfo { try await get("/api/play/convert?u=\(query(token))") }

    func saveProgress(_ r: PlayRequest, position: Double, duration: Double) async {
        let body: [String: Any] = ["kind": r.kind, "tmdbId": r.tmdbId, "season": r.season, "episode": r.episode,
                                   "position": position, "duration": duration]
        let _: Empty? = try? await send("PUT", "/api/watch/progress", body: body)
    }

    func setInList(_ kind: String, _ id: Int, _ on: Bool) async throws {
        let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/watch/list/\(kind)/\(id)", body: nil)
    }

    // This profile's thumb on a title: "up", "down" (Not for me: off Home) or "".
    func setThumb(_ kind: String, _ id: Int, _ thumb: String) async throws {
        let _: Empty? = try await send("PUT", "/api/watch/thumb/\(kind)/\(id)", body: ["thumb": thumb])
        homeChanges += 1
    }

    // Takes a title off Continue Watching (and New Episodes); where you were is kept.
    func hideFromContinue(_ kind: String, _ id: Int) async throws {
        let _: Empty? = try await send("DELETE", "/api/watch/continue/\(kind)/\(id)", body: nil)
        homeChanges += 1
    }

    // Tells this profile when a title not out yet comes out (or stops).
    func setRemind(_ kind: String, _ id: Int, _ on: Bool) async throws {
        let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/watch/remind/\(kind)/\(id)", body: nil)
    }

    // Top 10 now: kind is "all", "movie" or "tv".
    func top(_ kind: String) async throws -> TopPage {
        let country = Locale.current.region?.identifier ?? "US"
        return try await get("/api/watch/top?kind=\(kind)&country=\(query(country))")
    }

    // Films not out to stream yet, soonest first.
    func comingSoon() async throws -> [WatchCard] { try await get("/api/watch/coming-soon") }

    // Whether Ask Cue is set up on this server.
    func askReady() async -> Bool {
        struct Ready: Decodable { let ready: Bool }
        let r: Ready? = try? await get("/api/watch/ask")
        return r?.ready ?? false
    }

    // The conversation so far, ("user" or "assistant", what was said).
    func ask(_ turns: [(String, String)]) async throws -> AskAnswer {
        let messages = turns.map { ["role": $0.0, "text": $0.1] }
        return try await send("POST", "/api/watch/ask", body: ["messages": messages])
    }

    func play(_ card: WatchCard) {
        playing = PlayRequest(kind: card.kind, tmdbId: card.tmdbId, season: card.season ?? 1, episode: card.episode ?? 1,
                              title: card.title, subtitle: card.episodeLine, start: -1)
    }

    func query(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    // ---- Live TV ----

    func channels() async throws -> LiveChannels { try await get("/api/live/channels") }

    func guide(ids: [String], from: Date, hours: Int) async throws -> LiveGuide {
        let list = ids.prefix(150).joined(separator: ",")
        return try await get("/api/live/guide?ids=\(query(list))&from=\(Int(from.timeIntervalSince1970))&hours=\(hours)")
    }

    func play(_ id: String) async throws -> LivePlay { try await get("/api/live/play/\(escape(id))") }

    func setFavorite(_ id: String, _ on: Bool) async throws {
        let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/live/favorites/\(escape(id))", body: nil)
    }

    // ---- Requests ----

    func url(_ path: String) -> URL? { URL(string: server + path) }

    // Headers for anything fetched from Cue (pictures, the player).
    var headers: [String: String] {
        var h = ["User-Agent": Cue.userAgent]
        if !profileToken.isEmpty { h["X-Cue-Profile"] = profileToken }
        return h
    }

    private func escape(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed.subtracting(CharacterSet(charactersIn: "/"))) ?? s
    }

    func get<T: Decodable>(_ path: String) async throws -> T { try await send("GET", path, body: nil) }

    func send<T: Decodable>(_ method: String, _ path: String, body: [String: Any]?) async throws -> T {
        guard let u = url(path) else { throw CueError(message: "That server address doesn't look right.") }
        var req = URLRequest(url: u, timeoutInterval: 30)
        req.httpMethod = method
        headers.forEach { req.setValue($1, forHTTPHeaderField: $0) }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw CueError(message: "Couldn't reach Cue at \(server).")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        if code == 401 && path != "/api/auth/login" {
            stage = .signIn
        }
        if code == 403, path != "/api/profiles", (try? JSONDecoder().decode(Problem.self, from: data))?.error.lowercased().contains("profile") == true {
            switchProfile()
        }
        guard (200..<300).contains(code) else {
            let msg = (try? JSONDecoder().decode(Problem.self, from: data))?.error
            throw CueError(message: msg ?? "Cue answered \(code).")
        }
        if T.self == Empty?.self || data.isEmpty || data == Data("null".utf8) {
            if let none = Empty?.none as? T { return none }
        }
        do {
            return try JSONDecoder().decode(T.self, from: data)
        } catch {
            throw CueError(message: "Couldn't read Cue's answer.")
        }
    }
}

struct Empty: Decodable {}
struct Problem: Decodable { let error: String }
struct Me: Decodable { let username: String?; let twoStep: Bool? }
struct Picked: Decodable {
    let token: String
    let profile: Profile
}
