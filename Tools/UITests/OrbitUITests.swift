import XCTest
final class OrbitUITests: XCTestCase {
    @MainActor func testActiveTimeAndHistoricalPulse() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"com.example.OrbitRing")
        app.launch()
        let active = app.buttons.matching(NSPredicate(format:"label CONTAINS[c] 'Active time'")).firstMatch
        XCTAssertTrue(active.waitForExistence(timeout:6))
        active.tap()
        XCTAssertTrue(app.buttons["7 days"].waitForExistence(timeout:4))
        app.buttons["7 days"].tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format:"label BEGINSWITH 'Goal met on'")).firstMatch.waitForExistence(timeout:4))
        app.tabBars.buttons["Overview"].tap()
        app.buttons["Pulse"].tap()
        app.otherElements["Heart rate"].coordinate(withNormalizedOffset:CGVector(dx:0.24,dy:0.4)).tap()
        XCTAssertTrue(app.staticTexts["Daily average"].waitForExistence(timeout:4))
    }
    @MainActor func testSmoke() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"com.example.OrbitRing")
        app.launch()
        XCTAssertTrue(app.buttons["Movement"].waitForExistence(timeout:6))
        app.buttons["Pulse"].tap()
        app.buttons["Sleep"].tap()
        app.buttons["Open Sleep trends"].tap()
        app.buttons["7 nights"].tap()
        app.buttons["30 nights"].tap()
        app.buttons["1 night"].tap()
        app.buttons["Previous recorded night"].tap()
        app.buttons["Next recorded night"].tap()
        app.tabBars.buttons["Ring"].tap()
        app.buttons["Tracking intervals"].tap()
        app.swipeUp()
        app.tabBars.buttons["Overview"].tap()
        app.buttons["Movement"].tap()
    }
    @MainActor func testHitTargets() {
        let app = XCUIApplication(bundleIdentifier:"com.example.OrbitRing")
        app.launch()
        XCTAssertTrue(app.buttons["Movement"].waitForExistence(timeout:6))
        func near(_ button: XCUIElement) {
            button.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
                .withOffset(CGVector(dx:-14,dy:0)).tap()
        }
        let previous = app.buttons["Previous week"]
        let next = app.buttons["Next week"]
        XCTAssertFalse(next.isEnabled)
        near(previous)
        XCTAssertTrue(next.isEnabled)
        if next.isEnabled { next.tap() }
        app.buttons["Sleep"].tap()
        app.buttons["Open Sleep trends"].tap()
        let back = app.buttons["Previous recorded night"], forward = app.buttons["Next recorded night"]
        XCTAssertFalse(forward.isEnabled)
        near(back)
        XCTAssertTrue(forward.isEnabled)
        if forward.isEnabled { forward.tap() }
        let range = app.buttons["7 nights"]
        range.coordinate(withNormalizedOffset:CGVector(dx:0.5,dy:0.5))
            .withOffset(CGVector(dx:0,dy:-14)).tap()
        XCTAssertTrue(range.isSelected)
    }
    @MainActor func testChartTouch() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"com.example.OrbitRing")
        app.launch()
        XCTAssertTrue(app.buttons["Movement"].waitForExistence(timeout:6))
        let chart = app.otherElements["Steps"]
        let initial = chart.value as? String
        chart.coordinate(withNormalizedOffset:CGVector(dx:0.12,dy:0.42)).tap()
        let first = chart.value as? String
        XCTAssertNotEqual(initial, first)
        chart.coordinate(withNormalizedOffset:CGVector(dx:0.12,dy:0.42))
             .press(forDuration:0.12,thenDragTo:chart.coordinate(withNormalizedOffset:CGVector(dx:0.84,dy:0.4)))
        let second = chart.value as? String
        XCTAssertNotEqual(first,second)
        // Movement fits on one screen. Pulse has additional rows beneath
        // the shared graph, so a vertical drag can actually scroll here.
        app.buttons["Pulse"].tap()
        let pulse = app.otherElements["Heart rate"]
        let selectedPulse = pulse.value as? String
        XCTAssertNotNil(selectedPulse)
        let before = pulse.frame.minY
        pulse.coordinate(withNormalizedOffset:CGVector(dx:0.6,dy:0.8))
             .press(forDuration:0.12,thenDragTo:pulse.coordinate(withNormalizedOffset:CGVector(dx:0.6,dy:-0.6)))
        let after = pulse.frame.minY
        XCTAssertLessThan(after,before-40)
        XCTAssertEqual(selectedPulse,pulse.value as? String)
    }
    @MainActor func testSwipe() {
        continueAfterFailure = false
        let app = XCUIApplication(bundleIdentifier:"com.example.OrbitRing")
        app.launch()
        XCTAssertTrue(app.buttons["Movement"].waitForExistence(timeout:6))
        app.buttons["Pulse"].tap()
        let chart=app.otherElements["Heart rate"]
        let baseline=chart.frame.minY
        chart.swipeUp(velocity:.slow)
        Thread.sleep(forTimeInterval:0.6)
        let y=chart.frame.minY
        XCTAssertLessThan(y,baseline-40)
    }
}
