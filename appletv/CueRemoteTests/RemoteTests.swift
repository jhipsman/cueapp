import XCTest

// Run on the disposable tvOS simulator with tools/appletv/fake_cue.py.
// Exercise the real focus engine. Direct taps can bypass broken remote paths.
final class RemoteTests: XCTestCase {
    @MainActor
    func testMenuAndTitleRoundTrip() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The fixture runs on the simulator host.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-server", "http://127.0.0.1:8899", "-profileToken", "shots",
                               "-profileName", "Sam", "-profileId", "1", "-shot", "home"]
        app.launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        func expectFocus(_ id: String, label: String? = nil, line: UInt = #line) {
            let element: XCUIElement
            if let label {
                // The same fixture title can occur in more than one row.
                element = app.descendants(matching: .any)
                    .matching(NSPredicate(format: "identifier == %@ AND label BEGINSWITH %@", id, label)).firstMatch
            } else {
                element = app.buttons[id].firstMatch
            }
            let focused = NSPredicate { _, _ in element.exists && element.hasFocus }
            let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: element)], timeout: 8)
            if outcome != .completed {
                let actual = app.buttons.allElementsBoundByIndex.first(where: { $0.hasFocus })
                XCTFail("Expected \(id), found \(actual?.identifier ?? "no button")", line: line)
            }
        }

        func openAndReturn(_ id: String, _ label: String) {
            expectFocus(id, label: label)
            remote.press(.select)
            expectFocus("title.play")
            remote.press(.menu)
            expectFocus(id, label: label)
        }

        XCTAssertTrue(app.buttons["featured.play.movie"].waitForExistence(timeout: 20))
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
        for _ in 0..<3 { remote.press(.down) }
        expectFocus("settings.releases")
        #endif
    }

    @MainActor
    func testPlayerRemoteAndSubtitles() throws {
        #if !targetEnvironment(simulator)
        throw XCTSkip("The video fixture is simulator-only.")
        #else
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-server", "http://127.0.0.1:8899", "-profileToken", "shots",
                               "-profileName", "Sam", "-profileId", "1", "-shot", "home", "-nativePlayer", "NO"]
        app.launch()
        defer { app.terminate() }
        let remote = XCUIRemote.shared
        func expect(_ name: String, line: UInt = #line) {
            let button = app.buttons[name].firstMatch
            let focused = NSPredicate { _, _ in button.exists && button.hasFocus }
            let result = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: button)], timeout: 10)
            XCTAssertEqual(result, .completed, "Expected focus on " + name, line: line)
        }
        XCTAssertTrue(app.buttons["featured.play.movie"].waitForExistence(timeout: 20))
        if app.buttons["rail.Home"].hasFocus { remote.press(.select) }
        expect("featured.play.movie")
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.timeline"].waitForExistence(timeout: 15))
        remote.press(.playPause)
        expect("player.play")
        remote.press(.up)
        expect("player.timeline")
        remote.press(.right)
        XCTAssertTrue(app.staticTexts["Select to jump   ·   Back to cancel"].waitForExistence(timeout: 3))
        remote.press(.menu)
        expect("player.timeline")
        remote.press(.right)
        remote.press(.select)
        expect("player.timeline")
        remote.press(.down)
        expect("player.play")
        for control in ["rewind", "forward", "start", "tracks"] {
            remote.press(.right)
            expect("player." + control)
        }
        remote.press(.select)
        XCTAssertTrue(app.buttons["player.done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Subtitles"].waitForExistence(timeout: 5))
        remote.press(.menu)
        expect("player.tracks")
        remote.press(.menu)
        remote.press(.menu)
        expect("featured.play.movie")
        #endif
    }
}
