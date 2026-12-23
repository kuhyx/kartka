package eu.kanade.tachiyomi.network.interceptor

import okhttp3.Interceptor
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.lang.reflect.InvocationHandler
import java.lang.reflect.Proxy
import java.net.UnknownHostException

class ArchiveInterceptorTest {
    private val asked = mutableListOf<String>()
    private var busy = 0

    /** Asks for [url] while only the hosts in [alive] have an address. */
    private fun get(url: String, vararg alive: String): Response {
        val request = Request.Builder().url(url).build()
        val answers = InvocationHandler { _, method, args ->
            if (method.name == "request") return@InvocationHandler request
            val sent = args[0] as Request
            asked += sent.url.toString()
            if (sent.url.host !in alive) throw UnknownHostException(sent.url.host)
            val code = if (busy-- > 0) 503 else 200
            Response.Builder().request(sent).protocol(Protocol.HTTP_2).code(code)
                .message("").body("ok".toResponseBody()).build()
        }
        val chain = Proxy.newProxyInstance(
            javaClass.classLoader,
            arrayOf(Interceptor.Chain::class.java),
            answers,
        )
        return ArchiveInterceptor().intercept(chain as Interceptor.Chain)
    }

    private fun failure(url: String, vararg alive: String) =
        assertThrows(UnknownHostException::class.java) { get(url, *alive) }.message

    @Test
    fun aClosedSiteIsReadFromItsCopy() {
        val page = get("$SITE/comics/054.jpg", ARCHIVE)
        assertEquals("ok", page.body.string())
        assertEquals("$COPY/comics/054.jpg", asked.last())
        assertEquals("$SITE/comics/054.jpg", page.request.url.toString())
    }

    @Test
    fun aStripIsAskedForWhereItWasSaved() {
        get("$SITE/index.php?nro=93", ARCHIVE)
        assertEquals("$COPY/index.php?p=comic&nro=93", asked.last())
    }

    @Test
    fun aBusyArchiveIsAskedOnceMore() {
        busy = 1
        assertEquals(200, get("$SITE/index.php", ARCHIVE).code)
        busy = 2
        assertEquals(503, get("$SITE/index.php", ARCHIVE).code)
    }

    @Test
    fun aSiteThatAnswersIsAskedItself() {
        get("$SITE/index.php", "www.blastwave-comic.com", ARCHIVE)
        assertEquals(listOf("$SITE/index.php"), asked)
    }

    @Test
    fun offlineTheSiteItselfIsNamed() {
        assertEquals("www.blastwave-comic.com", failure("$SITE/index.php"))
    }

    @Test
    fun noOtherSiteIsReadFromACopy() {
        assertEquals("mangafire.to", failure("https://mangafire.to/manga/1", ARCHIVE))
        assertEquals(1, asked.size)
    }

    private companion object {
        const val SITE = "https://www.blastwave-comic.com"
        const val ARCHIVE = "web.archive.org"
        const val COPY = "https://web.archive.org/web/20261011id_/$SITE"
    }
}
