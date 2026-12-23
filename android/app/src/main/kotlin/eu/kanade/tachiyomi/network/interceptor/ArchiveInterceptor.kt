package eu.kanade.tachiyomi.network.interceptor

import okhttp3.HttpUrl
import okhttp3.HttpUrl.Companion.toHttpUrl
import okhttp3.Interceptor
import okhttp3.Request
import okhttp3.Response
import java.net.UnknownHostException

/**
 * Reads a site that closed from the Internet Archive's copy of it, so its
 * manga still open (Gone with the Blastwave, bcf6a474).
 *
 * Only once the site's name has no address: should it come back, it is asked
 * itself. Only the [SITES] named here: the copy of a living site whose name
 * fails for a moment would list fewer chapters than it has.
 */
class ArchiveInterceptor : Interceptor {

    override fun intercept(chain: Interceptor.Chain): Response {
        val request = chain.request()
        return try {
            chain.proceed(request)
        } catch (gone: UnknownHostException) {
            val copy = SITES[request.url.host]?.invoke(request.url) ?: throw gone
            val answer = try {
                askTwice(chain, request.newBuilder().url(copy).build())
            } catch (_: UnknownHostException) {
                // No name has an address: the phone is offline.
                throw gone
            }
            // As the site's own answer: the extension resolves links by it.
            answer.newBuilder().request(request).build()
        }
    }

    /** The archive answers about one request in 16 with 503 (2026-12-23). */
    private fun askTwice(chain: Interceptor.Chain, request: Request): Response {
        val first = chain.proceed(request)
        if (first.code != BUSY) return first
        first.close()
        return chain.proceed(request)
    }

    private companion object {
        const val BUSY = 503

        /** A closed site's host, and where the copy of one of its URLs is. */
        val SITES = mapOf<String, (HttpUrl) -> HttpUrl>(
            "www.blastwave-comic.com" to { url ->
                // A strip was saved at the address the site links, which
                // names the page kind too.
                val strip = url.queryParameter("nro")
                val saved = if (strip == null) {
                    url
                } else {
                    url.newBuilder().query("p=comic&nro=$strip").build()
                }
                copyOf(saved, "20261011")
            },
        )

        /** The copy nearest to [day], as the site sent it (`id_`). */
        fun copyOf(url: HttpUrl, day: String): HttpUrl =
            "https://web.archive.org/web/${day}id_/$url".toHttpUrl()
    }
}
