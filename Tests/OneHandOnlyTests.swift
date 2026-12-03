// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

import XCTest
@testable import Doigt

/// "One hand only": every pull on the routine's chosen hand, for one-handed or rehab work.
final class OneHandOnlyTests: XCTestCase {

    private let grip = GripSpec(edgeMM: 20, fingers: .four, position: .halfCrimp)

    private func plan(hand: Side, reps: Int = 3, sets: Int = 2) -> SessionPlan {
        var plan = SessionPlan()
        plan.handMode = .oneHandOnly
        plan.startingHand = hand
        plan.sets = (0..<sets).map { _ in SetPlan(grip: grip, repsPerSide: reps) }
        return plan
    }

    func testEveryPullIsOnTheChosenHand() {
        for hand in [Side.left, .right] {
            let slots = PlanMath.sequence(for: plan(hand: hand))
            XCTAssertEqual(slots.count, 6, "reps are not doubled")
            XCTAssertTrue(slots.allSatisfy { $0.side == hand })
        }
    }

    func testCountsHaveNoPerSideSplit() {
        let p = plan(hand: .right)
        XCTAssertEqual(PlanMath.totalReps(p), 6)
        XCTAssertNil(PlanMath.repsPerSide(p))
        XCTAssertNil(PlanMath.tensionSecondsPerSide(p))
    }

    func testLoadsComeFromThatHandsMax() {
        var p = plan(hand: .right, sets: 1)
        p.targetLoPercent = 0.2
        p.targetHiPercent = 0.3
        var maxes = MaxTable()
        maxes.record(40, grip: grip.key, side: .left)
        maxes.record(36, grip: grip.key, side: .right)

        let slots = PlanMath.sequence(for: p, maxes: maxes)
        XCTAssertEqual(slots.first?.targetBand, 7...11)
        XCTAssertEqual(PlanMath.targetText(p.sets[0], in: p, maxes: maxes),
                       PlanMath.bandText(7...11))
        XCTAssertFalse(PlanMath.targetDiffersByHand(p.sets[0], in: p, maxes: maxes))
    }

    func testOnlyTheUsedHandNeedsAMax() {
        var p = plan(hand: .right, sets: 1)
        p.targetLoPercent = 0.2
        p.targetHiPercent = 0.3
        var rightOnly = MaxTable()
        rightOnly.record(36, grip: grip.key, side: .right)
        XCTAssertEqual(PlanMath.untargetedGripCount(p, maxes: rightOnly), 0)

        var leftOnly = MaxTable()
        leftOnly.record(40, grip: grip.key, side: .left)
        XCTAssertEqual(PlanMath.untargetedGripCount(p, maxes: leftOnly), 1)
    }

    func testAnUnknownHandModeStillReadsAsAlternate() {
        XCTAssertEqual(HandMode(fallback: "oneHandOnly"), .oneHandOnly)
        XCTAssertEqual(HandMode(fallback: "somethingNewer"), .alternateEachRep)
    }

    // MARK: - Share links

    func testOneHandOnlyLinksAreVersionTwoAndRoundTrip() throws {
        var draft = RoutineDraft()
        draft.plan = plan(hand: .right)
        XCTAssertEqual(RoutineShare.version(for: draft.plan), 2)
        let url = try XCTUnwrap(RoutineShare.url(for: draft))
        let back = try RoutineShare.draft(from: url)
        XCTAssertEqual(back.plan.handMode, .oneHandOnly)
        XCTAssertEqual(back.plan.startingHand, .right)
    }

    func testOtherRoutinesStayVersionOne() {
        var p = plan(hand: .left)
        for mode in [HandMode.alternateEachRep, .alternateEachSet, .bothHands] {
            p.handMode = mode
            XCTAssertEqual(RoutineShare.version(for: p), 1, "\(mode)")
        }
    }

    // MARK: - Create with AI

    private func reading(hands: String, startingHand: String? = nil) throws -> SessionPlan {
        let start = startingHand.map { #""startingHand": "\#($0)","# } ?? ""
        let text = #"""
        {"format": "get-a-grip-routine/1", "hands": "\#(hands)", \#(start)
         "sets": [{"edgeMm": 20, "fingers": "4", "grip": "half-crimp", "pulls": 3}]}
        """#
        return try AgentRoutine.read(text).get().draft.plan
    }

    func testTheAssistantsWordsReadAsOneHandOnly() throws {
        let plain = try reading(hands: "one-hand-only", startingHand: "right")
        XCTAssertEqual(plain.handMode, .oneHandOnly)
        XCTAssertEqual(plain.startingHand, .right)

        let named = try reading(hands: "right-only", startingHand: "left")
        XCTAssertEqual(named.handMode, .oneHandOnly)
        XCTAssertEqual(named.startingHand, .right, "the hand in the mode wins")

        XCTAssertEqual(try reading(hands: "left hand only").startingHand, .left)
    }
}
