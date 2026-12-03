// SPDX-License-Identifier: MPL-2.0
// Original contributions Copyright 2026 s0nia.

package run.nuri.getagrip.engine

import java.util.Locale
import kotlin.test.BeforeTest
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNotNull
import kotlin.test.assertNull
import kotlin.test.assertTrue
import kotlin.test.fail

/// "One hand only": every pull on the routine's chosen hand. Translated from
/// Tests/OneHandOnlyTests.swift; the sequence itself is pinned in `planmath/sequences.json`.
class OneHandOnlyTests {

    @BeforeTest
    fun pinLocale() {
        Locale.setDefault(Locale.US)
    }

    private val grip = GripSpec()

    private fun plan(hand: Side, reps: Int = 3, sets: Int = 2) = SessionPlan(
        handMode = HandMode.oneHandOnly,
        startingHand = hand,
        sets = List(sets) { SetPlan(grip = grip, repsPerSide = reps) },
    )

    @Test
    fun everyPullIsOnTheChosenHand() {
        for (hand in listOf(Side.left, Side.right)) {
            val slots = PlanMath.sequence(plan(hand))
            assertEquals(6, slots.size)
            assertTrue(slots.all { it.side == hand })
        }
    }

    @Test
    fun countsHaveNoPerSideSplit() {
        val p = plan(Side.right)
        assertEquals(6, PlanMath.totalReps(p))
        assertNull(PlanMath.repsPerSide(p))
    }

    @Test
    fun onlyTheUsedHandNeedsAMax() {
        val p = plan(Side.right, sets = 1).copy(targetLoPercent = 0.2, targetHiPercent = 0.3)
        val rightOnly = MaxTable().apply { record(36.0, grip.key, Side.right) }
        assertEquals(0, PlanMath.untargetedGripCount(p, rightOnly))
        val leftOnly = MaxTable().apply { record(40.0, grip.key, Side.left) }
        assertEquals(1, PlanMath.untargetedGripCount(p, leftOnly))
    }

    @Test
    fun oneHandOnlyLinksAreVersionTwoAndRoundTrip() {
        val draft = RoutineDraft(plan = plan(Side.right))
        assertEquals(2, RoutineShare.version(draft.plan))
        val url = assertNotNull(RoutineShare.url(draft))
        val back = RoutineShare.draft(url)
        assertEquals(HandMode.oneHandOnly, back.plan.handMode)
        assertEquals(Side.right, back.plan.startingHand)
    }

    @Test
    fun otherRoutinesStayVersionOne() {
        for (mode in listOf(HandMode.alternateEachRep, HandMode.alternateEachSet, HandMode.bothHands)) {
            assertEquals(1, RoutineShare.version(plan(Side.left).copy(handMode = mode)), mode.rawValue)
        }
    }

    private fun reading(hands: String, startingHand: String? = null): SessionPlan {
        val start = startingHand?.let { "\"startingHand\": \"$it\"," } ?: ""
        val text = """
            {"format": "get-a-grip-routine/1", "hands": "$hands", $start
             "sets": [{"edgeMm": 20, "fingers": "4", "grip": "half-crimp", "pulls": 3}]}
        """.trimIndent()
        return when (val outcome = AgentRoutine.read(text)) {
            is AgentRoutine.Outcome.Success -> outcome.reading.draft.plan
            is AgentRoutine.Outcome.Failed -> fail("read failed: ${outcome.failure.code}")
        }
    }

    @Test
    fun theAssistantsWordsReadAsOneHandOnly() {
        val plain = reading("one-hand-only", "right")
        assertEquals(HandMode.oneHandOnly, plain.handMode)
        assertEquals(Side.right, plain.startingHand)

        val named = reading("right-only", "left")
        assertEquals(HandMode.oneHandOnly, named.handMode)
        assertEquals(Side.right, named.startingHand, "the hand in the mode wins")

        assertEquals(Side.left, reading("left hand only").startingHand)
    }
}
