package eu.kanade.tachiyomi.network.interceptor

import java.util.ArrayDeque

/**
 * A gate in front of a rate limiter kartka does not own, with no Android
 * import and an injected clock so a plain JUnit test can drive it.
 *
 * Keiyoushi's current extensions (MangaFire 1.6.38 and later) compile their
 * own sliding-window limiter into the extension as a network interceptor
 * (`keiyoushi.network.rateLimit`), so kartka's [RateLimitInterceptor] and
 * its [RateWindow] never see their requests. That limiter serves whoever
 * comes first: a download sent a moment before a tap made the tapped
 * chapter's page 1 wait up to a period (kartka: opens of 1.1-1.9 s beside
 * downloads).
 *
 * The gate keeps the extension's limit untouched and only holds calls back
 * before they reach it:
 * - a shown page's call ([Tier.Shown]) always passes at once;
 * - a look-ahead call ([Tier.Ahead]) and a background call
 *   ([Tier.Background]: a download, the row prefetch) pass only while the
 *   window holds fewer than `permits - 1` requests (none when
 *   `permits = 1`) and no shown call is on its way to the limiter, so they
 *   never wait inside the limiter in front of a shown page; a background
 *   call also waits [quietPeriods] periods after the last shown or
 *   look-ahead call.
 * So a held call never waits inside the limiter in front of a shown page,
 * and the total stays at or under the extension's own limit.
 *
 * The limit is not readable (R8 inlines it), so the gate learns it from
 * what it sees: [dispatched] gets each request's wait inside the limiter,
 * and a request that waited left the moment the oldest of the window's
 * `permits` requests turned one period old. Until a limit is learned every
 * call passes as before.
 */
internal class PaceGate(
    limit: Limit? = null,
    private val quietPeriods: Int = 6,
    private val clock: () -> Long,
) {
    data class Limit(val permits: Int, val periodMs: Long)

    /** The extension's limit as learned so far, null when not seen yet. */
    var limit: Limit? = limit
        private set

    /** When requests left for the network, oldest first. */
    private val sent = ArrayDeque<Long>()
    private var pendingShown = 0
    private var pendingOther = 0
    private var lastForeground = Long.MIN_VALUE / 2
    private var candidate: Limit? = null

    /**
     * Lets a call through now (returns 0; it then counts as on its way
     * until [dispatched] or [left]) or returns the milliseconds to wait
     * before asking again. Call under the owner's lock.
     */
    fun tryAdmit(tier: Tier): Long {
        val now = clock()
        if (tier == Tier.Shown) {
            pendingShown++
            lastForeground = now
            return 0
        }
        val l = limit
        if (l == null) {
            pendingOther++
            return 0
        }
        if (tier == Tier.Background) {
            val quietLeft = lastForeground + l.periodMs * quietPeriods - now
            if (quietLeft > 0) return quietLeft
        }
        if (pendingShown > 0) return RECHECK_MS
        val inWindow = sent.count { it > now - l.periodMs }
        // A call that fills the window would be held inside the limiter, and a
        // shown page arriving behind it is held there too (a cancelled one
        // still keeps its place): look-ahead and background go only into a
        // window with a permit to spare.
        val room = maxOf(1, l.permits - 1)
        if (inWindow + pendingOther < room) {
            pendingOther++
            if (tier == Tier.Ahead) lastForeground = now
            return 0
        }
        val oldest = sent.firstOrNull { it > now - l.periodMs } ?: return RECHECK_MS
        return maxOf(1L, oldest + l.periodMs - now)
    }

    /**
     * A request left the limiter for the network after [waitedMs] inside
     * it. [first] is false for a call's later requests (a redirect), which
     * were not counted as on their way. Returns a newly learned limit.
     */
    fun dispatched(tier: Tier, first: Boolean, waitedMs: Long): Limit? {
        val now = clock()
        if (first) left(tier)
        val learned = if (waitedMs >= WAITED_MS) learn(now) else null
        sent.addLast(now)
        while (sent.size > HISTORY) sent.removeFirst()
        if (tier == Tier.Shown) lastForeground = now
        return learned
    }

    /** A call that passed the gate ended without a request (cached, failed, cancelled). */
    fun left(tier: Tier) {
        if (tier == Tier.Shown) {
            if (pendingShown > 0) pendingShown--
        } else if (pendingOther > 0) {
            pendingOther--
        }
    }

    /** The user is at this source's chapter list or reader: downloads stay quiet. */
    fun touched() {
        lastForeground = clock()
    }

    /**
     * The request leaving at [now] waited for the oldest window entry to
     * turn one period old: with `k` permits that is the k-th last request
     * before it. The smallest `k` whose period no `k + 1` requests in a row
     * ever undercut is the limit. A sighting is taken only when seen twice
     * running (one alone may be noise: a burst of other calls in the history).
     */
    private fun learn(now: Long): Limit? {
        val past = sent.toList().asReversed()
        var seen: Limit? = null
        for (k in 1..minOf(MAX_PERMITS, past.size)) {
            val period = now - past[k - 1]
            if (period < MIN_PERIOD_MS) continue
            if (period > MAX_PERIOD_MS) break
            if (fits(k, period, now)) {
                seen = Limit(k, (period + ROUND_MS / 2) / ROUND_MS * ROUND_MS)
                break
            }
        }
        if (seen == null || seen == limit) {
            candidate = null
            return null
        }
        if (seen == candidate) {
            limit = seen
            candidate = null
            return seen
        }
        candidate = seen
        return null
    }

    private fun fits(k: Int, period: Long, now: Long): Boolean {
        val all = sent.toList() + now
        for (i in k until all.size) {
            if (all[i] - all[i - k] < period - SLACK_MS) return false
        }
        return true
    }

    private companion object {
        const val RECHECK_MS = 5L

        /** A shorter stay between connection and request is not a limiter's wait. */
        const val WAITED_MS = 40L
        const val HISTORY = 32
        const val MAX_PERMITS = 16
        const val MIN_PERIOD_MS = 200L
        const val MAX_PERIOD_MS = 30_000L
        const val SLACK_MS = 30L
        const val ROUND_MS = 50L
    }
}
