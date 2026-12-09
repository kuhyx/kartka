package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Test

class PaceGateTest {
    private var now = 10_000L
    private fun gate(limit: PaceGate.Limit? = PaceGate.Limit(2, 1000)) = PaceGate(limit) { now }

    /** Admits and sends at once: a request the limiter did not hold. */
    private fun PaceGate.send(tier: Tier): Long {
        val wait = tryAdmit(tier)
        if (wait == 0L) dispatched(tier, first = true, waitedMs = 0)
        return wait
    }

    @Test
    fun withoutALimitEveryCallPasses() {
        val g = gate(limit = null)
        repeat(5) { assertEquals(0, g.send(Tier.Background)) }
        assertEquals(0, g.send(Tier.Ahead))
        assertEquals(0, g.send(Tier.Shown))
    }

    @Test
    fun aDownloadLeavesOnePermitFree() {
        val g = gate()
        assertEquals(0, g.send(Tier.Background))
        now += 10
        // One request in the window: the next download waits for it to age out ...
        assertEquals(990, g.tryAdmit(Tier.Background))
        // ... and a shown page passes at once.
        assertEquals(0, g.send(Tier.Shown))
    }

    @Test
    fun aDownloadOnItsWayCountsBeforeItIsSent() {
        val g = gate()
        assertEquals(0, g.tryAdmit(Tier.Background))
        // Not sent yet (connecting): it will take a permit, so no second one.
        assertEquals(5, g.tryAdmit(Tier.Background))
        g.left(Tier.Background)
        // It ended without a request (cancelled): the next one may go.
        assertEquals(0, g.tryAdmit(Tier.Background))
    }

    @Test
    fun downloadsStayQuietSixPeriodsAfterAShownPage() {
        // Taps come every 4-6 s while a reader browses a chapter list; a download
        // admitted just before one makes its page 1 wait in the extension's
        // limiter (kartka: 1.1-1.4 s opens with the prefetch ending a 2 s quiet
        // exactly when the next tap came).
        val g = gate()
        assertEquals(0, g.send(Tier.Shown))
        now += 5100
        assertEquals(900, g.tryAdmit(Tier.Background))
        now += 900
        assertEquals(0, g.send(Tier.Background))
    }

    @Test
    fun downloadsStayQuietAfterATouch() {
        val g = gate()
        g.touched()
        now += 100
        assertEquals(5900, g.tryAdmit(Tier.Background))
    }

    @Test
    fun heldCallsYieldToAShownPageOnItsWay() {
        val g = gate()
        now += 5000
        assertEquals(0, g.tryAdmit(Tier.Shown))
        assertEquals(5, g.tryAdmit(Tier.Ahead))
        g.dispatched(Tier.Shown, first = true, waitedMs = 0)
        // The shown page is in the window: look-ahead waits for it to age out.
        assertEquals(1000, g.tryAdmit(Tier.Ahead))
        now += 1000
        assertEquals(0, g.send(Tier.Ahead))
    }

    @Test
    fun lookAheadNeverWaitsInsideTheLimiter() {
        // A look-ahead call that fills the window makes the next shown page
        // wait in the extension's limiter behind it (kartka: shown page 1 of
        // the 2nd open in a row waited 2 s behind cancelled look-ahead images).
        // So it goes only into a window with no other call in it or on its way.
        val g = gate()
        now += 5000
        assertEquals(0, g.tryAdmit(Tier.Ahead))
        assertEquals(5, g.tryAdmit(Tier.Ahead))
        g.dispatched(Tier.Ahead, first = true, waitedMs = 0)
        now += 100
        assertEquals(900, g.tryAdmit(Tier.Ahead))
        assertEquals(0, g.tryAdmit(Tier.Shown))
    }

    @Test
    fun withOnePermitADownloadGoesOnlyIntoAnEmptyWindow() {
        val g = gate(PaceGate.Limit(1, 1000))
        assertEquals(0, g.send(Tier.Background))
        now += 400
        assertEquals(600, g.tryAdmit(Tier.Background))
        now += 600
        assertEquals(0, g.send(Tier.Background))
    }

    @Test
    fun learnsTwoPerSecondFromARequestThatWaited() {
        val g = gate(limit = null)
        g.tryAdmit(Tier.Shown)
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 0))
        now += 7
        g.tryAdmit(Tier.Shown)
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 1))
        g.tryAdmit(Tier.Shown)
        // The third left 1003 ms after the first, having waited 900 ms: one
        // sighting is not taken alone ...
        now += 996
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 900))
        assertNull(g.limit)
        // ... the fourth leaves when the second turns one period old.
        g.tryAdmit(Tier.Shown)
        now += 4
        assertEquals(PaceGate.Limit(2, 1000), g.dispatched(Tier.Shown, first = true, waitedMs = 900))
        assertEquals(PaceGate.Limit(2, 1000), g.limit)
    }

    @Test
    fun aSightingNobodyRepeatsTeachesNothing() {
        // kartka: the first request after a launch showed "3 per 8.75 s" once;
        // downloads then sat 52 s behind it. A wait that stands alone is noise.
        val g = gate(limit = null)
        g.send(Tier.Shown)
        now += 7
        g.send(Tier.Shown)
        g.tryAdmit(Tier.Shown)
        now += 996
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 900))
        // The next wait ends a different period after its request: not a repeat.
        g.tryAdmit(Tier.Shown)
        now += 3000
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 900))
        assertNull(g.limit)
    }

    @Test
    fun learnsOnePerTwoSeconds() {
        val g = gate(limit = null)
        g.tryAdmit(Tier.Shown)
        g.dispatched(Tier.Shown, first = true, waitedMs = 0)
        g.tryAdmit(Tier.Shown)
        now += 2004
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 1900))
        g.tryAdmit(Tier.Shown)
        now += 2004
        assertEquals(PaceGate.Limit(1, 2000), g.dispatched(Tier.Shown, first = true, waitedMs = 1900))
    }

    @Test
    fun aShortStayTeachesNothing() {
        val g = gate(limit = null)
        g.send(Tier.Shown)
        now += 300
        g.tryAdmit(Tier.Shown)
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 20))
        assertNull(g.limit)
    }

    @Test
    fun aDifferentLimitReplacesTheKnownOneOnlyWhenSeenTwice() {
        val g = gate(PaceGate.Limit(3, 2000))
        // The extension really allows 2 per second.
        g.send(Tier.Shown)
        now += 5
        g.send(Tier.Shown)
        now += 995
        g.tryAdmit(Tier.Shown)
        assertNull(g.dispatched(Tier.Shown, first = true, waitedMs = 600))
        assertEquals(PaceGate.Limit(3, 2000), g.limit)
        now += 5
        g.tryAdmit(Tier.Shown)
        assertEquals(PaceGate.Limit(2, 1000), g.dispatched(Tier.Shown, first = true, waitedMs = 700))
        assertEquals(PaceGate.Limit(2, 1000), g.limit)
    }

    @Test
    fun aRedirectIsCountedInTheWindowButNotAsOnItsWay() {
        val g = gate()
        now += 5000
        assertEquals(0, g.tryAdmit(Tier.Ahead))
        g.dispatched(Tier.Ahead, first = true, waitedMs = 0)
        g.dispatched(Tier.Ahead, first = false, waitedMs = 0)
        // Two requests in the window: look-ahead waits, a shown page passes.
        now += 100
        assertEquals(900, g.tryAdmit(Tier.Ahead))
        assertEquals(0, g.tryAdmit(Tier.Shown))
    }
}
