package eu.kanade.tachiyomi.network

import kotlinx.coroutines.ThreadContextElement
import okhttp3.Call
import java.util.Collections
import java.util.WeakHashMap
import kotlin.coroutines.AbstractCoroutineContextElement
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.coroutineContext

/**
 * A mark Dart puts on an extension call, so
 * [eu.kanade.tachiyomi.network.interceptor.RateLimitInterceptor] can keep
 * permits free for a shown page. Put in the coroutine context of such a call:
 * [tag] (kartka's copy of `await` in OkHttpExtensions) tags the OkHttp call
 * it enqueues, and for `execute()` run on the coroutine's own thread the
 * thread-local set here is read instead.
 */
abstract class CallMark(key: CoroutineContext.Key<*>) :
    AbstractCoroutineContextElement(key), ThreadContextElement<Boolean> {
    private val self = key
    private val onThread = ThreadLocal<Boolean>()
    private val calls: MutableSet<Call> = Collections.synchronizedSet(
        Collections.newSetFromMap(WeakHashMap()),
    )

    override fun updateThreadContext(context: CoroutineContext): Boolean {
        val old = onThread.get() == true
        onThread.set(true)
        return old
    }

    override fun restoreThreadContext(context: CoroutineContext, oldState: Boolean) {
        if (oldState) onThread.set(true) else onThread.remove()
    }

    /** Tags [call] when the calling coroutine carries this mark. */
    suspend fun tag(call: Call) {
        if (coroutineContext[self] != null) calls.add(call)
    }

    /** Whether [call] carries this mark, from its tag or its thread. */
    fun marks(call: Call): Boolean = onThread.get() == true || calls.contains(call)
}

/** The calls Dart started with `runAsBackground` (downloads, row prefetch). */
object BackgroundMark : CallMark(Key) {
    object Key : CoroutineContext.Key<BackgroundMark>

    /** Whether [call] is a background call, from its tag or its thread. */
    fun isBackground(call: Call): Boolean = marks(call)
}

/**
 * The calls Dart started with `runAsAhead`: the reader's look-ahead images,
 * chapter list and next chapter's page list. They are the reader's own work
 * but nobody waits on them, so a shown page's calls go first.
 */
object AheadMark : CallMark(Key) {
    object Key : CoroutineContext.Key<AheadMark>

    /** Whether [call] is a look-ahead call, from its tag or its thread. */
    fun isAhead(call: Call): Boolean = marks(call)
}
