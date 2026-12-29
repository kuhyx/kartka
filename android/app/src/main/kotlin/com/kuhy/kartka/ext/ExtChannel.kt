package com.kuhy.kartka.ext

import android.app.Application
import eu.kanade.tachiyomi.network.AheadMark
import eu.kanade.tachiyomi.network.BackgroundMark
import eu.kanade.tachiyomi.network.Pace
import eu.kanade.tachiyomi.source.CatalogueSource
import eu.kanade.tachiyomi.source.model.Page
import eu.kanade.tachiyomi.source.model.SChapter
import eu.kanade.tachiyomi.source.model.SManga
import eu.kanade.tachiyomi.source.model.SMangaUpdate
import eu.kanade.tachiyomi.source.online.HttpSource
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.runInterruptible
import kotlinx.coroutines.withContext
import java.io.File
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.CoroutineContext
import kotlin.coroutines.EmptyCoroutineContext

/**
 * `kartka/ext`: Dart's door to the in-app extension runtime. Every call
 * runs off the main thread; errors come back as `ext_error` with the
 * extension's own message.
 */
class ExtChannel(private val app: Application, messenger: BinaryMessenger) {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val channel = MethodChannel(messenger, "kartka/ext")
    private var loader: ExtLoader? = null
    private val exts = linkedMapOf<String, LoadedExt>()

    // Tried out by the source check, never listed: package -> extension.
    private val trials = ConcurrentHashMap<String, Pair<LoadedExt, File>>()
    private val failed = linkedMapOf<String, String>()
    private val background = BackgroundCalls()
    private val ahead = BackgroundCalls()
    private val updates = Flights<SMangaUpdate>(scope, reuseMs = UPDATE_REUSE_MS)
    private val listed = ListedChapters<SChapter> { it.memo.isNotEmpty() }

    init {
        channel.setMethodCallHandler { call, result ->
            // On the main thread, so it lands before the reader's next call.
            if (call.method == "cancelBackground") {
                // The reader opens: downloads also stay out of the
                // extension's own limiter for a moment (Pace).
                Pace.touchAll()
                result.success(background.cancelAll())
                return@setMethodCallHandler
            }
            if (call.method == "touch") {
                Pace.touchAll()
                result.success(null)
                return@setMethodCallHandler
            }
            if (call.method == "cancelAhead") {
                result.success(ahead.cancelAll())
                return@setMethodCallHandler
            }
            val isBackground = call.argument<Boolean>("background") == true
            // The mark reaches the rate limiter, which keeps a permit free
            // for a shown page (RateWindow).
            val isAhead = call.argument<Boolean>("ahead") == true
            val tierMark = when {
                isBackground -> BackgroundMark
                isAhead -> AheadMark
                else -> EmptyCoroutineContext
            }
            // A source call also carries its source's gate, for a limiter
            // inside the extension (Pace).
            val sourceId = (call.argument<Any>("id") as? String)?.toLongOrNull()
            val context = if (sourceId == null) tierMark else tierMark + Pace.mark(sourceId, isBackground, isAhead)
            val job = scope.launch(context, start = CoroutineStart.LAZY) {
                val reply = try {
                    Result.success(handle(call))
                } catch (e: Throwable) {
                    Result.failure(e)
                }
                val cancelled = reply.isFailure && !isActive
                // A cancelled call still answers, or Dart waits forever.
                withContext(NonCancellable + Dispatchers.Main) {
                    if (cancelled) {
                        result.error("cancelled", "cancelled", null)
                        return@withContext
                    }
                    reply.fold(
                        { if (it === NotImplemented) result.notImplemented() else result.success(it) },
                        { result.error("ext_error", it.message ?: it.javaClass.name, it.javaClass.name) },
                    )
                }
            }
            if (isBackground) background.add(job)
            // A kept look-ahead call (a grid's cover) outlives the reader.
            if (isAhead && !isBackground && call.argument<Boolean>("keep") != true) ahead.add(job)
            job.start()
        }
    }

    private fun source(call: MethodCall): CatalogueSource {
        val id = call.argument<String>("id")!!.toLong()
        return exts.values.flatMap { it.sources }.firstOrNull { it.id == id }
            ?: trials.values.flatMap { it.first.sources }.firstOrNull { it.id == id }
            ?: throw ExtError("source $id is not installed")
    }

    private fun installedMap(): Map<String, Any?> = mapOf(
        "installed" to exts.values.map(ExtMaps::ext),
        "failed" to failed.toMap(),
    )

    private suspend fun handle(call: MethodCall): Any? = when (call.method) {
        "init" -> {
            call.argument<String>("userAgent")?.let { KartkaUserAgent.value = it }
            ExtHost.init(app)
            val l = ExtLoader(app, call.argument<List<String>>("trusted")!!.toSet())
            loader = l
            val (ok, bad) = l.loadAll()
            exts.clear()
            ok.forEach { exts[it.pkg] = it }
            failed.clear()
            failed.putAll(bad)
            installedMap()
        }
        "installed" -> installedMap()
        "install" -> {
            val tmp = File.createTempFile("ext", ".apk", app.cacheDir)
            tmp.writeBytes(call.argument<ByteArray>("apk")!!)
            val e = (loader ?: throw ExtError("call init first")).install(tmp)
            exts[e.pkg] = e
            failed.remove(e.pkg)
            ExtMaps.ext(e)
        }
        "uninstall" -> {
            val pkg = call.argument<String>("pkg")!!
            exts.remove(pkg)
            loader?.uninstall(pkg) ?: false
        }
        "trial" -> {
            val l = loader ?: throw ExtError("call init first")
            val tried = l.trial(call.argument<ByteArray>("apk")!!)
            trials.put(tried.first.pkg, tried)?.let { l.endTrial(it.second) }
            ExtMaps.ext(tried.first)
        }
        "endTrial" -> trials.remove(call.argument<String>("pkg")!!)?.let { loader?.endTrial(it.second) } ?: false
        "popular" -> ExtMaps.page(source(call).getPopularManga(call.argument<Int>("page")!!))
        "latest" -> ExtMaps.page(source(call).getLatestUpdates(call.argument<Int>("page")!!))
        "search" -> {
            val s = source(call)
            ExtMaps.page(s.getSearchManga(call.argument<Int>("page")!!, call.argument<String>("query")!!, s.getFilterList()))
        }
        "details" -> ExtMaps.manga(update(call).manga)
        "chapters" -> update(call).chapters.map(ExtMaps::chapter)
        "pages" -> {
            // The current MangaFire extension reads `chapter.name` in
            // getPageList: an unset lateinit name failed every open.
            val chapter = SChapter.create().apply {
                url = call.argument<String>("url")!!
                name = call.argument<String>("name") ?: ""
            }
            val source = source(call)
            val manga = call.argument<String>("manga")
            listed.open(
                manga?.let { "${source.id}|$it" },
                chapter.url,
                chapter,
                list = { update(call, manga!!) },
            ) { source.getPageList(it) }.map(ExtMaps::pageRef)
        }
        "image" -> image(call)
        else -> NotImplemented
    }

    /**
     * Details and chapters of one manga from ONE getMangaUpdate call.
     * Extensions refuse two concurrent calls for the same manga, and the
     * details screen asks for both at once, so a second request joins the
     * call already in flight.
     */
    private suspend fun update(call: MethodCall, url: String = call.argument<String>("url")!!): SMangaUpdate {
        val source = source(call)
        val ctx = currentCoroutineContext()
        val rank = when {
            ctx[BackgroundMark.Key] != null -> 2
            ctx[AheadMark.Key] != null -> 1
            else -> 0
        }
        // The call runs in the scope, not here: hand it the marks.
        val marks = listOfNotNull<CoroutineContext.Element>(ctx[Pace.Mark], ctx[BackgroundMark.Key], ctx[AheadMark.Key])
            .fold<CoroutineContext.Element, CoroutineContext>(EmptyCoroutineContext) { all, one -> all + one }
        return updates.join("${source.id}|$url", rank, marks) {
            source.getMangaUpdate(
                SManga.create().apply {
                    this.url = url
                    title = call.argument<String>("title") ?: ""
                },
                emptyList(),
                fetchDetails = true,
                fetchChapters = true,
            ).also { listed.keep("${source.id}|$url", it.chapters.associateBy(SChapter::url)) }
        }
    }

    /** Image bytes through the source's own client, so its interceptors run. */
    private suspend fun image(call: MethodCall): ByteArray {
        val s = source(call) as? HttpSource ?: throw ExtError("not an HTTP source")
        val page = Page(call.argument<Int>("index")!!, call.argument<String>("url") ?: "", call.argument<String>("imageUrl"))
        if (page.imageUrl.isNullOrEmpty()) page.imageUrl = s.getImageUrl(page)
        // Interruptible: most of a page's time is its body, read after the
        // call's own cancel hook is gone (cancelBackground).
        return s.getImage(page).use { runInterruptible { it.body.bytes() } }
    }

    private object NotImplemented

    private companion object {
        /** A manga's list a look-ahead caller takes without asking the source again. */
        const val UPDATE_REUSE_MS = 60_000L
    }
}
