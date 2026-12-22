package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException
import java.lang.reflect.Proxy

class CloudflareInterceptorTest {
    private val request = Request.Builder().url("https://mangafire.to/manga/1").build()

    private fun answer(code: Int, body: String, vararg headers: Pair<String, String>): Response =
        Response.Builder().request(request).protocol(Protocol.HTTP_2).code(code).message("")
            .apply { headers.forEach { (k, v) -> header(k, v) } }
            .body(body.toResponseBody()).build()

    private fun run(response: Response): Response {
        val chain = Proxy.newProxyInstance(
            javaClass.classLoader,
            arrayOf(Interceptor.Chain::class.java),
        ) { _, method, _ -> if (method.name == "request") request else response }
        return CloudflareInterceptor().intercept(chain as Interceptor.Chain)
    }

    private fun errorOf(response: Response) =
        assertThrows(IOException::class.java) { run(response) }.message

    @Test
    fun aBlockOfTheNetworkIsNoChallenge() {
        val page = "<h1>Sorry, you have been blocked</h1>"
        assertEquals(
            "mangafire.to blocks this network (Cloudflare)",
            errorOf(answer(403, page, "Server" to "cloudflare")),
        )
    }

    @Test
    fun aChallengeIsSolvedInTheWebView() {
        val message = "Cloudflare challenge: open the source in WebView once"
        val page = "Just a moment..."
        assertEquals(message, errorOf(answer(403, page, "Server" to "cloudflare")))
        assertEquals(message, errorOf(answer(403, page, "cf-mitigated" to "challenge")))
    }

    @Test
    fun anyOtherAnswerPassesWithItsBody() {
        val passed = run(answer(200, "you have been blocked", "Server" to "cloudflare"))
        assertEquals("you have been blocked", passed.body.string())
    }
}
