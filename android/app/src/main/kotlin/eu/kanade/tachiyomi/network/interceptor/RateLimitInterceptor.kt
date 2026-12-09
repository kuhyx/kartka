package eu.kanade.tachiyomi.network.interceptor

import android.os.SystemClock
import eu.kanade.tachiyomi.network.AheadMark
import eu.kanade.tachiyomi.network.BackgroundMark
import okhttp3.Call
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Response
import java.io.IOException
import java.util.concurrent.TimeUnit
import kotlin.time.Duration
import kotlin.time.Duration.Companion.seconds
import kotlin.time.toDuration
import kotlin.time.toDurationUnit

@Deprecated("Use the version with kotlin.time APIs instead.")
fun OkHttpClient.Builder.rateLimit(
    permits: Int,
    period: Long = 1,
    unit: TimeUnit = TimeUnit.SECONDS,
) = addInterceptor(RateLimitInterceptor(null, permits, period.toDuration(unit.toDurationUnit())))

fun OkHttpClient.Builder.rateLimit(permits: Int, period: Duration = 1.seconds) =
    addInterceptor(RateLimitInterceptor(null, permits, period))

/**
 * The extension's own limit (`rateLimit(permits, period)`), kept exactly, with
 * one addition: a background call (a download) leaves one permit free for a
 * shown page, see [RateWindow]. Foreground traffic is limited as before.
 */
@Suppress("PLATFORM_CLASS_MAPPED_TO_KOTLIN")
internal class RateLimitInterceptor(
    private val host: String?,
    permits: Int,
    period: Duration,
) : Interceptor {

    private val window = RateWindow(permits, period.inWholeMilliseconds, clock = SystemClock::elapsedRealtime)
    private val lock = Object()

    override fun intercept(chain: Interceptor.Chain): Response {
        val call = chain.call()
        if (call.isCanceled()) throw IOException("Canceled")

        val request = chain.request()
        when (host) {
            null, request.url.host -> {} // need rate limit
            else -> return chain.proceed(request)
        }

        val background = BackgroundMark.isBackground(call)
        val tier = if (background) Tier.Background else if (AheadMark.isAhead(call)) Tier.Ahead else Tier.Shown
        val timestamp = admit(call, tier)

        val response = chain.proceed(request)
        if (response.networkResponse == null) { // response is cached, remove it from queue
            synchronized(lock) {
                window.refund(timestamp)
                lock.notifyAll()
            }
        }

        return response
    }

    /** Blocks until the window admits the call; returns its stamp. */
    private fun admit(call: Call, tier: Tier): Long = synchronized(lock) {
        if (tier == Tier.Shown) window.foregroundWait()
        try {
            var wait = window.tryAdmit(tier)
            while (wait > 0) {
                if (call.isCanceled()) throw IOException("Canceled")
                try {
                    // Short, so a cancelled call leaves the queue promptly.
                    lock.wait(minOf(wait, MAX_WAIT_MS))
                } catch (e: InterruptedException) {
                    Thread.currentThread().interrupt()
                    throw IOException("Canceled", e)
                }
                wait = window.tryAdmit(tier)
            }
            window.lastStamp
        } finally {
            if (tier == Tier.Shown) window.foregroundDone()
            lock.notifyAll()
        }
    }

    private companion object {
        const val MAX_WAIT_MS = 100L
    }
}
