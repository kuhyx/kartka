package com.kuhy.kartka

import android.app.Application
import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.Settings
import android.webkit.CookieManager
import com.kuhy.kartka.ext.ExtChannel
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.dart.DartExecutor
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.File

/**
 * The Flutter engine of this process, for the screen and for the job
 * (SourceCheckJob.kt). There is only one: the app holds its files in memory,
 * so a second one would write over the changes of the first. A job without a
 * screen starts an engine; a screen that opens meanwhile takes it over; the
 * last of the two to leave ends it. Main thread only.
 */
object AppEngine {
    /** Tells main() to build no screen until one opens (lib/main.dart). */
    private const val JOB_ARG = "--job"

    /** How long Dart may save after the job's time is over. */
    private const val SAVE_MS = 3_000L

    private val main = Handler(Looper.getMainLooper())
    private var engine: FlutterEngine? = null
    private var channel: MethodChannel? = null
    private var shown = false

    /** Dart serves the job channel. */
    private var ready = false
    private var run: JobRun? = null

    /** The job's engine for a screen that opens, or null: it makes its own. */
    fun forScreen(): FlutterEngine? = engine.takeUnless { shown }

    /** A screen shows [e]. */
    fun show(app: Application, e: FlutterEngine) {
        if (engine == null) adopt(app, e)
        // A second screen beside the first: it works, but takes no jobs.
        else if (engine !== e) return connect(app, e.dartExecutor.binaryMessenger)
        shown = true
    }

    /** The screen of [e] closes; true when nothing uses [e] any more. */
    fun hide(e: FlutterEngine): Boolean {
        if (engine !== e) return true
        shown = false
        if (run != null) return false
        forget()
        return true
    }

    /** Android gives the app time off the screen. */
    fun start(app: Application, job: JobRun) {
        run = job
        if (engine == null) {
            val e = FlutterEngine(app)
            adopt(app, e)
            e.dartExecutor.executeDartEntrypoint(DartExecutor.DartEntrypoint.createDefault(), listOf(JOB_ARG))
        } else if (ready) {
            work(job)
        }
    }

    /** Android takes the time back: Dart saves, then an unseen engine ends. */
    fun stop() {
        run = null
        val e = engine ?: return
        if (!ready) return endUnused(e)
        channel?.invokeMethod("stop", null, answer { endUnused(e) })
        main.postDelayed({ endUnused(e) }, SAVE_MS)
    }

    private fun work(job: JobRun) = channel?.invokeMethod("start", null, answer {
        // Stopped meanwhile: Android was told already.
        if (run === job) {
            run = null
            job.finish()
            engine?.let(::endUnused)
        }
    })

    private fun endUnused(e: FlutterEngine) {
        if (engine !== e || shown || run != null) return
        forget()
        e.destroy()
    }

    private fun adopt(app: Application, e: FlutterEngine) {
        engine = e
        connect(app, e.dartExecutor.binaryMessenger)
        channel = MethodChannel(e.dartExecutor.binaryMessenger, "kartka/background_job").apply {
            setMethodCallHandler { call, result ->
                if (call.method != "ready") return@setMethodCallHandler result.notImplemented()
                ready = true
                result.success(null)
                run?.let(::work)
            }
        }
    }

    private fun forget() {
        engine = null
        channel = null
        ready = false
    }

    private fun answer(then: () -> Unit) = object : MethodChannel.Result {
        override fun success(result: Any?) = then()
        override fun error(code: String, message: String?, details: Any?) = then()
        override fun notImplemented() = then()
    }

    /** The app's own channels. */
    private fun connect(app: Application, messenger: BinaryMessenger) {
        // In-app Keiyoushi extensions: no Suwayomi server needed on Android.
        ExtChannel(app, messenger)
        // Downloads over the 10 MB file cap are re-encoded (ImageShrink.kt).
        ImageShrinkChannel(messenger)
        // A held page, saved to the gallery (SaveImage.kt).
        SaveImageChannel(messenger, app.contentResolver)
        // The WebView cookie jar for kartka's HTTP (docs/DOCS-contracts-webview.md
        // §5). getCookie returns the raw Cookie header, HttpOnly cookies included,
        // which webview_flutter's own getCookies mangles (it splits values on '=').
        MethodChannel(messenger, "kartka/webview_cookies").setMethodCallHandler { call, result ->
            when (call.method) {
                "getCookie" ->
                    result.success(CookieManager.getInstance().getCookie(call.arguments as String))
                "flush" -> {
                    CookieManager.getInstance().flush()
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
        MethodChannel(messenger, "kartka/keep_storage").setMethodCallHandler { call, result ->
            when (call.method) {
                // The real app keeps the shared Kartka folder; any other packageName (a test slot) its own dir.
                "dir" -> result.success(
                    if (Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager()) {
                        File(Environment.getExternalStorageDirectory(),
                            if (app.packageName == "com.kuhy.kartka") "Kartka" else app.packageName).path
                    } else null)
                "request" -> {
                    if (Build.VERSION.SDK_INT >= 30 && shown) app.startActivity(Intent(
                        Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                        Uri.parse("package:${app.packageName}")).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
                    result.success(null)
                }
                else -> result.notImplemented()
            }
        }
    }
}
