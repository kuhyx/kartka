package eu.kanade.tachiyomi.network

import okhttp3.Call
import okhttp3.Callback
import okhttp3.Dispatcher
import okhttp3.Interceptor
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.ResponseBody.Companion.toResponseBody
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.IOException
import java.util.concurrent.CountDownLatch
import java.util.concurrent.TimeUnit

/**
 * A look-ahead held at the pace gate (Pace.interceptor, an application
 * interceptor) keeps its dispatcher slot while it waits. With OkHttp's
 * default of 5 calls per host, a reader's look-aheads, warms and downloads
 * of one image host held there left the shown page's call queued in the
 * dispatcher behind them (reader.pagewait `waited on prefetch`, 202997cb).
 */
class ExtDispatcherTest {
    private val release = CountDownLatch(1)

    /** Holds every call to an `ahead` path, as the gate holds a look-ahead. */
    private val gate = Interceptor { chain ->
        if (chain.request().url.encodedPath.startsWith("/ahead")) release.await(10, TimeUnit.SECONDS)
        chain.proceed(chain.request())
    }

    /** Answers every call without a network. */
    private val host = Interceptor { chain ->
        Response.Builder().request(chain.request()).protocol(Protocol.HTTP_1_1).code(200).message("OK")
            .body("img".toResponseBody()).build()
    }

    private fun client(dispatcher: Dispatcher?) = OkHttpClient.Builder()
        .apply { if (dispatcher != null) dispatcher(dispatcher) }
        .addInterceptor(gate).addInterceptor(host).build()

    private fun Call.landed(): CountDownLatch {
        val done = CountDownLatch(1)
        enqueue(object : Callback {
            override fun onFailure(call: Call, e: IOException) = done.countDown()
            override fun onResponse(call: Call, response: Response) = response.use { done.countDown() }
        })
        return done
    }

    /** Whether a shown call lands within 1 s while [held] look-aheads of its host wait at the gate. */
    private fun shownLandsBeside(held: Int, dispatcher: Dispatcher?): Boolean {
        val c = client(dispatcher)
        try {
            repeat(held) { c.newCall(Request.Builder().url("https://img.example/ahead/$it").build()).landed() }
            return c.newCall(Request.Builder().url("https://img.example/shown").build()).landed()
                .await(1, TimeUnit.SECONDS)
        } finally {
            release.countDown()
            c.dispatcher.executorService.shutdown()
        }
    }

    @Test
    fun theDefaultDispatcherQueuesTheShownPageBehindHeldLookAheads() {
        // The case the reports match, on the client kartka had (no dispatcher set).
        assertTrue(!shownLandsBeside(held = 5, dispatcher = null))
    }

    @Test
    fun theShownPageLandsBesideEveryLookAheadTheReaderHolds() {
        assertTrue(shownLandsBeside(held = EXT_HELD_PER_HOST, dispatcher = extDispatcher()))
    }
}
