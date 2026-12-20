package com.kuhy.kartka

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Canvas
import android.graphics.Color
import android.os.Handler
import android.os.Looper
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.ByteArrayOutputStream
import java.util.concurrent.Executors

/**
 * `kartka/image_shrink`: re-encodes a page or cover over kartka's 10 MB file
 * cap (lib/platform/size_cap.dart) as a JPEG that fits, on one background
 * thread (one decoded page in memory at a time). Answers null when the bytes
 * are not a decodable image or no encoding fits.
 */
class ImageShrinkChannel(messenger: BinaryMessenger) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "kartka/image_shrink").setMethodCallHandler { call, result ->
            if (call.method != "shrink") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val bytes = call.argument<ByteArray>("bytes")!!
            val maxBytes = call.argument<Int>("maxBytes")!!
            worker.execute {
                // Every failure names its cause: Dart keeps the original and
                // files it as a storage.oversized error report (a ticket).
                val (out, why) = try {
                    shrink(bytes, maxBytes)
                } catch (e: Throwable) {
                    null to "${e.javaClass.simpleName}: ${e.message}" // OutOfMemoryError included
                }
                main.post {
                    if (out != null) result.success(out) else result.error("cannot_shrink", why, null)
                }
            }
        }
    }

    companion object {
        // A decoded page this big is ~64 MB of ARGB; larger ones are subsampled.
        private const val MAX_PIXELS = 16_000_000L
        // JPEG's dimension limit, with a margin.
        private const val MAX_SIDE = 65_000
        private val QUALITIES = intArrayOf(90, 82, 74)

        /** The JPEG that fits, or null and why not. */
        fun shrink(bytes: ByteArray, maxBytes: Int): Pair<ByteArray?, String> {
            val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
            BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
            val w = bounds.outWidth.toLong()
            val h = bounds.outHeight.toLong()
            if (w <= 0 || h <= 0) {
                return null to "Android BitmapFactory cannot read this format"
            }
            var sample = 1
            while (w * h / (sample.toLong() * sample) > MAX_PIXELS ||
                maxOf(w, h) / sample > MAX_SIDE) sample *= 2
            val decoded = BitmapFactory.decodeByteArray(
                bytes, 0, bytes.size, BitmapFactory.Options().apply { inSampleSize = sample },
            ) ?: return null to "Android BitmapFactory failed to decode a ${w}x$h image"
            var bitmap = onWhite(decoded)
            try {
                repeat(8) {
                    for (q in QUALITIES) {
                        val out = ByteArrayOutputStream()
                        bitmap.compress(Bitmap.CompressFormat.JPEG, q, out)
                        if (out.size() <= maxBytes) return out.toByteArray() to ""
                    }
                    val nw = (bitmap.width * 3) / 4
                    val nh = (bitmap.height * 3) / 4
                    if (nw < 1 || nh < 1) return null to "downscaled to nothing from ${w}x$h"
                    val next = Bitmap.createScaledBitmap(bitmap, nw, nh, true)
                    bitmap.recycle()
                    bitmap = next
                }
                return null to "no JPEG fitted after 8 downscales from ${w}x$h"
            } finally {
                bitmap.recycle()
            }
        }

        // JPEG has no alpha: transparent pixels would turn black, so paint
        // the page onto white first.
        private fun onWhite(src: Bitmap): Bitmap {
            if (!src.hasAlpha()) return src
            val flat = Bitmap.createBitmap(src.width, src.height, Bitmap.Config.ARGB_8888)
            Canvas(flat).apply {
                drawColor(Color.WHITE)
                drawBitmap(src, 0f, 0f, null)
            }
            src.recycle()
            return flat
        }
    }
}
