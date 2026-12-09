package eu.kanade.tachiyomi.network.interceptor

import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test

class RateWindowTest {
    private var now = 10_000L
    private fun window(permits: Int) = RateWindow(permits, 1000) { now }

    @Test
    fun foregroundUsesEveryPermitThenWaitsForTheFirstToExpire() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Shown))
        now += 100
        assertEquals(0, w.tryAdmit(Tier.Shown))
        now += 100
        assertEquals(800, w.tryAdmit(Tier.Shown))
        now += 800
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun backgroundLeavesOnePermitFree() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Background))
        now += 10
        // The window holds one entry: a second download waits for it ...
        assertEquals(990, w.tryAdmit(Tier.Background))
        // ... but a shown page takes a permit at once.
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun anOpenAfterADownloadNeverWaitsForIt() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Background))
        now += 50
        // The page list and page 1 both go at once, beside the download.
        assertEquals(0, w.tryAdmit(Tier.Shown))
        assertEquals(0, w.tryAdmit(Tier.Shown))
        // A third shown call waits for the first foreground entry, not more.
        now += 100
        assertEquals(900, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun backgroundPermitsAreLimitMinusOne() {
        val w = window(3)
        assertEquals(0, w.tryAdmit(Tier.Background))
        assertEquals(0, w.tryAdmit(Tier.Background))
        assertEquals(1000, w.tryAdmit(Tier.Background))
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun backgroundYieldsToAForegroundCallThatIsWaiting() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Shown))
        assertEquals(0, w.tryAdmit(Tier.Shown))
        w.foregroundWait()
        now += 2000
        // Both permits are free again, but the waiting page goes first.
        assertEquals(true, w.tryAdmit(Tier.Background) > 0)
        w.foregroundDone()
        assertEquals(0, w.tryAdmit(Tier.Background))
    }

    @Test
    fun singlePermitAdmitsBackgroundOnlyAfterAQuietPeriod() {
        val w = window(1)
        assertEquals(0, w.tryAdmit(Tier.Background))
        now += 400
        assertEquals(600, w.tryAdmit(Tier.Background))
        // A shown page does not wait for the download's entry.
        assertEquals(0, w.tryAdmit(Tier.Shown))
        now += 2000
        assertEquals(0, w.tryAdmit(Tier.Background))
    }

    @Test
    fun anEntryExpiresAfterOnePeriod() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Background))
        now += 999
        assertEquals(1, w.tryAdmit(Tier.Background))
        now += 1
        assertEquals(0, w.tryAdmit(Tier.Background))
    }

    @Test
    fun aCachedResponseGivesItsPermitBack() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Shown))
        assertEquals(0, w.tryAdmit(Tier.Shown))
        w.refund(w.lastStamp)
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun backgroundWaitsTwoPeriodsAfterTheLastForegroundCall() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Shown))
        now += 1500
        // The window is empty again, but a page was just opened.
        assertEquals(500, w.tryAdmit(Tier.Background))
        now += 500
        assertEquals(0, w.tryAdmit(Tier.Background))
    }

    @Test
    fun aBackgroundAdmissionDoesNotDelayOtherBackgroundCalls() {
        val w = window(3)
        assertEquals(0, w.tryAdmit(Tier.Background))
        assertEquals(0, w.tryAdmit(Tier.Background))
        now += 1000
        assertEquals(0, w.tryAdmit(Tier.Background))
    }

    @Test
    fun aTapAfterABackgroundCallFindsTwoFreeCallsOnlyWhenForegroundWasBusy() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Shown)) // page 1 of the last open
        now += 1200
        assertEquals(true, w.tryAdmit(Tier.Background) > 0) // downloads still paused
        // The next open: its page list and page 1 both go at once.
        assertEquals(0, w.tryAdmit(Tier.Shown))
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun anOpenAfterLookAheadCallsNeverWaitsForThem() {
        val w = window(2)
        // The last chapter's look-ahead image and chapter list.
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        now += 50
        // The next open's page list and page 1 both go at once.
        assertEquals(0, w.tryAdmit(Tier.Shown))
        assertEquals(0, w.tryAdmit(Tier.Shown))
    }

    @Test
    fun lookAheadYieldsToAShownCallThatIsWaiting() {
        val w = window(2)
        w.foregroundWait()
        assertEquals(true, w.tryAdmit(Tier.Ahead) > 0)
        w.foregroundDone()
        assertEquals(0, w.tryAdmit(Tier.Ahead))
    }

    @Test
    fun lookAheadIsLimitedLikeAShownCall() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        now += 100
        assertEquals(900, w.tryAdmit(Tier.Ahead))
        now += 900
        assertEquals(0, w.tryAdmit(Tier.Ahead))
    }

    @Test
    fun downloadsStayQuietWhileThePageIsReadAhead() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        now += 1500
        assertEquals(500, w.tryAdmit(Tier.Background))
    }

    @Test
    fun aCachedLookAheadResponseGivesItsPermitBack() {
        val w = window(2)
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        w.refund(w.lastStamp)
        assertEquals(0, w.tryAdmit(Tier.Ahead))
        assertEquals(0, w.tryAdmit(Tier.Ahead))
    }
}

/**
 * Replays the 89e1ec6e wait: a grid sends 50 covers, then the next browse
 * page asks for its call behind them (MangaFire: 2 calls a second). Waiters
 * wake in the order they queued, as threads on one lock do.
 */
class BrowsePageBehindCoversRateWindowTest {
    private var now = 0L
    private val w = RateWindow(2, 1000) { now }

    /** Milliseconds the page waited when 50 covers queued first as [coverTier]. */
    private fun pageWait(coverTier: Tier): Long {
        class Waiter(val tier: Tier, var wakeAt: Long, val isPage: Boolean = false)
        val queue = ArrayList<Waiter>()
        repeat(50) { queue.add(Waiter(coverTier, 0)) }
        // The page asks 100 ms later, while the covers wait.
        val page = Waiter(Tier.Shown, 100, isPage = true)
        var pageStart = -1L
        var pageDone = -1L
        while (pageDone < 0) {
            val next = queue.minOf { it.wakeAt }.coerceAtLeast(now)
            if (pageStart < 0 && next >= 100) {
                now = 100
                pageStart = now
                w.foregroundWait()
                queue.add(page)
                continue
            }
            now = next
            for (waiter in queue.toList()) {
                if (waiter.wakeAt > now) continue
                val wait = w.tryAdmit(waiter.tier)
                if (wait == 0L) {
                    queue.remove(waiter)
                    if (waiter.isPage) {
                        w.foregroundDone()
                        pageDone = now
                    }
                } else {
                    waiter.wakeAt = now + wait
                }
            }
        }
        return pageDone - pageStart
    }

    @Test
    fun coversAsShownCallsHoldThePageForSeconds() {
        // Before: the page is the 51st call at 2 a second.
        val wait = pageWait(Tier.Shown)
        assertTrue("page waited $wait ms", wait > 10_000)
    }

    @Test
    fun coversAsLookAheadLetThePageGoFirst() {
        // After: the page waits at most for one period (its own limit).
        val wait = pageWait(Tier.Ahead)
        assertTrue("page waited $wait ms", wait <= 1000)
    }
}
