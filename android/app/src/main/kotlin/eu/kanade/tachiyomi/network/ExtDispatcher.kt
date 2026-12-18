package eu.kanade.tachiyomi.network

import okhttp3.Dispatcher

/**
 * Calls to one host the reader can hold at the pace gate at once: look-aheads,
 * warms, a download chapter's pages, covers and chapter lists.
 */
internal const val EXT_HELD_PER_HOST = 24

/**
 * The extensions' dispatcher. [Pace.interceptor] holds a look-ahead or a
 * download in its dispatcher slot, and the extension's own limiter sleeps in
 * one too. OkHttp's default of 5 calls per host then left a shown page's call
 * queued in the dispatcher behind held look-aheads of the same image host,
 * however free the gate kept the limiter for it (reader.pagewait `waited on
 * prefetch`, 202997cb). The pace gate and the extension's limiter keep the
 * request rate; the dispatcher only has to let the shown call reach them.
 */
internal fun extDispatcher() = Dispatcher().apply {
    maxRequestsPerHost = EXT_HELD_PER_HOST + 8
    maxRequests = 4 * maxRequestsPerHost
}
