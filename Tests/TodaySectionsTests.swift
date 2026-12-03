// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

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
        let routines = [R(name: "A", category: "Max"), R(name: "B", category: ""),
                        R(name: "C", category: "Rehab"), R(name: "D", category: "max")]
        let names = TodaySections.names(routines, category: { $0.category },
                                        rank: { r in routines.firstIndex { $0.name == r.name } ?? 0 })
        XCTAssertEqual(names, ["Max", "Rehab"])
    }

    func testSectionIDsAreStableAndDistinct() {
        let s = sections([R(name: "A", category: "Rehab"), R(name: "B", category: "")])
        XCTAssertEqual(Set(s.map(\.id)).count, 2)
        XCTAssertEqual(s[0].id, sections([R(name: "Z", category: "rehab")])[0].id)
    }

    // MARK: - Search

    private func matching(_ query: String, in routines: [R]) -> [String] {
        TodaySections.matching(routines, query: query) { [$0.name, $0.category] }.map(\.name)
    }

    private let library = [R(name: "Daily no-hangs", category: "Warmup"),
                           R(name: "Pinch block", category: "Rehab"),
                           R(name: "Max pulls", category: "")]

    func testAnEmptyOrBlankQueryShowsEveryRoutine() {
        XCTAssertEqual(matching("", in: library), ["Daily no-hangs", "Pinch block", "Max pulls"])
        XCTAssertEqual(matching("   ", in: library).count, 3)
    }

    func testSearchMatchesNameOrCategoryIgnoringCaseAndAccents() {
        XCTAssertEqual(matching("PINCH", in: library), ["Pinch block"])
        XCTAssertEqual(matching("rehab", in: library), ["Pinch block"], "a category name finds its routines")
        XCTAssertEqual(matching("max", in: library), ["Max pulls"])
        XCTAssertEqual(matching("échauffement", in: [R(name: "Echauffement", category: "")]), ["Echauffement"])
        XCTAssertEqual(matching(" hang ", in: library), ["Daily no-hangs"])
    }

    func testSearchWithNoMatchIsEmptyAndKeepsOrder() {
        XCTAssertTrue(matching("zzz", in: library).isEmpty)
        XCTAssertEqual(matching("i", in: library), ["Daily no-hangs", "Pinch block"])
    }

    // MARK: - Placed by the routine order, and moved as blocks

    private struct Ranked { let name: String; let category: String; let rank: Int }

    func testASectionSitsAtItsLowestRank() {
        // Today leads with scheduled routines, so "Pinch" (whenever, rank 0) comes last
        // on screen; its category still goes first.
        let today = [Ranked(name: "Daily", category: "Warmup", rank: 1),
                     Ranked(name: "Max", category: "", rank: 2),
                     Ranked(name: "Pinch", category: "Rehab", rank: 0)]
        let s = TodaySections.sections(today, category: { $0.category }, rank: { $0.rank })
        XCTAssertEqual(s.map(\.name), ["Rehab", "Warmup", nil])
        XCTAssertEqual(TodaySections.names(today, category: { $0.category }, rank: { $0.rank }),
                       ["Rehab", "Warmup"])
    }

    func testArrangedMovesWholeCategoriesAndKeepsTheirInsideOrder() {
        let routines = [R(name: "Daily", category: "Warmup"), R(name: "Pinch", category: "Rehab"),
                        R(name: "Max", category: ""), R(name: "Wrist", category: "rehab"),
                        R(name: "Pulse", category: "Warmup")]
        let moved = TodaySections.arranged(routines, category: { $0.category },
                                           order: ["category:rehab", "uncategorized", "category:warmup"])
        XCTAssertEqual(moved.map(\.name), ["Pinch", "Wrist", "Max", "Daily", "Pulse"])
    }

    func testArrangedKeepsSectionsItWasNotToldAboutInPlaceAfterTheRest() {
        let routines = [R(name: "Daily", category: "Warmup"), R(name: "Pinch", category: "Rehab"),
                        R(name: "Max", category: "")]
        let moved = TodaySections.arranged(routines, category: { $0.category },
                                           order: ["category:rehab"])
        XCTAssertEqual(moved.map(\.name), ["Pinch", "Daily", "Max"])
    }
}
