package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Response
import java.io.IOException

/**
 * Kartka's stand-in for Mihon's Cloudflare solver. Keiyoushi's lib refuses
 * a default client without an interceptor of this simple name, and adds
 * its own interceptors after it.
 *
 * It does not solve challenges (no hidden WebView). It turns a challenge
 * page into a clear error instead: solving it once in kartka's in-app
 * WebView ("Open in WebView") sets the cookie, which the shared
 * [eu.kanade.tachiyomi.network.AndroidCookieJar] then sends. A site that
 * blocks the network's address shows its block in the WebView too, so that
 * gets an error of its own (MangaFire, bcf6a474).
 */
class CloudflareInterceptor : Interceptor {

    override fun intercept(chain: Interceptor.Chain): Response {
        val response = chain.proceed(chain.request())
        if (!isChallenge(response)) return response
        val blocked = isBlock(response)
        response.close()
        if (blocked) {
            throw IOException("${response.request.url.host} blocks this network (Cloudflare)")
        }
        throw IOException("Cloudflare challenge: open the source in WebView once")
    }

    private fun isChallenge(response: Response): Boolean =
        response.header("cf-mitigated") == "challenge" ||
            (response.code in CHALLENGE_CODES && response.header("Server") in SERVER_NAMES)

    /** Cloudflare's "you have been blocked" page: nothing in it to solve. */
    private fun isBlock(response: Response): Boolean =
        response.header("cf-mitigated") == null &&
            response.peekBody(PAGE_BYTES).string().contains(BLOCK_MARK)

    private companion object {
        const val PAGE_BYTES = 16L * 1024
        const val BLOCK_MARK = "you have been blocked"
        val CHALLENGE_CODES = setOf(403, 503)
        val SERVER_NAMES = setOf("cloudflare-nginx", "cloudflare")
    }
}
