// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

import XCTest

/// Today on a phone stacks the routines as slim rows: several on one screen, none behind
/// a sideways swipe. Only the row's Start starts; the plan line opens the overview; new
/// routines come from the toolbar's `+`. Skipped on iPad, whose regular width keeps the card grid.
@MainActor
final class TodayRowsUITests: XCTestCase {

    override func setUpWithError() throws {
        try XCTSkipIf(UIDevice.current.userInterfaceIdiom == .pad,
                      "regular width keeps the card grid")
    }

    func testTwoRoutinesStackWithoutASwipe() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        let first = routineTitle("Daily no-hangs", in: app)
        let second = routineTitle("Max pulls", in: app)
        XCTAssertTrue(first.waitForExistence(timeout: 15))
        XCTAssertTrue(second.waitForExistence(timeout: 5))
        waitUntil(first, isHittable: true)
        XCTAssertTrue(second.isHittable, "the second routine needs a swipe to be seen")
        XCTAssertLessThan(first.frame.maxY, second.frame.minY, "routines are not stacked")
        XCTAssertEqual(first.frame.minX, second.frame.minX, accuracy: 30,
                       "routines are not in one column")
        let starts = app.buttons.matching(identifier: "routine.start").allElementsBoundByIndex
            .filter(\.isHittable)
        XCTAssertEqual(starts.count, 2, "each routine row carries its own Start")
        attachScreenshot(app, name: "today-rows")
    }

    func testSecondRowStartsItsRoutine() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 15))
        let starts = app.buttons.matching(identifier: "routine.start")
        XCTAssertTrue(starts.element(boundBy: 1).waitForExistence(timeout: 5))
        let second = starts.allElementsBoundByIndex.max { $0.frame.minY < $1.frame.minY }
        try XCTUnwrap(second).tap()
        XCTAssertTrue(element("runner.pause", in: app).waitForExistence(timeout: 8),
                      "the second row's Start did not open the runner")
    }

    func testPlanLineOpensTheOverviewAndStartsNothing() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        let open = app.buttons.matching(identifier: "routine.overview.open").firstMatch
        reveal(open, in: app)
        open.tap()
        XCTAssertTrue(app.buttons["routine.overview.edit"].waitForExistence(timeout: 3))
        XCTAssertFalse(element("runner.pause", in: app).exists)
    }

    /// Making another routine, and logging a session, is the toolbar's `+`, not a card.
    func testPlusMenuOffersEveryWayIn() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 15))
        XCTAssertFalse(app.buttons["Scan a routine"].exists, "the ways in still take a card")
        let add = app.buttons["today.add"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.buttons["Scan a routine"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Create with AI"].exists)
        XCTAssertTrue(app.buttons["today.log"].exists, "Log a session lives in the + menu")
        attachScreenshot(app, name: "today-add-menu")
        app.buttons["New routine"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Save"].firstMatch.waitForExistence(timeout: 5),
                      "New routine did not open the builder")
    }

    /// The magnifying glass opens a field that narrows the rows as you type.
    func testSearchFiltersTheRoutines() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 15))
        app.buttons["today.search"].firstMatch.tap()
        let field = app.textFields["today.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        field.typeText("max")
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 3))
        XCTAssertFalse(routineTitle("Daily no-hangs", in: app).exists, "search did not filter")
        attachScreenshot(app, name: "today-search")
        app.buttons["Close search"].firstMatch.tap()
        XCTAssertTrue(routineTitle("Daily no-hangs", in: app).waitForExistence(timeout: 3))
    }

    /// A tap off the field closes an empty search.
    func testTapOutsideClosesAnEmptySearch() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines"])
        defer { app.terminate() }
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 15))
        app.buttons["today.search"].firstMatch.tap()
        let field = app.textFields["today.search.field"]
        XCTAssertTrue(field.waitForExistence(timeout: 3))
        field.tap()
        // The gap beside the connection pill, above the keyboard.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.57, dy: 0.16)).tap()
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: field)
        waitForExpectations(timeout: 3)
        attachScreenshot(app, name: "today-search-closed")
    }

    /// Holding a category header folds the routines into one row per category; dragging
    /// the whenever routine's "Max" above the ritual's "Warmup" moves it there for good.
    func testHoldingAHeaderReordersTheCategories() throws {
        let app = launchApp(arguments: ["-mockDevice", "-seedTwoRoutines", "-seedCategories"])
        defer { app.terminate() }
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 15))
        let headers = app.descendants(matching: .any).matching(identifier: "today.category.header")
        XCTAssertEqual(headers.firstMatch.label.uppercased().hasPrefix("WARMUP"), true,
                       headers.firstMatch.label)
        headers.firstMatch.press(forDuration: 0.8)

        let done = app.buttons["today.arrange.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["Start"].exists, "the routines fold away")
        let rows = app.descendants(matching: .any).matching(identifier: "today.arrange.row")
        XCTAssertEqual(rows.count, 2)
        let warmup = rows.element(boundBy: 0), max = rows.element(boundBy: 1)
        XCTAssertTrue(warmup.label.hasPrefix("Warmup"), warmup.label)
        attachScreenshot(app, name: "today-arrange-categories")

        let from = max.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let to = warmup.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.1))
        from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(rows.element(boundBy: 0).label.hasPrefix("Max"), rows.element(boundBy: 0).label)

        done.tap()
        XCTAssertTrue(routineTitle("Max pulls", in: app).waitForExistence(timeout: 3))
        XCTAssertTrue(headers.firstMatch.label.uppercased().hasPrefix("MAX"), headers.firstMatch.label)
        XCTAssertLessThan(routineTitle("Max pulls", in: app).frame.minY,
                          routineTitle("Daily no-hangs", in: app).frame.minY)
    }

    private func routineTitle(_ name: String, in app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any)
            .matching(NSPredicate(format: "label BEGINSWITH %@", name)).firstMatch
    }

    private func waitUntil(_ element: XCUIElement, isHittable: Bool) {
        _ = XCTWaiter.wait(for: [XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isHittable == %@", NSNumber(value: isHittable)),
            object: element)], timeout: 5)
    }
}
