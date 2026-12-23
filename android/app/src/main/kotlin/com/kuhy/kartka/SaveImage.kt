package com.kuhy.kartka

import android.content.ContentResolver
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.os.Handler
import android.os.Looper
import android.provider.MediaStore
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodChannel
import java.io.IOException
import java.util.concurrent.Executors

/**
 * `kartka/save_image`: puts a page the user held into the gallery, under
 * Pictures/Kartka, and answers that folder. MediaStore needs no permission
 * for an app's own images from Android 10 on; older versions get an error.
 */
class SaveImageChannel(messenger: BinaryMessenger, private val resolver: ContentResolver) {
    private val worker = Executors.newSingleThreadExecutor()
    private val main = Handler(Looper.getMainLooper())

    init {
        MethodChannel(messenger, "kartka/save_image").setMethodCallHandler { call, result ->
            if (call.method != "save") {
                result.notImplemented()
                return@setMethodCallHandler
            }
            val name = call.argument<String>("name")!!
            val mime = call.argument<String>("mime")!!
            val bytes = call.argument<ByteArray>("bytes")!!
            worker.execute {
                val failure = runCatching { save(name, mime, bytes) }.exceptionOrNull()
                main.post {
                    if (failure == null) result.success(FOLDER)
                    else result.error("cannot_save", "${failure.javaClass.simpleName}: ${failure.message}", null)
                }
            }
        }
    }

    private fun save(name: String, mime: String, bytes: ByteArray) {
        if (Build.VERSION.SDK_INT < 29) throw IOException("saving needs Android 10 or newer")
        val values = ContentValues().apply {
            put(MediaStore.Images.Media.DISPLAY_NAME, name)
            put(MediaStore.Images.Media.MIME_TYPE, mime)
            put(MediaStore.Images.Media.RELATIVE_PATH, FOLDER)
            // Hidden from the gallery until every byte is written.
            put(MediaStore.Images.Media.IS_PENDING, 1)
        }
        val uri = resolver.insert(
            MediaStore.Images.Media.getContentUri(MediaStore.VOLUME_EXTERNAL_PRIMARY), values,
        ) ?: throw IOException("MediaStore gave no place for $name")
        try {
            (resolver.openOutputStream(uri) ?: throw IOException("cannot write $uri"))
                .use { it.write(bytes) }
            val done = ContentValues().apply { put(MediaStore.Images.Media.IS_PENDING, 0) }
            if (resolver.update(uri, done, null, null) != 1) throw IOException("cannot publish $uri")
        } catch (e: Exception) {
            resolver.delete(uri, null, null) // No half-written image stays behind.
            throw e
        }
    }

    private companion object {
        val FOLDER = "${Environment.DIRECTORY_PICTURES}/Kartka"
    }
}
