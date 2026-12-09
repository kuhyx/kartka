package eu.kanade.tachiyomi.network.interceptor

import java.util.ArrayDeque

/**
 * The admission rule of [RateLimitInterceptor], with no Android import and
 * an injected clock so a plain JUnit test can drive it.
 *
 * At most [permits] foreground admissions per [periodMs] (the limit the
 * extension declared): a shown page's calls (an open's page list and page 1)
 * are limited exactly as the extension asks and never wait for a download.
 * A background call (a download) is admitted only while the window holds
 * fewer than `permits - 1` entries (one when `permits = 1`) and only after
 * [quietPeriods] periods without a foreground admission, so downloads leave
 * the window empty while pages are being opened or turned.
 *
 * A look-ahead call ([Tier.Ahead]) is limited the same way but yields to a
 * shown page's call that is waiting, and a shown page's call ignores the
 * look-ahead entries in the window like it ignores a download's: leaving a
 * chapter left its look-ahead images and chapter list in the queue, and the
 * next open's page 1 waited behind them (kartka: 1.4-1.6 s on the 4th and
 * 5th open in a row).
 *
 * Why foreground ignores background entries: an open needs two calls in a
 * row. With one download admitted a moment before the tap, the second call
 * waited for that entry to expire, up to a second, however the permits were
 * split (kartka, 64f0bd6f: opens beside downloads took 1.2-1.8 s). So the
 * window may hold one background entry on top of the foreground permits:
 * at most `permits + 1` calls per period in the worst case (`permits` when
 * no download ran), only when a tap lands right after a download.
 */
internal enum class Tier {
    /** A shown page's call (an open's page list and page 1). */
    Shown,

    /** The reader's own look-ahead (later pages, chapter list): after a shown one. */
    Ahead,

    /** A download or row prefetch. */
    Background,
}

internal class RateWindow(
    private val permits: Int,
    private val periodMs: Long,
    quietPeriods: Int = 2,
    private val clock: () -> Long,
) {
    private val quietMs = periodMs * quietPeriods
    private var lastForeground = Long.MIN_VALUE / 2

    private val foreground = ArrayDeque<Long>()
    private val ahead = ArrayDeque<Long>()
    private val background = ArrayDeque<Long>()
    private var foregroundWaiting = 0

    /** The time the last admission was stamped with, for [refund]. */
    var lastStamp = 0L
        private set

    /** Most entries the window may hold for a background call to join. */
    private val backgroundLimit = if (permits <= 1) 1 else permits - 1

    private fun expire(queue: ArrayDeque<Long>, now: Long) {
        while (!queue.isEmpty() && queue.first <= now - periodMs) queue.removeFirst()
    }

    /**
     * Admits a call now (returns 0) or returns the milliseconds to wait
     * before asking again. Call under the owner's lock.
     */
    fun tryAdmit(tier: Tier): Long {
        val now = clock()
        expire(foreground, now)
        expire(ahead, now)
        expire(background, now)
        val total = foreground.size + ahead.size + background.size
        if (tier == Tier.Ahead) {
            if (foregroundWaiting > 0) return RECHECK_MS
            if (foreground.size + ahead.size < permits) {
                ahead.addLast(now)
                lastStamp = now
                lastForeground = now
                return 0
            }
            return maxOf(1L, oldest() + periodMs - now)
        }
        if (tier == Tier.Background) {
            val quietLeft = lastForeground + quietMs - now
            if (quietLeft > 0) return quietLeft
            // A background call also yields to a foreground one already waiting.
            if (total < backgroundLimit) {
                if (foregroundWaiting > 0) return RECHECK_MS
                background.addLast(now)
                lastStamp = now
                return 0
            }
            return maxOf(1L, oldest() + periodMs - now)
        }
        if (foreground.size < permits && total <= permits + 1) {
            foreground.addLast(now)
            lastStamp = now
            lastForeground = now
            return 0
        }
        val untilForeground = if (foreground.size >= permits) {
            foreground.elementAt(foreground.size - permits) + periodMs - now
        } else {
            0L
        }
        return maxOf(1L, untilForeground, oldest() + periodMs - now)
    }

    private fun oldest(): Long = minOf(
        foreground.peekFirst() ?: Long.MAX_VALUE,
        background.peekFirst() ?: Long.MAX_VALUE,
        ahead.peekFirst() ?: Long.MAX_VALUE,
    )

    /** A foreground call began waiting for a permit. */
    fun foregroundWait() {
        foregroundWaiting++
    }

    /** That foreground call got its permit or gave up. */
    fun foregroundDone() {
        if (foregroundWaiting > 0) foregroundWaiting--
    }

    /** A cached response used no request: gives its permit back. */
    fun refund(timestamp: Long) {
        if (foreground.removeFirstOccurrence(timestamp)) return
        if (!ahead.removeFirstOccurrence(timestamp)) background.removeFirstOccurrence(timestamp)
    }

    private companion object {
        const val RECHECK_MS = 5L
    }
}
