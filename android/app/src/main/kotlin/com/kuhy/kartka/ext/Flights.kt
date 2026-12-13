package com.kuhy.kartka.ext

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Deferred
import kotlinx.coroutines.async
import kotlin.coroutines.CoroutineContext

/**
 * One call in flight per key, shared by the callers that ask for it while it
 * runs (extensions refuse two concurrent calls for the same manga). The call
 * runs in [scope], so it carries what the caller's context holds only if
 * the caller hands it over as `context`: the tier marks of the reader's
 * look-ahead or a download, or its requests would reach the source's limiter
 * unmarked and ahead of the next shown page (kartka: opens of 1.3-1.9 s
 * after the reader had asked for its chapter list).
 *
 * With [reuseMs] set, a look-ahead or background caller (rank above 0) is
 * answered by a result that finished less than [reuseMs] ago; a shown caller
 * always asks the source.
 *
 * A caller always joins the call in flight, whatever its rank (0 shown,
 * 1 look-ahead, 2 background): a more urgent caller starting its own call
 * beside it ran getMangaUpdate twice at once for one manga, which the
 * extension refuses (details.refresh, ecc16f64).
 */
internal class Flights<T>(
    private val scope: CoroutineScope,
    private val reuseMs: Long = 0,
    private val clock: () -> Long = System::currentTimeMillis,
) {
    private class Entry<T>(val rank: Int, val job: Deferred<T>)

    private class Done<T>(val at: Long, val value: T)

    private val running = hashMapOf<String, Entry<T>>()
    private val done = linkedMapOf<String, Done<T>>()

    suspend fun join(key: String, rank: Int, context: CoroutineContext, body: suspend () -> T): T {
        // A look-ahead caller takes a result that finished a moment ago: the
        // reader's chapter list came right after the details screen's own,
        // and its two calls landed in the limiter beside the next tap.
        if (rank > 0 && reuseMs > 0) {
            val hit = synchronized(running) { done[key]?.takeIf { clock() - it.at < reuseMs } }
            if (hit != null) return hit.value
        }
        val entry = synchronized(running) {
            val have = running[key]
            if (have != null) return@synchronized have
            var mine: Entry<T>? = null
            val job = scope.async(context) {
                try {
                    body().also {
                        if (reuseMs > 0) {
                            synchronized(running) {
                                done.remove(key)
                                done[key] = Done(clock(), it)
                                while (done.size > KEPT) done.remove(done.keys.first())
                            }
                        }
                    }
                } finally {
                    synchronized(running) { if (running[key] === mine) running.remove(key) }
                }
            }
            Entry(rank, job).also {
                mine = it
                running[key] = it
            }
        }
        return entry.job.await()
    }

    private companion object {
        const val KEPT = 8
    }
}
