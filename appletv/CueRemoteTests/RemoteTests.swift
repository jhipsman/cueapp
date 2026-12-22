import XCTest

// Run on the disposable tvOS simulator with tools/appletv/fake_cue.py.
// Exercise the real focus engine. Direct taps can bypass broken remote paths.
final class RemoteTests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor private lazy var app = XCUIApplication()

    @MainActor
    private func launch(profile: String = "shots", overlays: Bool = false) {
        continueAfterFailure = false
        app.launchArguments = ["-server", "http://127.0.0.1:8899", "-profileToken", profile,
                               "-profileName", "Sam", "-profileId", "1", "-shot", "home", "-nativePlayer", "NO"]
        if overlays { app.launchArguments += ["-pinnedGame", "nfl-1", "-playerNotice", "YES"] }
        app.launch()
        let first = profile == "late-hero"
            ? app.descendants(matching: .any).matching(identifier: "poster.wide").firstMatch
            : app.buttons["featured.play.movie"]
        let home = app.buttons["rail.Home"]
        // A slow startup exposes the rail as a fallback. The preview is
        // intentionally hidden from accessibility until we enter it.
        let available = NSPredicate { _, _ in first.exists || (home.exists && home.hasFocus) }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: available, object: first)],
                                      timeout: 20), .completed, "Neither the Home menu nor its controls became available")
        if !first.exists && home.hasFocus { XCUIRemote.shared.press(.select) }
        XCTAssertTrue(first.waitForExistence(timeout: 12), "Home failed to expose its initial control")
    }

    @MainActor
    private func expectFocus(_ id: String, label: String? = nil, line: UInt = #line) {
        let element: XCUIElement
        if let label {
            // The same fixture title can occur in more than one row.
            element = app.descendants(matching: .any)
                .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", id, label)).firstMatch
        } else {
            element = app.buttons[id].firstMatch
        }
        let focused = NSPredicate { _, _ in
            guard element.exists && element.isEnabled else { return false }
            if element.hasFocus { return true }
            // After cancelling a pending entry, XCTest can lose the focus
            // flag. Only the focused 448 × 212 tile lifts to 475 × 225.
            // The next press must still open Top 10 or reach the next row.
            if id == "browse.top" || id == "browse.coming" || id == "browse.retry" {
                let frame = element.frame
                return frame.width >= 473 && frame.height >= 223
            }
            return false
        }
        let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: element)], timeout: 8)
        if outcome != .completed {
            let actual = app.buttons.allElementsBoundByIndex.first(where: { $0.hasFocus })
            var state = !element.exists ? "missing" : element.isEnabled ? "enabled" : "disabled"
            if element.exists { state += ", frame \(element.frame.integral)" }
            let context = app.buttons.allElementsBoundByIndex.prefix(6).map(\.identifier).joined(separator: " ")
            let expected = label.map { " " + $0 } ?? ""
            let name = actual?.label ?? ""
            let reel = name.hasPrefix("Reel ") ? " \(name)" : ""
            // The app's own menu state (debug builds), to tell a slow
            // simulator from a menu that stopped answering.
            let debug = app.staticTexts["debug.menu"].firstMatch
            let why = debug.exists ? " {\(debug.label)}" : ""
            XCTFail("Expected \(id)\(expected) (\(state)), found \(actual?.identifier ?? "no button")\(reel) in \(app.state) [\(context)]\(why)", line: line)
        }
    }

    // tvOS can report no focused button on the trailing actions even while
    // Select works. Their captions and highlights share the same FocusState.
    // Verify that state and exercise Select on each of those actions.
    @MainActor
    private func expectAction(_ control: String, label: String, hint: String, line: UInt = #line) {
        let button = app.buttons["player." + control]
        let caption = app.staticTexts[hint]
        expectSeparate(button, caption, line: line)
        XCTAssertTrue(button.isEnabled && app.frame.contains(button.frame), line: line)
        XCTAssertEqual(button.label, label, line: line)
        XCTAssertLessThan(button.frame.maxY, caption.frame.minY, line: line)
        XCTAssertFalse(app.buttons["player.done"].exists, line: line)
    }

    @MainActor
    private func expectSpeed(_ rate: String, line: UInt = #line) {
        expectAction("speed", label: "Playback speed, " + rate, hint: "Playback speed", line: line)
    }

    @MainActor
    private func focusedLabel(_ id: String, line: UInt = #line) -> String {
        let matches = app.descendants(matching: .any).matching(identifier: id)
        let focused = NSPredicate { _, _ in matches.allElementsBoundByIndex.contains { $0.hasFocus } }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: matches)],
                                      timeout: 8), .completed, "No focus in \(id)", line: line)
        let control = matches.allElementsBoundByIndex.first { $0.hasFocus }
        XCTAssertTrue(control?.isEnabled == true, line: line)
        return control?.label ?? ""
    }

    @MainActor
    private func poster(_ name: String, open: Bool = false, line: UInt = #line) {
        let remote = XCUIRemote.shared
        expectFocus("poster.standard", label: name, line: line)
        let control = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", "poster.standard", name)).firstMatch
        let viewport = app.frame
        let inside = NSPredicate { _, _ in
            control.isEnabled && !control.frame.isEmpty && viewport.contains(control.frame)
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: inside, object: control)],
                                      timeout: 4), .completed, "Offscreen poster \(name)", line: line)
        if open {
            remote.press(.select)
            expectFocus("title.play", line: line)
            XCTAssertTrue(app.staticTexts[name].waitForExistence(timeout: 5), "Wrong details for \(name)", line: line)
            remote.press(.menu)
            expectFocus("poster.standard", label: name, line: line)
        }
    }

    @MainActor
    private func startFromHome() {
        if app.buttons["rail.Home"].hasFocus { XCUIRemote.shared.press(.select) }
        expectFocus("featured.play.movie")
    }

    @MainActor
    private func menuFromHome(down presses: Int) {
        startFromHome()
        XCUIRemote.shared.press(.menu)
        expectFocus("rail.Home")
        for _ in 0..<presses { XCUIRemote.shared.press(.down) }
    }

    @MainActor
    private func holdBrowse(_ held: Bool) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8899/fixture/hold-browse")!)
        request.httpMethod = held ? "PUT" : "DELETE"
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
    }

    @MainActor
    private func expectBrowseWaiting() {
        let button = app.buttons["rail.Browse"]
        let pending = NSPredicate { _, _ in
            // A pending request belongs exclusively to the highlighted
            // item of the open menu. Updating its value can hide hasFocus.
            button.exists && button.isEnabled && button.frame.width > 300 && button.value as? String == "Loading"
        }
        let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: pending, object: button)], timeout: 3)
        XCTAssertEqual(result, .completed, "Expected loading Browse, got \(button.value as? String ?? "no value") \(button.frame)")
    }

    @MainActor
    private func enterGuide() {
        let remote = XCUIRemote.shared
        if !app.buttons["rail.Home"].hasFocus { remote.press(.menu) }
        expectFocus("rail.Home")
        // Move through Movies and Shows without waiting for their previews.
        for _ in 0..<3 { remote.press(.down) }
        expectFocus("rail.Live TV")
        remote.press(.select)
        expectFocus("live.favorites")
    }

    @MainActor
    private func expectSeparate(_ a: XCUIElement, _ b: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(a.waitForExistence(timeout: 5) && b.waitForExistence(timeout: 5), line: line)
        XCTAssertFalse(a.frame.isEmpty || b.frame.isEmpty || a.frame.intersects(b.frame),
                       "Overlapping or missing controls \(a.identifier) and \(b.identifier)", line: line)
    }
    #endif

    @MainActor
    func testLiveGuideAndFailedChannelReturn() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The channel outage is simulator-only.")
        #else
        launch(profile: "guide-shots")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        enterGuide()
        // From the lists on the left, right goes into the guide.
        remote.press(.right)
        expectFocus("live.channel.1")
        remote.press(.down)
        expectFocus("live.channel.3")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Fixture channel unavailable"].waitForExistence(timeout: 15))
        expectFocus("player.retry")
        remote.press(.right)
        expectFocus("player.back")
        remote.press(.select)
        expectFocus("live.channel.3")
        remote.press(.up)
        expectFocus("live.channel.1")
        remote.press(.menu)
        expectFocus("rail.Live TV")
        #endif
    }

    @MainActor
    func testMultiviewAudioFollowsFocus() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The two local channel streams are simulator-only.")
        #else
        launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        enterGuide()
        // Down the lists (Favorites, Recent when there is one, All and the
        // fixture's categories) to Multiview after them.
        for _ in 0..<14 where !app.buttons["live.multiview"].hasFocus { remote.press(.down) }
        expectFocus("live.multiview")
        remote.press(.select)
        let first = app.buttons["multiview.tile.0"], second = app.buttons["multiview.tile.1"]
        func checkSound(_ heard: XCUIElement, _ silent: XCUIElement, line: UInt = #line) {
            let switched = NSPredicate { _, _ in
                heard.value as? String == "Sound on" && silent.value as? String == "Muted"
            }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: switched, object: heard)], timeout: 15)
            XCTAssertEqual(result, .completed, "Expected only \(heard.identifier) to have sound", line: line)
        }
        expectFocus("multiview.tile.0")
        expectSeparate(first, second)
        checkSound(first, second)
        remote.press(.right)
        expectFocus("multiview.tile.1")
        checkSound(second, first)
        remote.press(.left)
        expectFocus("multiview.tile.0")
        checkSound(first, second)
        remote.press(.menu)
        expectFocus("live.multiview")
        #endif
    }

    @MainActor
    func testMenuAndTitleRoundTrip() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared

        func openAndReturn(_ id: String, _ label: String) {
            expectFocus(id, label: label)
            remote.press(.select)
            expectFocus("title.play")
            remote.press(.menu)
            expectFocus(id, label: label)
        }

        if !app.buttons["rail.Home"].hasFocus { remote.press(.menu) }
        expectFocus("rail.Home")
        remote.press(.select)
        expectFocus("featured.play.movie")
        remote.press(.down)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.right)
        openAndReturn("poster.wide", "Signal Fire")
        remote.press(.menu)
        expectFocus("rail.Home")
        remote.press(.down)
        expectFocus("rail.Movies")
        remote.press(.down)
        expectFocus("rail.Shows")
        remote.press(.right)
        expectFocus("featured.play.tv")
        remote.press(.right)
        expectFocus("featured.list")
        remote.press(.right)
        expectFocus("featured.info")
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.menu)
        expectFocus("featured.info")
        remote.press(.left)
        expectFocus("featured.list")
        remote.press(.left)
        expectFocus("featured.play.tv")
        remote.press(.down)
        openAndReturn("poster.wide", "Paper Moons")
        remote.press(.down)
        expectFocus("poster.wide", label: "Quiet Hours")
        remote.press(.down)
        expectFocus("poster.standard", label: "Northbound")
        remote.press(.right)
        openAndReturn("poster.standard", "Copper Sky")
        remote.press(.menu)
        expectFocus("rail.Shows")
        remote.press(.up)
        expectFocus("rail.Movies")
        remote.press(.select)
        expectFocus("featured.play.movie")
        remote.press(.left)
        expectFocus("rail.Movies")
        remote.press(.up)
        expectFocus("rail.Home")
        remote.press(.up)
        expectFocus("rail.Search")
        remote.press(.select)
        expectFocus("search.ask")
        expectSeparate(app.buttons["search.ask"], app.textFields["search.field"])
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["ask.heading"].waitForExistence(timeout: 5))
        remote.press(.menu)
        expectFocus("search.ask")
        remote.press(.menu)
        expectFocus("rail.Search")
        for page in ["Home", "Movies", "Shows", "Live TV", "Sports", "Browse", "Profile"] {
            remote.press(.down)
            expectFocus("rail." + page)
        }
        remote.press(.select)
        expectFocus("settings.account")
        remote.press(.down)
        expectFocus("settings.playback")
        remote.press(.select)
        expectFocus("settings.subtitles")
        expectSeparate(app.buttons["settings.playback"], app.buttons["settings.subtitles"])
        for _ in 0..<3 { remote.press(.down) }
        expectFocus("settings.releases")
        let release = app.buttons["settings.releases"]
        let original = release.value as? String
        XCTAssertTrue(original == "On" || original == "Off")
        remote.press(.select)
        XCTAssertEqual(release.value as? String, original == "On" ? "Off" : "On")
        remote.press(.select)
        XCTAssertEqual(release.value as? String, original)
        remote.press(.menu)
        expectFocus("settings.playback")
        remote.press(.menu)
        expectFocus("rail.Profile")
        #endif
    }

    @MainActor
    func testBrowseServiceRowsAndFilmSeries() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch(profile: "shelf-shots")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        menuFromHome(down: 5)
        expectFocus("rail.Browse")
        remote.press(.select)
        expectFocus("browse.top")
        remote.press(.down)
        let service = focusedLabel("browse.service")
        remote.press(.select)
        poster("Reel 01")
        remote.press(.right)
        remote.press(.right)
        poster("Reel 03", open: true)
        for _ in 0..<5 { remote.press(.down) }
        let last = focusedLabel("poster.standard")
        XCTAssertTrue(["Reel 101", "Reel 102", "Reel 103", "Reel 104"].contains(last), "Missed last service row, on \(last)")
        poster(last, open: true)
        for _ in 0..<5 { remote.press(.up) }
        poster("Reel 03")
        remote.press(.menu)
        expectFocus("browse.service", label: service)
        remote.press(.down)
        _ = focusedLabel("browse.collection")
        remote.press(.down)
        let series = focusedLabel("browse.series")
        remote.press(.select)
        poster("Reel 131")
        remote.press(.down)
        poster("Reel 137")
        remote.press(.down)
        poster("Reel 143", open: true)
        remote.press(.menu)
        expectFocus("browse.series", label: series)
        #endif
    }

    @MainActor
    func testDeepTitleRowsAndHorizontalReturn() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch(profile: "shelf-shots")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        menuFromHome(down: 1)
        expectFocus("rail.Movies")
        remote.press(.select)
        expectFocus("featured.play.movie")
        remote.press(.down)
        expectFocus("poster.wide", label: "Signal Fire")
        remote.press(.down)
        poster("Reel 01")
        for _ in 0..<8 { remote.press(.right) }
        poster("Reel 09", open: true)
        remote.press(.down)
        poster("Reel 21", open: true)
        remote.press(.up)
        poster("Reel 09", open: true)
        remote.press(.menu)
        expectFocus("rail.Movies")
        remote.press(.right)
        poster("Reel 09")
        // Switching tabs recreates the page. Movies and Shows must keep
        // their own positions, including an initially offscreen link.
        remote.press(.menu)
        expectFocus("rail.Movies")
        remote.press(.down)
        expectFocus("rail.Shows")
        remote.press(.select)
        expectFocus("featured.play.tv")
        remote.press(.menu)
        expectFocus("rail.Shows")
        remote.press(.up)
        expectFocus("rail.Movies")
        remote.press(.select)
        poster("Reel 09", open: true)
        for _ in 0..<5 { remote.press(.down) }
        poster("Reel 101", open: true)
        remote.press(.down)
        poster("Reel 121")
        remote.press(.right)
        poster("Reel 122", open: true)
        for _ in 0..<6 { remote.press(.up) }
        poster("Reel 09", open: true)
        #endif
    }

    @MainActor
    func testTitleRowsOpenEpisodesPeopleAndRelatedTitles() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.down)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.down)
        remote.press(.left)
        expectFocus("title.season.1")
        remote.press(.select)
        XCTAssertTrue(app.buttons["episode.1.1"].waitForExistence(timeout: 8))
        remote.press(.down)
        expectFocus("episode.1.1")
        remote.press(.right)
        expectFocus("episode.1.2")
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expectFocus("player.play")
        XCTAssertEqual(app.staticTexts["player.episode"].label, "S1:E2 · Episode 2")
        remote.press(.menu)
        remote.press(.menu)
        expectFocus("episode.1.2")
        remote.press(.down)
        let actor = focusedLabel("title.cast")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["Known For"].waitForExistence(timeout: 8))
        XCTAssertEqual(app.staticTexts["person.heading"].label, actor)
        remote.press(.menu)
        expectFocus("title.cast", label: actor)
        remote.press(.down)
        let related = focusedLabel("poster.standard")
        remote.press(.select)
        expectFocus("title.play")
        XCTAssertTrue(app.staticTexts[related].waitForExistence(timeout: 5))
        remote.press(.menu)
        expectFocus("poster.standard", label: related)
        remote.press(.menu)
        expectFocus("poster.wide", label: "Paper Moons")
        #endif
    }

    @MainActor
    func testResumeBeforeFeaturedTitleArrives() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch(profile: "late-hero")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        // The server won't send the hero until this exact title opens.
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.right)
        expectFocus("poster.wide", label: "Signal Fire")
        XCTAssertFalse(app.buttons["featured.play.movie"].exists)
        remote.press(.select)
        expectFocus("title.play")
        XCTAssertTrue(app.staticTexts["Signal Fire"].waitForExistence(timeout: 5))
        remote.press(.menu)
        expectFocus("poster.wide", label: "Signal Fire")
        XCTAssertTrue(app.buttons["featured.play.movie"].waitForExistence(timeout: 8))
        remote.press(.left)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.select)
        expectFocus("title.play")
        #endif
    }

    @MainActor
    func testResumeShelfSurvivesInsertedRowsAndDuplicateMovie() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch(profile: "refresh-shelves")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.down)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.right)
        expectFocus("poster.wide", label: "Signal Fire")
        // Loading this title releases the final Home response, which
        // inserts a second copy in Out now above the current row.
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.menu)
        expectFocus("poster.wide", label: "Signal Fire")
        remote.press(.down)
        expectFocus("poster.wide", label: "Quiet Hours")
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.menu)
        expectFocus("poster.wide", label: "Quiet Hours")
        remote.press(.up)
        expectFocus("poster.wide", label: "Signal Fire")
        remote.press(.left)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.select)
        expectFocus("title.play")
        #endif
    }

    @MainActor
    func testMovePastLoadingBrowseAndScrollSettings() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        try await holdBrowse(true)
        launch(profile: "slow-menu")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        menuFromHome(down: 5)
        expectFocus("rail.Browse")
        remote.press(.select)
        expectBrowseWaiting()
        remote.press(.down)
        expectFocus("rail.Profile")
        try await holdBrowse(false)
        expectFocus("rail.Profile")
        remote.press(.right)
        expectFocus("settings.account")
        remote.press(.right)
        expectFocus("settings.switch")
        remote.press(.down)
        expectFocus("settings.manage")
        remote.press(.select) // QR code expands the panel past one screen
        remote.press(.down)
        expectFocus("settings.server")
        remote.press(.down)
        expectFocus("settings.signout")
        XCTAssertTrue(app.frame.contains(app.buttons["settings.signout"].frame))
        remote.press(.left)
        expectFocus("settings.account")
        remote.press(.down)
        expectFocus("settings.playback")
        remote.press(.right)
        expectFocus("settings.subtitles")
        for _ in 0..<3 { remote.press(.down) }
        expectFocus("settings.releases")
        remote.press(.left)
        expectFocus("settings.playback")
        remote.press(.down)
        expectFocus("settings.about")
        remote.press(.select)
        expectFocus("settings.tour")
        remote.press(.menu)
        expectFocus("settings.about")
        remote.press(.menu)
        expectFocus("rail.Profile")
        #endif
    }

    @MainActor
    func testCancelBrowseThenEnterAndOpenSports() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        try await holdBrowse(true)
        launch(profile: "slow-menu")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        menuFromHome(down: 5)
        expectFocus("rail.Browse")
        remote.press(.right)
        expectBrowseWaiting()
        remote.press(.menu)
        // tvOS sometimes omits hasFocus when only the button's value
        // changes. Verify the open rail and the very next Select instead.
        let browse = app.buttons["rail.Browse"]
        let cancelled = NSPredicate { _, _ in
            browse.exists && browse.isEnabled && browse.frame.width > 300 && browse.value as? String != "Loading"
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: cancelled, object: browse)],
                                      timeout: 3), .completed)
        XCTAssertEqual(app.state, .runningForeground)
        remote.press(.select)
        expectBrowseWaiting()
        try await holdBrowse(false)
        expectFocus("browse.top")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["top.heading"].waitForExistence(timeout: 6))
        remote.press(.menu)
        expectFocus("browse.top")
        remote.press(.right)
        expectFocus("browse.coming")
        remote.press(.menu)
        expectFocus("rail.Browse")
        remote.press(.up)
        expectFocus("rail.Sports")
        remote.press(.right)
        expectFocus("sports.featured")
        remote.press(.down)
        remote.press(.select)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label CONTAINS %@",
                                                            "sports.availability", "on espn")).firstMatch.waitForExistence(timeout: 5))
        remote.press(.menu)
        expectFocus("rail.Sports")
        #endif
    }

    @MainActor
    func testFailedBrowseAndSearchFromBottomOfMenu() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        launch(profile: "retry-menu", overlays: true)
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        menuFromHome(down: 5)
        expectFocus("rail.Browse")
        remote.press(.select)
        let retry = app.buttons["browse.retry"]
        XCTAssertTrue(retry.waitForExistence(timeout: 8))
        expectFocus("browse.retry")
        XCTAssertTrue(retry.isEnabled && app.frame.contains(retry.frame))
        // Only a working Select on Try Again can expose the first tile.
        remote.press(.select)
        expectFocus("browse.top")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["top.heading"].waitForExistence(timeout: 6))
        remote.press(.menu)
        expectFocus("browse.top")
        remote.press(.menu)
        expectFocus("rail.Browse")
        remote.press(.down)
        expectFocus("rail.Profile")
        for _ in 0..<7 { remote.press(.up) }
        expectFocus("rail.Search")
        remote.press(.right)
        expectFocus("search.ask")
        let field = app.textFields["search.field"]
        expectSeparate(app.buttons["search.ask"], field)
        expectSeparate(app.descendants(matching: .any)["score.teams"], field)
        remote.press(.right)
        let selected = NSPredicate { _, _ in field.exists && field.hasFocus }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: selected, object: field)],
                                      timeout: 5), .completed)
        remote.press(.left)
        expectFocus("search.ask")
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["ask.heading"].waitForExistence(timeout: 5))
        remote.press(.menu)
        expectFocus("search.ask")
        #endif
    }

    @MainActor
    func testPlayerRemoteAndSubtitles() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The video fixture is simulator-only.")
        #else
        launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expectFocus("player.play")
        expectSeparate(app.buttons["player.timeline"], app.buttons["player.play"])
        expectSeparate(app.buttons["player.play"], app.buttons["player.rewind"])
        remote.press(.up)
        expectFocus("player.timeline")
        remote.press(.right)
        XCTAssertTrue(app.staticTexts["Select to jump   ·   Back to cancel"].waitForExistence(timeout: 3))
        remote.press(.menu)
        expectFocus("player.timeline")
        remote.press(.right)
        remote.press(.select)
        expectFocus("player.timeline")
        remote.press(.down)
        expectFocus("player.play")
        for control in ["rewind", "forward", "start", "tracks"] {
            remote.press(.right)
            expectFocus("player." + control)
        }
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Subtitles"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["player.subtitle.0"].waitForExistence(timeout: 8),
                      "The player did not offer the embedded English subtitle track")
        XCTAssertTrue(app.staticTexts["Subtitle style"].exists, "The panel did not offer subtitle timing, size and background")
        XCTAssertTrue(app.buttons["player.subtitleLater"].exists)
        XCTAssertTrue(app.buttons["player.subtitleSize.small"].exists)
        remote.press(.menu)
        expectFocus("player.tracks")
        remote.press(.right)
        expectSpeed("1×")
        expectSeparate(app.buttons["player.tracks"], app.buttons["player.speed"])
        remote.press(.select)
        expectFocus("player.rate.100")
        remote.press(.right)
        expectFocus("player.rate.125")
        remote.press(.select)
        expectSpeed("1.25×")
        remote.press(.left)
        expectFocus("player.tracks")
        remote.press(.right)
        expectSpeed("1.25×")
        remote.press(.select)
        expectFocus("player.rate.125")
        remote.press(.left)
        expectFocus("player.rate.100")
        remote.press(.menu)
        expectSpeed("1.25×")
        let position = try XCTUnwrap(app.buttons["player.timeline"].value as? String)
        remote.press(.right)
        expectAction("version", label: "Other version · Playing 1 of 2", hint: "Other version · Playing 1 of 2")
        remote.press(.select)
        let replacement = app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@",
                                                           "player.version", "Other version · Playing 2 of 2")).firstMatch
        XCTAssertTrue(replacement.waitForExistence(timeout: 15), "Other version never switched to the second source")
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        expectFocus("player.play")
        XCTAssertEqual(app.buttons["player.play"].label, "Play", "Changing version resumed a paused movie")
        XCTAssertEqual(app.buttons["player.timeline"].value as? String, position)
        XCTAssertEqual(app.buttons["player.speed"].label, "Playback speed, 1.25×")
        remote.press(.menu)
        remote.press(.menu)
        expectFocus("featured.play.movie")
        #endif
    }

    @MainActor
    func testEpisodeChange() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The series is simulator-only.")
        #else
        launch(overlays: true)
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.down)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expectFocus("player.play")
        let episode = app.staticTexts["player.episode"]
        expectSeparate(app.staticTexts["player.title"], episode)
        XCTAssertEqual(episode.label, "S2:E4")
        let score = app.descendants(matching: .any).matching(identifier: "player.score").firstMatch
        let notice = app.staticTexts["player.notice"]
        XCTAssertTrue(score.waitForExistence(timeout: 12), "Missing the pinned score on the paused episode")
        XCTAssertTrue(score.label.contains("Bills") && score.label.contains("Chiefs"),
                      "The pinned score is missing a team")
        XCTAssertTrue(notice.waitForExistence(timeout: 5), "Missing the live reminder on the paused episode")
        expectSeparate(app.staticTexts["player.title"], score)
        expectSeparate(episode, notice)
        expectSeparate(score, notice)
        expectSeparate(notice, app.buttons["player.timeline"])
        XCTAssertLessThan(notice.frame.maxY, app.buttons["player.timeline"].frame.minY)
        for control in ["rewind", "forward", "start", "episodes"] {
            remote.press(.right)
            expectFocus("player." + control)
        }
        remote.press(.select)
        XCTAssertTrue(app.staticTexts["NOW PLAYING"].waitForExistence(timeout: 8))
        XCTAssertFalse(notice.exists, "A reminder covered the episode menu")
        XCTAssertFalse(score.exists, "A pinned score covered the episode menu")
        remote.press(.menu)
        expectFocus("player.episodes")
        expectSeparate(score, notice)
        remote.press(.right)
        expectFocus("player.tracks")
        remote.press(.right)
        expectSpeed("1×")
        remote.press(.right)
        expectAction("version", label: "Other version · Playing 1 of 2", hint: "Other version · Playing 1 of 2")
        remote.press(.right)
        expectAction("next", label: "Next episode", hint: "Episode 5")
        remote.press(.select)
        let next = app.staticTexts.matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@",
                                                         "player.episode", "S2:E5")).firstMatch
        XCTAssertTrue(next.waitForExistence(timeout: 15), "Next Episode never switched to S2:E5")
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expectFocus("player.play")
        XCTAssertEqual(episode.label, "S2:E5 · Episode 5")
        remote.press(.menu)
        remote.press(.menu)
        expectFocus("title.play")
        remote.press(.menu)
        expectFocus("poster.wide", label: "Paper Moons")
        #endif
    }

    @MainActor
    func testFailedStartAndRetry() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The playback failure is simulator-only.")
        #else
        launch(profile: "retry-shots")
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.retry"].waitForExistence(timeout: 15),
                      "Missing Retry after the simulated outage. Timeline visible: \(app.buttons["player.timeline"].exists)")
        XCTAssertTrue(app.staticTexts["Fixture stream unavailable"].exists, "Expected the local fixture's outage message")
        expectFocus("player.retry")
        remote.press(.right)
        expectFocus("player.back")
        remote.press(.left)
        expectFocus("player.retry")
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expectFocus("player.play")
        remote.press(.menu)
        remote.press(.menu)
        expectFocus("featured.play.movie")
        #endif
    }

    @MainActor
    func testReleaseReminderDismissal() async throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The reminder fixture is simulator-only.")
        #else
        // Seed the synthetic reminder for retries and repeated local runs.
        var request = URLRequest(url: URL(string: "http://127.0.0.1:8899/api/watch/remind/movie/102")!)
        request.httpMethod = "PUT"
        request.setValue("shots", forHTTPHeaderField: "X-Cue-Profile")
        let (_, response) = try await URLSession.shared.data(for: request)
        XCTAssertEqual((response as? HTTPURLResponse)?.statusCode, 200)
        launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        startFromHome()
        remote.press(.down)
        expectFocus("poster.wide", label: "Paper Moons")
        remote.press(.right)
        expectFocus("poster.wide", label: "Signal Fire")
        remote.press(.select)
        expectFocus("title.play")
        remote.press(.right)
        expectFocus("title.dismissReminder")
        remote.press(.select)
        expectFocus("title.play")
        XCTAssertFalse(app.buttons["title.dismissReminder"].exists)
        remote.press(.menu)
        // Removing a release notice must leave Continue Watching intact.
        expectFocus("poster.wide", label: "Signal Fire")
        remote.press(.select)
        expectFocus("title.play")
        XCTAssertFalse(app.buttons["title.dismissReminder"].exists)
        #endif
    }
}
