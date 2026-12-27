import Foundation
import SwiftUI

// Talking to Cue: the server's address, signing in (a cookie, kept by the
// system), and the profile this Apple TV is on (sent with every request,
// as Watch in a browser does).

struct CueError: LocalizedError {
    let message: String
    var code: Int = 0 // Cue's HTTP status, when it answered with one
    var errorDescription: String? { message }
}

@MainActor
final class Cue: ObservableObject {
    enum Stage { case starting, unavailable, signIn, profiles, ready }

    @Published var stage: Stage = .starting
    @Published var server: String
    @Published var profileName: String
    @Published var accent: String
    // The profile's theme (Theme.swift draws with it).
    @Published var themeBackground: String
    @Published var themeGlow: String
    private(set) var profileId: Int
    private(set) var profileAvatar: String
    // Settings' Change server: sign-in opens on the server's address.
    @Published var askServer = false
    // The tour (Tour.swift): once on a new Apple TV, and from Settings.
    @Published var touring = false
    // A note across the bottom for a few seconds (LiveReminders.swift).
    @Published var notice: String?
    // Live TV reminders that switch channel: the channel for the open live
    // player to change to, or to open one with; and how many are open.
    @Published var liveSwitch: Channel?
    @Published var livePlaying: Channel?
    var liveOpen = 0
    var auxiliaryPlayers = 0 // Multiview and the recordings player also suppress idle slides.
    private var noticeClear: Task<Void, Never>?

    func say(_ s: String) {
        notice = s
        noticeClear?.cancel()
        noticeClear = Task { [weak self] in
            try? await Task.sleep(for: .seconds(6))
            if !Task.isCancelled { self?.notice = nil }
        }
    }
    // What's playing full screen (a film or an episode); Root shows it.
    @Published var playing: PlayRequest?
    // Set with playing by a title page's Choose a version: the player opens
    // on the version list.
    var chooseVersion = false
    // Goes up when what Home shows has changed here (a title taken off
    // Continue Watching, a thumb): Home loads again.
    @Published var homeChanges = 0
    let catalog = HomeCatalog()
    private(set) var sessionID = UUID()
    // Files Apple's player can't open (MKV) play in Infuse, when it's
    // installed, instead of being converted by Cue as they play.
    @Published var useInfuse: Bool {
        didSet { defaults.set(useInfuse, forKey: "useInfuse") }
    }
    private(set) var profileToken: String

    // The iPhone app shares this file; Cue answers both the same way (HLS
    // for live channels).
    #if os(iOS)
    static let userAgent = "CueAppleTV/1 CueiPhone/1"
    #else
    static let userAgent = "CueAppleTV/1"
    #endif
    private let defaults = UserDefaults.standard
    private let replies = ReplyDecoder()

    init() {
        let saved = UserDefaults.standard
        // The address saved on this Apple TV, or cuetv.me, so a new one goes
        // straight to signing in (as on Fire TV).
        server = saved.string(forKey: "server") ?? "https://cuetv.me"
        profileToken = saved.string(forKey: "profileToken") ?? ""
        profileName = saved.string(forKey: "profileName") ?? ""
        accent = saved.string(forKey: "accent") ?? ""
        useInfuse = saved.object(forKey: "useInfuse") as? Bool ?? true
        themeBackground = saved.string(forKey: "themeBackground") ?? ""
        themeGlow = saved.string(forKey: "themeGlow") ?? ""
        profileId = saved.integer(forKey: "profileId")
        profileAvatar = saved.string(forKey: "profileAvatar") ?? ""
        CueLook.use(self)
    }

    // Keeps a profile's theme, so the whole app takes its colours.
    func keepTheme(_ t: Theme?) {
        accent = t?.accent ?? ""
        themeBackground = t?.background ?? ""
        themeGlow = t?.glow ?? ""
        defaults.set(accent, forKey: "accent")
        defaults.set(themeBackground, forKey: "themeBackground")
        defaults.set(themeGlow, forKey: "themeGlow")
        CueLook.use(self)
    }

    // The theme as it is now: it may have been changed on the web or a
    // phone since. Asked whenever Cue comes back to the front.
    func refreshTheme() async {
        guard stage == .ready, let all = try? await profiles() else { return }
        guard let mine = all.profiles.first(where: { $0.id == all.active }),
              profileId == 0 || profileId == mine.id else { switchProfile(); return }
        keepTheme(mine.theme)
    }

    // A saved token may have expired or been invalidated by a PIN change.
    // The profiles request checks both sign-in and the token in one trip.
    func start() async {
        guard !server.isEmpty else { stage = .signIn; return }
        do {
            if profileToken.isEmpty {
                let _: Me = try await get("/api/auth/me")
                stage = .profiles
                return
            }
            let all = try await profiles()
            guard let mine = all.profiles.first(where: { $0.id == all.active }),
                  profileId == 0 || profileId == mine.id else { switchProfile(); return }
            remember(mine)
            stage = .ready
        } catch {
            guard !Task.isCancelled, stage == .starting else { return }
            stage = .unavailable
        }
    }

    // What people type, as a base address (as Fire TV's Server.normalize).
    // A domain ("cuetv.me") is a cloud server: https, no port. An IP
    // address, a bare computer name or a .local/.lan/.home name is a
    // computer at home: http, with Cue's port 8264 unless one is given.
    // Typed http:// or https:// addresses are kept. No slash at the end.
    static func tidy(_ address: String) -> String {
        var s = address.trimmingCharacters(in: .whitespacesAndNewlines)
        while s.hasSuffix("/") { s.removeLast() }
        if s.isEmpty { return s }
        let lower = s.lowercased()
        if lower.hasPrefix("http://") || lower.hasPrefix("https://") { return s }
        let hostPart = String(s.prefix { $0 != "/" })
        let host = hostPart.split(separator: ":", maxSplits: 1).first.map(String.init) ?? hostPart
        let ip = host.range(of: #"^\d{1,3}(\.\d{1,3}){3}$"#, options: .regularExpression) != nil
        let h = host.lowercased()
        let atHome = ip || !host.contains(".") || h.hasSuffix(".local") || h.hasSuffix(".lan") || h.hasSuffix(".home")
        guard atHome else { return "https://" + s }
        if hostPart.contains(":") { return "http://" + s }
        return "http://" + hostPart + ":8264" + s.dropFirst(hostPart.count)
    }

    // Change server: check the address really is a Cue, then keep it.
    func useServer(_ typed: String) async throws {
        let identity = sessionID
        let address = Cue.tidy(typed)
        guard !address.isEmpty, let u = URL(string: address + "/api/onboarding/status") else {
            throw CueError(message: "Type your server's address first.")
        }
        var req = URLRequest(url: u, timeoutInterval: 6)
        req.setValue(Cue.userAgent, forHTTPHeaderField: "User-Agent")
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            throw CueError(message: "Couldn't reach \(address): \(error.localizedDescription) Check the address and that the server is on.")
        }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard code == 200, String(decoding: data, as: UTF8.self).contains("firstRunNeeded") else {
            throw CueError(message: "That address answered, but it isn't Cue (status \(code)).")
        }
        try Task.checkCancellation()
        guard identity == sessionID, stage == .signIn else { throw CancellationError() }
        if server != address { clearProfile() }
        server = address
        defaults.set(server, forKey: "server")
    }

    func signIn(username: String, password: String) async throws {
        defaults.set(server, forKey: "server")
        let me: Me = try await send("POST", "/api/auth/login", body: ["username": username, "password": password])
        // Two-step sign-in is on: the TV signs in with the phone instead.
        if me.twoStep == true {
            throw CueError(message: "This account uses two-step sign-in. Choose \"Sign in with your phone\" and scan the code instead.")
        }
        guard stage == .signIn else { throw CancellationError() }
        stage = .profiles
    }

    // Signing in from a phone: a code for this Apple TV to show, and the
    // secret token it asks with.
    struct TVLink: Decodable { let code: String; let token: String }
    func tvLinkStart() async throws -> TVLink { try await send("POST", "/api/auth/tv-link", body: [:]) }

    // True once a phone has confirmed the code: this Apple TV is then signed
    // in (Cue sets its cookie on this answer). 410 when the code ran out.
    func tvLinkDone(_ token: String) async throws -> Bool {
        struct Answer: Decodable { let ok: Bool? }
        let a: Answer = try await get("/api/auth/tv-link/\(escape(token))")
        return a.ok == true
    }

    func linkSignedIn() {
        guard stage == .signIn, !Task.isCancelled else { return }
        defaults.set(server, forKey: "server")
        stage = .profiles
    }

    func profiles() async throws -> Profiles { try await get("/api/profiles") }

    func choose(_ p: Profile, pin: String = "") async throws {
        let picked: Picked = try await send("POST", "/api/profiles/\(p.id)/select", body: ["pin": pin])
        guard stage == .profiles else { throw CancellationError() }
        guard picked.profile.id == p.id, !picked.token.isEmpty else {
            throw CueError(message: "Couldn't confirm this profile. Please choose again.")
        }
        sessionID = UUID()
        catalog.clear()
        profileToken = picked.token
        defaults.set(profileToken, forKey: "profileToken")
        remember(picked.profile)
        stage = .ready
    }

    // This profile was edited on this device: its new name and picture, and
    // the new token a changed PIN hands back.
    func profileEdited(token: String?) async {
        if let token, !token.isEmpty {
            profileToken = token
            defaults.set(token, forKey: "profileToken")
        }
        guard let all = try? await profiles(), let mine = all.profiles.first(where: { $0.id == all.active }) else { return }
        remember(mine)
    }

    private func remember(_ profile: Profile) {
        profileName = profile.name
        profileId = profile.id
        profileAvatar = profile.avatar
        defaults.set(profileName, forKey: "profileName")
        defaults.set(profileId, forKey: "profileId")
        defaults.set(profileAvatar, forKey: "profileAvatar")
        keepTheme(profile.theme)
    }

    private func clearProfile() {
        sessionID = UUID()
        catalog.clear()
        playing = nil
        livePlaying = nil
        liveSwitch = nil
        notice = nil
        noticeClear?.cancel()
        colours.removeAll()
        logos.removeAll()
        profileToken = ""
        profileName = ""
        profileAvatar = ""
        profileId = 0
        for key in ["profileToken", "profileName", "profileId", "profileAvatar"] { defaults.removeObject(forKey: key) }
        keepTheme(nil)
    }

    func switchProfile() {
        clearProfile()
        stage = .profiles
    }

    func changeServer() {
        clearProfile()
        askServer = true
        stage = .signIn
    }

    func signOut() async {
        let identity = sessionID
        let _: Empty? = try? await send("POST", "/api/auth/logout", body: [:])
        guard identity == sessionID else { return }
        HTTPCookieStorage.shared.cookies?.forEach { HTTPCookieStorage.shared.deleteCookie($0) }
        clearProfile()
        stage = .signIn
    }

    // ---- Movies and shows (Watch) ----

    func home() async throws -> WatchHome {
        if let complete = catalog.fresh(revision: homeChanges) { return complete }
        return try await get("/api/watch/home")
    }

    func homeUpdates(preview: @MainActor @Sendable (WatchHome) -> Void) async throws -> WatchHome {
        let identity = sessionID
        let path = "/api/watch/home?progressive=1"
        let req = try request("GET", path, body: nil)
        let (bytes, response) = try await URLSession.shared.bytes(for: req)
        defer { bytes.task.cancel() }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if !(200..<300).contains(status) {
            var data = Data()
            for try await b in bytes {
                if data.count >= 8192 { break }
                data.append(b)
            }
            guard identity == sessionID else { throw CancellationError() }
            try checkStatus(status, path: path, data: data)
        }
        let streaming = response.mimeType == "application/x-ndjson"
        return try await HomeStream.read(bytes.lines, streaming: streaming, preview: preview)
    }

    // What a search finds, as rows ("Titles", "More like …", a person's
    // films); with nothing typed, the row Search opens on (titles picked
    // for the profile).
    func searchRows(_ q: String) async throws -> SearchAnswer { try await get("/api/watch/search?q=\(query(q))&v=2") }

    // A genre's most popular films or shows (TMDB's genre id).
    func genre(_ kind: String, _ id: Int) async throws -> [WatchCard] { try await get("/api/watch/genre?kind=\(kind)&genre=\(id)") }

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
        if colours.count >= 128 { colours.removeAll(keepingCapacity: true) }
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
        if logos.count >= 256 { logos.removeAll(keepingCapacity: true) }
        logos[key] = a.url
        return a.url
    }

    func season(_ id: Int, _ n: Int) async throws -> [WatchEpisode] { try await get("/api/watch/tv/\(id)/season/\(n)") }

    func next(_ id: Int, season: Int, episode: Int) async throws -> WatchEpisode {
        try await get("/api/watch/tv/\(id)/next?season=\(season)&episode=\(episode)")
    }

    // The version to play. client=web asks for the conversion token too, for
    // files Apple's player can't open (MKV), which Cue converts as it plays.
    // pick: a version picked from the version list (its id), played even if
    // the list was searched again since.
    func playAnswer(_ r: PlayRequest, option: Int, pick: String = "") async throws -> PlayAnswer {
        let path = r.kind == "tv" ? "/api/play/tmdb/tv/\(r.tmdbId)/\(r.season)/\(r.episode)" : "/api/play/tmdb/movie/\(r.tmdbId)"
        return try await get("\(path)?option=\(option)&client=web" + (pick.isEmpty ? "" : "&pick=\(pick)"))
    }

    // Every version found, in Play's order for this player, to pick from.
    func versions(_ r: PlayRequest, fresh: Bool = false) async throws -> VersionList {
        let path = r.kind == "tv" ? "/api/play/versions/tv/\(r.tmdbId)/\(r.season)/\(r.episode)" : "/api/play/versions/movie/\(r.tmdbId)"
        return try await get("\(path)?client=web" + (fresh ? "&fresh=1" : ""))
    }

    // This profile's Pick version myself (Streaming quality): Play shows the
    // version list first. Asked once every few minutes, so Play doesn't wait
    // on it each time.
    private var pickList: (profile: String, on: Bool, at: Date)?
    func pickVersionList() async -> Bool {
        if let k = pickList, k.profile == profileToken, Date().timeIntervalSince(k.at) < 120 { return k.on }
        struct Prefs: Decodable, Sendable { let pickVersion: String? }
        let asked = Task { () -> Bool? in
            guard let p: Prefs = try? await self.get("/api/profile/streaming") else { return nil }
            return p.pickVersion == "list"
        }
        let timeout = Task { try? await Task.sleep(for: .seconds(2)); asked.cancel() }
        let on = await asked.value
        timeout.cancel()
        guard let on else { return pickList?.on ?? false }
        pickList = (profileToken, on, Date())
        return on
    }

    func keepPickVersion(_ on: Bool) { pickList = (profileToken, on, Date()) }

    // The setting as last asked (no waiting): false when it hasn't been.
    var pickVersionListKnown: Bool { pickList?.profile == profileToken && pickList?.on == true }

    // A title's page looks ahead: the server finds the version Play will
    // use and opens its link now (for this player, as playAnswer asks), so
    // Play then answers at once. Nothing comes back.
    func lookAhead(kind: String, tmdbId: Int, season: Int, episode: Int) {
        struct Nothing: Decodable, Sendable {}
        let path = kind == "tv" ? "/api/play/tmdb/tv/\(tmdbId)/\(season)/\(episode)" : "/api/play/tmdb/movie/\(tmdbId)"
        Task { let _: Nothing? = try? await get("\(path)?prefetch=answer&client=web") }
    }

    // A dismissed player can still be saving when the same title opens
    // again. Serialize all its episode writes in order, keeping each pending
    // position available for immediate resume in the same profile session.
    @Published var playbackChanges = 0

    private struct ProgressTitle: Hashable {
        let session: UUID
        let kind: String
        let tmdbId: Int
    }

    private struct ProgressKey: Hashable {
        let title: ProgressTitle
        let season: Int
        let episode: Int
    }

    private var pendingProgress: [ProgressKey: (id: UUID, value: WatchProgress?)] = [:]
    private var progressTail: [ProgressTitle: (id: UUID, task: Task<Void, Error>)] = [:]

    private func progressKey(_ r: PlayRequest) -> ProgressKey {
        let title = ProgressTitle(session: sessionID, kind: r.kind, tmdbId: r.tmdbId)
        return ProgressKey(title: title, season: r.season, episode: r.episode)
    }

    func progress(_ r: PlayRequest) async -> WatchProgress? {
        if let pending = pendingProgress[progressKey(r)] { return pending.value }
        return try? await get("/api/watch/progress/\(r.kind)/\(r.tmdbId)?season=\(r.season)&episode=\(r.episode)")
    }

    func convertInfo(_ token: String) async throws -> ConvertInfo { try await get("/api/play/convert?u=\(query(token))") }

    // Copied video starts at a preceding keyframe. Keep the requested
    // time in the HLS address, but use this actual time for the player clock.
    func convertStart(_ token: String, seconds: Int) async -> Double {
        struct Reply: Decodable { let start: Double }
        let requested = Double(seconds)
        let path = "/api/play/convert/start?u=\(query(token))&t=\(seconds)&apple=1&hls=1"
        guard let result: Reply = try? await get(path),
              result.start >= 0, result.start <= requested + 0.05 else { return requested }
        return result.start
    }

    func saveProgress(_ r: PlayRequest, position: Double, duration: Double, refresh: Bool) {
        let key = progressKey(r)
        // Drop periodic samples on a slow connection, never a final write.
        guard refresh || pendingProgress[key] == nil else { return }
        // Mirror internal/watch.Progress.Finished while the PUT is pending.
        let fraction = position / duration
        let finished = fraction >= 0.92 || (r.kind == "movie" && duration >= 3600 && fraction >= 0.90 && duration - position <= 600)
        let value = WatchProgress(position: position, duration: duration, finished: finished)
        _ = queueProgress(key, value: value, refresh: refresh, playback: true)
    }

    // Marking an episode by hand shares the player's write order. A nil
    // position removes it. The UI awaits the change so it can report errors.
    func setEpisodeWatched(_ id: Int, season: Int, episode: Int, runtime: Int?, _ on: Bool) async throws {
        let title = ProgressTitle(session: sessionID, kind: "tv", tmdbId: id)
        let key = ProgressKey(title: title, season: season, episode: episode)
        let secs = Double(max(runtime ?? 0, 1)) * 60
        let value = on ? WatchProgress(position: secs, duration: secs, finished: true) : nil
        try await queueProgress(key, value: value, refresh: true, playback: false).value
    }

    private func queueProgress(_ key: ProgressKey, value: WatchProgress?, refresh: Bool, playback: Bool) -> Task<Void, Error> {
        let title = key.title
        let previous = progressTail[title]?.task
        let id = UUID()
        pendingProgress[key] = (id, value)
        let task = Task<Void, Error> { [weak self] in
            // A failed write must not block the next one.
            _ = try? await previous?.value
            guard let self else { throw CancellationError() }
            defer {
                if self.pendingProgress[key]?.id == id { self.pendingProgress[key] = nil }
                if self.progressTail[title]?.id == id { self.progressTail[title] = nil }
            }
            guard self.sessionID == title.session else { throw CancellationError() }
            if let value {
                let body: [String: Any] = ["kind": title.kind, "tmdbId": title.tmdbId, "season": key.season,
                                           "episode": key.episode, "position": value.position, "duration": value.duration]
                let _: Empty? = try await self.send("PUT", "/api/watch/progress", body: body)
            } else {
                let path = "/api/watch/progress/tv/\(title.tmdbId)?season=\(key.season)&episode=\(key.episode)"
                let _: Empty? = try await self.send("DELETE", path, body: nil)
            }
            if refresh, self.sessionID == title.session {
                self.homeChanges += 1
                if playback { self.playbackChanges += 1 }
            }
        }
        progressTail[title] = (id, task)
        return task
    }

    func setInList(_ kind: String, _ id: Int, _ on: Bool) async throws {
        let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/watch/list/\(kind)/\(id)", body: nil)
        homeChanges += 1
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
    func setRemind(_ kind: String, _ id: Int, _ on: Bool, session: UUID) async -> Bool {
        guard stage == .ready, session == sessionID else { return false }
        do {
            let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/watch/remind/\(kind)/\(id)", body: nil)
            guard session == sessionID else { return false }
            homeChanges += 1
            if !on { catalog.dismissRelease(kind, id) }
            say(on ? "Reminder set." : "Reminder dismissed.")
            return true
        } catch {
            if session == sessionID { say("Couldn’t update the reminder. Try again.") }
            return false
        }
    }

    // Tells this profile when an episode not out yet can be watched (or stops).
    func setEpisodeNotify(_ id: Int, _ season: Int, _ episode: Int, _ on: Bool, session: UUID) async -> Bool {
        guard stage == .ready, session == sessionID else { return false }
        do {
            let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/watch/notify/tv/\(id)/\(season)/\(episode)", body: nil)
            guard session == sessionID else { return false }
            say(on ? "We’ll tell you when it’s ready to watch." : "Notification off.")
            return true
        } catch {
            if session == sessionID { say("Couldn’t update that. Try again.") }
            return false
        }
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

    // Hides a channel from every list (it waits under Hidden), or shows it again.
    func setHidden(_ id: String, _ on: Bool) async throws {
        let _: Empty? = try await send(on ? "PUT" : "DELETE", "/api/live/hidden/\(escape(id))", body: nil)
    }

    // This profile's Favorites in the order given.
    func setFavoriteOrder(_ ids: [String]) async throws {
        let _: Empty? = try await send("PUT", "/api/live/favorites-order", body: ["ids": ids])
    }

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

    func get<T: Decodable & Sendable>(_ path: String) async throws -> T { try await send("GET", path, body: nil) }

    private func request(_ method: String, _ path: String, body: [String: Any]?) throws -> URLRequest {
        guard let u = url(path) else { throw CueError(message: "That server address doesn't look right.") }
        let longRequest = path.hasPrefix("/api/play/tmdb/") || (path == "/api/watch/ask" && method == "POST")
        var req = URLRequest(url: u, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: longRequest ? 95 : 30)
        req.httpMethod = method
        req.setValue(Self.userAgent, forHTTPHeaderField: "User-Agent")
        if !profileToken.isEmpty && !path.hasPrefix("/api/auth/") {
            req.setValue(profileToken, forHTTPHeaderField: "X-Cue-Profile")
        }
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        return req
    }

    private func checkStatus(_ code: Int, path: String, data: Data) throws {
        try Task.checkCancellation()
        guard !(200..<300).contains(code) else { return }
        let msg = (try? JSONDecoder().decode(Problem.self, from: data))?.error
        if code == 401 && path != "/api/auth/login" {
            clearProfile()
            stage = .signIn
        } else if HomeStream.needsProfile(status: code, message: msg) {
            switchProfile()
        }
        throw CueError(message: msg ?? "Cue answered \(code).", code: code)
    }

    func send<T: Decodable & Sendable>(_ method: String, _ path: String, body: [String: Any]?) async throws -> T {
        try Task.checkCancellation()
        let identity = sessionID
        let req = try request(method, path, body: body)
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch {
            guard !Task.isCancelled, identity == sessionID else { throw CancellationError() }
            throw CueError(message: "Couldn't reach Cue at \(server).")
        }
        guard identity == sessionID else { throw CancellationError() }
        try checkStatus((resp as? HTTPURLResponse)?.statusCode ?? 0, path: path, data: data)
        if T.self == Empty?.self || data.isEmpty || data == Data("null".utf8) {
            if let none = Empty?.none as? T { return none }
        }
        let decoded = await replies.read(T.self, from: data)
        // The user may have left this screen or switched profiles while
        // the response was waiting its turn to decode.
        guard !Task.isCancelled, identity == sessionID else { throw CancellationError() }
        guard let decoded else { throw CueError(message: "Couldn't read Cue's answer.") }
        return decoded
    }
}

struct Empty: Decodable {}
struct Problem: Decodable { let error: String }
struct Me: Decodable { let username: String?; let twoStep: Bool?; var ticket: String? = nil }
struct Picked: Decodable {
    let token: String
    let profile: Profile
}

// Home, Movies and Shows share one in-memory request and one complete
// snapshot. Only catalog observers redraw as rows arrive.
@MainActor
final class HomeCatalog: ObservableObject {
    @Published private(set) var home: WatchHome?
    @Published private(set) var problem: String?
    private var revision = -1
    private var completed: Date?
    private var worker: Task<Void, Never>?

    func dismissRelease(_ kind: String, _ id: Int) {
        home = home?.dismissingRelease(kind, id)
    }

    func fresh(revision: Int) -> WatchHome? {
        guard revision == self.revision, let completed, Date().timeIntervalSince(completed) < 45 else { return nil }
        return home
    }

    func refresh(_ cue: Cue, retry: Bool = false) {
        guard cue.stage == .ready else { return }
        let version = cue.homeChanges
        if !retry && revision == version && (worker != nil || fresh(revision: version) != nil) { return }
        worker?.cancel()
        revision = version
        completed = nil
        problem = nil
        let identity = cue.sessionID
        // A refresh must not collapse a complete, focused shelf to six cards.
        let canPreview = home == nil || home?.partial == true
        worker = Task { [weak self, weak cue] in
            guard let self, let cue else { return }
            defer { if !Task.isCancelled { self.worker = nil } }
            do {
                let final = try await cue.homeUpdates { frame in
                    guard !Task.isCancelled, identity == cue.sessionID, version == cue.homeChanges, canPreview else { return }
                    self.home = frame
                }
                guard !Task.isCancelled, identity == cue.sessionID, version == cue.homeChanges else { return }
                self.home = final
                self.completed = Date()
            } catch {
                guard !Task.isCancelled, identity == cue.sessionID, version == cue.homeChanges else { return }
                self.problem = error.localizedDescription
            }
        }
    }

    func pause() {
        worker?.cancel()
        worker = nil
    }

    func clear() {
        pause()
        completed = nil
        home = nil
        problem = nil
        revision = -1
    }
}
