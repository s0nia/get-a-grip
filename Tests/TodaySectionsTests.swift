// SPDX-License-Identifier: MPL-2.0

import XCTest
@testable import Doigt

/// `TodaySections`: how Today groups routines under the climber's categories.
final class TodaySectionsTests: XCTestCase {

    private struct R { let name: String; let category: String }

    private func sections(_ routines: [R]) -> [TodaySections.Section<R>] {
        TodaySections.sections(routines) { $0.category }
    }

    func testNoCategoriesIsOneSectionWithNoHeader() {
        let s = sections([R(name: "A", category: ""), R(name: "B", category: "")])
        XCTAssertEqual(s.count, 1)
        XCTAssertNil(s[0].name)
        XCTAssertEqual(s[0].items.map(\.name), ["A", "B"])
        XCTAssertFalse(TodaySections.showsHeaders(s), "a climber who never uses categories sees the plain list")
    }

    func testNoRoutinesIsNoSections() {
        XCTAssertTrue(sections([]).isEmpty)
    }

    func testACategoryTakesItsFirstRoutinesPlace() {
        let s = sections([R(name: "Daily", category: "Warmup"),
                          R(name: "Pinch", category: "Rehab"),
                          R(name: "Max", category: ""),
                          R(name: "Wrist", category: "Rehab"),
                          R(name: "Pulse", category: "Warmup")])
        XCTAssertEqual(s.map(\.name), ["Warmup", "Rehab", nil])
        XCTAssertEqual(s.map { $0.items.map(\.name) }, [["Daily", "Pulse"], ["Pinch", "Wrist"], ["Max"]])
        XCTAssertTrue(TodaySections.showsHeaders(s))
    }

    func testUncategorizedRoutinesTakeTheirFirstRoutinesPlaceToo() {
        let s = sections([R(name: "Max", category: ""), R(name: "Pinch", category: "Rehab")])
        XCTAssertEqual(s.map(\.name), [nil, "Rehab"])
    }

    func testNamesMatchWithoutCaseAndKeepTheFirstSpelling() {
        let s = sections([R(name: "A", category: "Rehab"), R(name: "B", category: " rehab "),
                          R(name: "C", category: "REHAB")])
        XCTAssertEqual(s.count, 1)
        XCTAssertEqual(s[0].name, "Rehab")
        XCTAssertEqual(s[0].items.map(\.name), ["A", "B", "C"])
    }

    func testWhitespaceOnlyIsNoCategory() {
        let s = sections([R(name: "A", category: "   "), R(name: "B", category: "")])
        XCTAssertEqual(s.count, 1)
        XCTAssertNil(s[0].name)
    }

    func testNamesListsEachCategoryOnceInTodaysOrder() {
        let names = TodaySections.names([R(name: "A", category: "Max"), R(name: "B", category: ""),
                                         R(name: "C", category: "Rehab"), R(name: "D", category: "max")]) {
            $0.category
        }
        XCTAssertEqual(names, ["Max", "Rehab"])
    }

    func testSectionIDsAreStableAndDistinct() {
        let s = sections([R(name: "A", category: "Rehab"), R(name: "B", category: "")])
        XCTAssertEqual(Set(s.map(\.id)).count, 2)
        XCTAssertEqual(s[0].id, sections([R(name: "Z", category: "rehab")])[0].id)
    }
}
