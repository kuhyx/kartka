package eu.kanade.tachiyomi.network

import android.content.Context
import android.content.SharedPreferences
import android.os.SystemClock
import android.util.Log
import eu.kanade.tachiyomi.network.interceptor.PaceGate
import eu.kanade.tachiyomi.network.interceptor.Tier
import kotlinx.coroutines.ThreadContextElement
import okhttp3.Call
import okhttp3.Connection
import okhttp3.EventListener
import okhttp3.Interceptor
import java.io.IOException
import java.util.Collections
import java.util.WeakHashMap
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext

/**
 * Wires [PaceGate] into the shared client: one gate per source, in front of
 * the limiter the extension brings itself (Keiyoushi's `rateLimit` is a
 * network interceptor inside the extension, out of kartka's reach).
 *
 * - `ExtChannel` puts a [Mark] (the source's gate and the call's tier) in
 *   the coroutine context of each source call.
 * - [factory] runs where the extension creates its OkHttp call, on the
 *   coroutine's thread, and gives the call a listener that knows both. This
 *   works however the extension then runs the call (Keiyoushi's own `await`
 *   enqueues it, so nothing of the coroutine is left on the request thread).
 * - [interceptor] holds a look-ahead or background call at the gate.
 * - The listener reports each request's stay between `connectionAcquired`
 *   and `requestHeadersStart`: the network interceptors, so the limiter's
 *   wait. The gate learns the limit from that.
 *
 * A learned limit is kept per source id across app starts, or the first
 * opens after a start would run beside unpaced downloads.
 */
object Pace {
    private const val TAG = "KartkaPace"
    private const val MAX_WAIT_MS = 100L

    /** A shown page that waited this long in the limiter is logged. */
    private const val SLOW_SHOWN_MS = 300L

    private val current = ThreadLocal<Mark>()
    private val gates = HashMap<Long, Gate>()
    private val listeners: MutableMap<Call, Listener> = Collections.synchronizedMap(WeakHashMap())

    @Volatile
    private var prefs: SharedPreferences? = null

    fun init(context: Context) {
        if (prefs == null) prefs = context.getSharedPreferences("kartka_pace", Context.MODE_PRIVATE)
    }

    /** One source's gate with its lock. */
    class Gate internal constructor(private val id: Long, limit: PaceGate.Limit?) {
        private val lock = Object()
        private val gate = PaceGate(limit, clock = SystemClock::elapsedRealtime)

        internal fun admit(call: Call, tier: Tier) = synchronized(lock) {
            var wait = gate.tryAdmit(tier)
            while (wait > 0) {
                if (call.isCanceled()) throw IOException("Canceled")
                try {
                    // Short, so a cancelled call leaves promptly.
                    lock.wait(minOf(wait, MAX_WAIT_MS))
                } catch (e: InterruptedException) {
                    Thread.currentThread().interrupt()
                    throw IOException("Canceled", e)
                }
                wait = gate.tryAdmit(tier)
            }
        }

        internal fun dispatched(tier: Tier, first: Boolean, waitedMs: Long) {
            val learned = synchronized(lock) {
                gate.dispatched(tier, first, waitedMs).also { lock.notifyAll() }
            }
            if (tier == Tier.Shown && waitedMs >= SLOW_SHOWN_MS) {
                Log.w(TAG, "source $id: a shown page waited $waitedMs ms in the extension's limiter")
            }
            if (learned != null) {
                Log.i(TAG, "source $id: limit ${learned.permits} per ${learned.periodMs} ms")
                prefs?.edit()?.putString(id.toString(), "${learned.permits}:${learned.periodMs}")?.apply()
            }
        }

        internal fun left(tier: Tier) = synchronized(lock) {
            gate.left(tier)
            lock.notifyAll()
        }

        internal fun touched() = synchronized(lock) { gate.touched() }
    }

    /** The gate of source [id], made on first use with the limit learned earlier. */
    fun gate(id: Long): Gate = synchronized(gates) {
        gates.getOrPut(id) { Gate(id, stored(id)) }
    }

    private fun stored(id: Long): PaceGate.Limit? {
        val parts = prefs?.getString(id.toString(), null)?.split(':') ?: return null
        val permits = parts.getOrNull(0)?.toIntOrNull() ?: return null
        val period = parts.getOrNull(1)?.toLongOrNull() ?: return null
        return if (permits > 0 && period > 0) PaceGate.Limit(permits, period) else null
    }

    /** The reader opens: downloads of every source stay quiet from now. */
    fun touchAll() {
        val all = synchronized(gates) { gates.values.toList() }
        all.forEach { it.touched() }
    }

    /** Carries a source call's gate and tier to [factory]. */
    class Mark internal constructor(internal val gate: Gate, internal val tier: Tier) :
        AbstractCoroutineContextElement(Key), ThreadContextElement<Mark?> {
        companion object Key : CoroutineContext.Key<Mark>

        override fun updateThreadContext(context: CoroutineContext): Mark? {
            val old = current.get()
            current.set(this)
            return old
        }

        override fun restoreThreadContext(context: CoroutineContext, oldState: Mark?) {
            if (oldState == null) current.remove() else current.set(oldState)
        }
    }

    fun mark(sourceId: Long, background: Boolean, ahead: Boolean): Mark =
        Mark(gate(sourceId), if (background) Tier.Background else if (ahead) Tier.Ahead else Tier.Shown)

    val factory = EventListener.Factory { call ->
        val mark = current.get() ?: return@Factory EventListener.NONE
        Listener(mark.gate, mark.tier).also { listeners[call] = it }
    }

    val interceptor = Interceptor { chain ->
        listeners[chain.call()]?.enter(chain.call())
        chain.proceed(chain.request())
    }

    private class Listener(private val gate: Gate, private val tier: Tier) : EventListener() {
        @Volatile
        private var pending = false

        @Volatile
        private var acquiredAt = 0L

        @Volatile
        private var enteredAt = 0L

        @Volatile
        private var gatedMs = 0L

        fun enter(call: Call) {
            // An interceptor before ours may retry: one count per request.
            if (pending) return
            enteredAt = SystemClock.elapsedRealtime()
            gate.admit(call, tier)
            gatedMs = SystemClock.elapsedRealtime() - enteredAt
            pending = true
        }

        override fun connectionAcquired(call: Call, connection: Connection) {
            acquiredAt = SystemClock.elapsedRealtime()
        }

        override fun requestHeadersStart(call: Call) {
            val waited = if (acquiredAt == 0L) 0L else SystemClock.elapsedRealtime() - acquiredAt
            val first = pending
            pending = false
            Log.i(TAG, "send $tier gated=$gatedMs limiter=$waited ${call.request().url.encodedPath.takeLast(40)}")
            gate.dispatched(tier, first, waited)
        }

        override fun callEnd(call: Call) = leave()

        override fun callFailed(call: Call, ioe: IOException) = leave()

        private fun leave() {
            if (!pending) return
            pending = false
            gate.left(tier)
        }
    }
}
