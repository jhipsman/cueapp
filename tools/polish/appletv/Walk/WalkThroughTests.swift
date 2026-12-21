import XCTest

// Cue in the Apple TV simulator, driven with the Siri Remote's buttons as
// someone on the couch would, for the nightly polish run (tools/polish/
// appletv-walk.sh records the screen meanwhile). The same walk as the Fire
// TV one (android/app/src/androidTestTv/.../WalkThroughTest.kt): the sign-in
// screen, Home, the side menu and each place on it, into Browse, a service
// and a title and back, a title from Home, the Live TV guide and Search.
//
// It records; it doesn't judge. A screen that isn't there (yet) or a
// highlight that lands elsewhere gets an "unreached-..." screenshot and the
// walk goes on, so screens added to the app later just show up. Only the
// app stopping (a crash) fails the test.
//
// Each step is a line "<epoch> CueWalkThrough: step NN <name>" in
// $CUE_OUT/steps.txt, and each press a "press <button>" line, which
// sheets.mjs uses to cut the recording; each step's settled screen is
// $CUE_OUT/cue-shots/NN-<name>.png.
final class WalkThroughTests: XCTestCase {
    private let env = ProcessInfo.processInfo.environment
    private lazy var out = env["CUE_OUT"] ?? (NSTemporaryDirectory() + "cue-walk")
    private lazy var server = env["CUE_SERVER"] ?? "http://127.0.0.1:8899"
    private let remote = XCUIRemote.shared
    private let app = XCUIApplication()
    private var step = 0
    private let profileName = "Sam"

    override func setUp() {
        continueAfterFailure = true
        try? FileManager.default.createDirectory(atPath: out + "/cue-shots", withIntermediateDirectories: true)
    }

    // ---- Helpers ----

    private func note(_ line: String) {
        let text = String(format: "%.3f", Date().timeIntervalSince1970) + " CueWalkThrough: " + line
        print(text)
        let path = out + "/steps.txt"
        if let h = FileHandle(forWritingAtPath: path) {
            h.seekToEndOfFile()
            h.write(Data((text + "\n").utf8))
            h.closeFile()
        } else {
            FileManager.default.createFile(atPath: path, contents: Data((text + "\n").utf8))
        }
    }

    private static func slug(_ s: String) -> String {
        let parts = s.lowercased().components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        return parts.isEmpty ? "screen" : parts.joined(separator: "-")
    }

    private func shot(_ name: String) {
        step += 1
        let n = String(format: "%02d", step)
        note("step \(n) \(name)")
        let png = XCUIScreen.main.screenshot().pngRepresentation
        try? png.write(to: URL(fileURLWithPath: "\(out)/cue-shots/\(n)-\(Self.slug(name)).png"))
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = "\(n)-\(name)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func press(_ b: XCUIRemote.Button, _ times: Int = 1) {
        for _ in 0..<times {
            note("press \(Self.name(b))")
            remote.press(b)
            Thread.sleep(forTimeInterval: 0.35)
        }
    }

    private static func name(_ b: XCUIRemote.Button) -> String {
        switch b {
        case .up: return "up"
        case .down: return "down"
        case .left: return "left"
        case .right: return "right"
        case .select: return "select"
        case .menu: return "back"
        case .playPause: return "play-pause"
        case .home: return "home"
        default: return "button"
        }
    }

    private func pause(_ s: Double) { Thread.sleep(forTimeInterval: s) }

    // What has the highlight now ("" if nothing can be read).
    private func focused() -> String {
        let e = app.descendants(matching: .any).matching(NSPredicate(format: "hasFocus == true")).firstMatch
        return e.exists ? e.label : ""
    }

    // Waits for text on screen (part of it is enough); false if it never shows.
    @discardableResult
    private func see(_ text: String, timeout: Double = 12) -> Bool {
        let q = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
        return q.waitForExistence(timeout: timeout)
    }

    // Moves the highlight with a button until it rests on something whose
    // name has this text. If it never does, a screenshot says so and the
    // walk goes on.
    @discardableResult
    private func reach(_ text: String, _ b: XCUIRemote.Button, tries: Int = 8) -> Bool {
        for _ in 0...tries {
            if focused().localizedCaseInsensitiveContains(text) { return true }
            if tries == 0 { break }
            press(b)
        }
        if focused().localizedCaseInsensitiveContains(text) { return true }
        shot("unreached-\(text)")
        note("never reached \"\(text)\"; focused: \"\(focused())\"")
        return false
    }

    // Back pressed once too often (a screen that wasn't there) leaves Cue
    // for the Apple TV's home screen: come back and go on. A crash is
    // different: the app isn't running at all.
    private func stayInCue() {
        if app.state == .runningBackground || app.state == .runningBackgroundSuspended {
            note("left Cue with Back; opening it again")
            app.activate()
            pause(2)
        }
    }

    // The tour already seen, as the Fire TV walk sets it: otherwise its
    // first slide sits over Home, holds the highlight on Skip and the walk
    // can't reach the side menu (the nightly runs since Dec 20).
    private func signedInArguments(_ extra: [String] = []) -> [String] {
        ["-server", server, "-profileToken", "polish", "-profileName", profileName, "-accent", "#2DD4BF", "-tour.v1", "YES"] + extra
    }

    // ---- The walk ----

    func testWalkThroughTheApp() {
        // Signed out (a fresh install): the sign-in screen.
        app.launchArguments = []
        app.launch()
        pause(6)
        shot("sign-in")
        app.terminate()

        // Signed in, on a profile: Home.
        app.launchArguments = signedInArguments()
        app.launch()
        see("Continue Watching", timeout: 20)
        pause(1.5)
        shot("home")

        // Onto the side menu, then down it: each place shows as the highlight
        // rests on it (whatever places the menu has).
        press(.left, 3)
        pause(0.6)
        shot("side-menu")
        reach("Search", .up, tries: 3)
        var seen: [String] = []
        for _ in 0..<12 {
            let now = focused()
            if now.isEmpty || seen.contains(now) { break }
            seen.append(now)
            pause(1.2)
            shot(now.localizedCaseInsensitiveContains(profileName) ? "profile" : now)
            press(.down)
        }
        note("menu: \(seen)")

        // The profile's own page: into it.
        if reach(profileName, .down, tries: 0) {
            press(.right)
            pause(1)
            shot("profile-in")
            press(.menu)
        }
        stayInCue()

        // Into Browse, a service's page, a title from it, and Back twice.
        if reach("Browse", .up, tries: 10) {
            press(.right)
            pause(1)
            press(.up, 4)
            shot("browse-in")
            press(.down)
            press(.select)
            see("Netflix", timeout: 8)
            pause(1)
            shot("service-page")
            press(.select)
            pause(2)
            shot("title")
            press(.down, 3)
            pause(0.8)
            shot("title-more")
            press(.menu)
            pause(1)
            shot("back-to-service")
            press(.menu)
            pause(1)
            shot("back-to-browse")
            press(.menu) // to the menu
        }
        stayInCue()

        // Home again, into its rows and a title from there.
        if reach("Home", .up, tries: 10) {
            pause(1)
            shot("home-again")
            press(.right)
            press(.down, 2)
            pause(0.8)
            shot("home-rows")
            press(.select)
            pause(2)
            shot("title-from-home")
            press(.menu)
            pause(1)
            press(.menu) // to the menu
        }
        stayInCue()

        // The Live TV guide, moved through a little.
        if reach("Live TV", .down, tries: 6) {
            press(.right)
            pause(1.2)
            shot("live-guide")
            press(.down, 2)
            press(.right, 2)
            pause(0.8)
            shot("live-guide-moved")
            press(.menu)
        }
        stayInCue()

        // Search.
        if reach("Search", .up, tries: 8) {
            press(.right)
            pause(1)
            shot("search-in")
            press(.menu)
        }

        pause(1)
        XCTAssertNotEqual(app.state, .notRunning, "Cue stopped during the walk (a crash?)")
        note("end, app state \(app.state.rawValue)")
    }
}
