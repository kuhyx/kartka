package com.kuhy.kartka.ext

import kotlinx.coroutines.CancellationException
import java.io.IOException

/**
 * The chapters [C] of the last manga listed, as their extension made them:
 * its page list may need what a chapter's url leaves out. AllManga's url is
 * only the number, and the manga stands in `SChapter.memo` (kartka: "getClass()
 * on a null object reference" on every open; 171 extensions read a memo).
 */
internal class ListedChapters<C : Any>(private val hasMore: (C) -> Boolean) {
    private val lists = linkedMapOf<String, Map<String, C>>()

    fun keep(manga: String, chapters: Map<String, C>) = synchronized(lists) {
        lists.remove(manga)
        lists[manga] = chapters
        while (lists.size > KEPT) lists.remove(lists.keys.first())
    }

    private fun find(manga: String, url: String): C? = synchronized(lists) { lists[manga]?.get(url) }

    /**
     * [ask] with the chapter at [url] as [manga] listed it, else with [bare],
     * which only has the url. An extension that fails on that before it asks
     * the site gets the listed one after all, from [list], which calls [keep].
     */
    suspend fun <T> open(manga: String?, url: String, bare: C, list: suspend () -> Unit, ask: suspend (C) -> T): T {
        if (manga == null) return ask(bare)
        find(manga, url)?.let { return ask(it) }
        try {
            return ask(bare)
        } catch (e: CancellationException) {
            throw e
        } catch (e: IOException) {
            throw e
        } catch (e: Exception) {
            // The chapter is gone from the list: Dart looks for its new url.
            if (e.message == "Refresh manga") throw e
            list()
            return ask(find(manga, url)?.takeIf(hasMore) ?: throw e)
        }
    }

    private companion object {
        const val KEPT = 12
    }
}
