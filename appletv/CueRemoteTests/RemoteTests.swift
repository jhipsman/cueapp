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
        func expectFocus(_ id: String, line: UInt = #line) {
            let element = app.buttons[id].firstMatch
            let focused = NSPredicate { _, _ in element.exists && element.hasFocus }
            let outcome = XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: focused, object: element)], timeout: 8)
            if outcome != .completed {
                let actual = app.buttons.allElementsBoundByIndex.first(where: { $0.hasFocus })
                XCTFail("Expected \(id), found \(actual?.identifier ?? "no button")", line: line)
            }
        }

        XCTAssertTrue(app.buttons["featured.play.movie"].waitForExistence(timeout: 20))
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
        remote.press(.menu)
        expectFocus("rail.Shows")
        remote.press(.up)
        expectFocus("rail.Movies")
        remote.press(.select)
        expectFocus("featured.play.movie")
        remote.press(.left)
        expectFocus("rail.Movies")
        #endif
    }
}
