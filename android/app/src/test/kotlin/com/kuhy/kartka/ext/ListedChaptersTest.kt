package com.kuhy.kartka.ext

import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Test
import java.io.IOException

class ListedChaptersTest {
    private class Chapter(val url: String, val memo: String = "")

    private val asked = mutableListOf<String>()
    private var lists = 0

    private val listed = ListedChapters<Chapter> { it.memo.isNotEmpty() }

    /** As AllManga: the url is a number, the manga is in the memo. */
    private fun needsMemo(c: Chapter): String {
        asked += c.memo
        check(c.memo.isNotEmpty()) { "getClass() on a null object reference" }
        return "${c.memo}/${c.url}"
    }

    private fun open(manga: String?, memo: String = "$manga", ask: (Chapter) -> String = ::needsMemo) = runBlocking {
        listed.open(
            manga,
            "2",
            Chapter("2"),
            list = {
                lists++
                listed.keep(manga!!, mapOf("2" to Chapter("2", memo)))
            },
        ) { ask(it) }
    }

    @Test
    fun `the listed chapter of the right manga is used, without a new listing`() {
        listed.keep("one", mapOf("2" to Chapter("2", "one")))
        listed.keep("two", mapOf("2" to Chapter("2", "two")))
        assertEquals("one/2", open("one"))
        assertEquals("two/2", open("two"))
        assertEquals(0, lists)
    }

    @Test
    fun `a chapter not listed yet is listed once when its url is not enough`() {
        assertEquals("one/2", open("one"))
        assertEquals("one/2", open("one"))
        assertEquals(1, lists)
        assertEquals(listOf("", "one", "one"), asked)
    }

    @Test
    fun `a url that is enough lists nothing`() {
        assertEquals("ok", open("one") { "ok" })
        assertEquals("ok", open(null) { "ok" })
        assertEquals(0, lists)
    }

    @Test
    fun `the first failure stands when the site refused or the list adds nothing`() {
        assertThrows(IOException::class.java) { open("one") { throw IOException("HTTP error 403") } }
        assertThrows(IllegalStateException::class.java) { open("one") { error("Refresh manga") } }
        assertEquals(0, lists)
        assertThrows(IllegalStateException::class.java) { open("one", memo = "") }
        assertEquals(1, lists)
    }
}
