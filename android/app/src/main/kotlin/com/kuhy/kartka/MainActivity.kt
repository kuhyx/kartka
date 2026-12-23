package com.kuhy.kartka

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.provider.Settings
import android.webkit.CookieManager
import com.kuhy.kartka.ext.ExtChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.plugin.common.MethodChannel
import java.io.File

class MainActivity : FlutterActivity() {
    // The WebView cookie jar for kartka's HTTP (docs/DOCS-contracts-webview.md
    // §5). getCookie returns the raw Cookie header, HttpOnly cookies included,
    // which webview_flutter's own getCookies mangles (it splits values on '=').
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // In-app Keiyoushi extensions: no Suwayomi server needed on Android.
        ExtChannel(application, flutterEngine.dartExecutor.binaryMessenger)
        // Downloads over the 10 MB file cap are re-encoded (ImageShrink.kt).
        ImageShrinkChannel(flutterEngine.dartExecutor.binaryMessenger)
        // A held page, saved to the gallery (SaveImage.kt).
        SaveImageChannel(flutterEngine.dartExecutor.binaryMessenger, contentResolver)
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kartka/webview_cookies")
            .setMethodCallHandler { call, result ->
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
        MethodChannel(flutterEngine.dartExecutor.binaryMessenger, "kartka/keep_storage")
            .setMethodCallHandler { call, result ->
                when (call.method) {
                    // The real app keeps the shared Kartka folder; any other packageName (a test slot) its own dir.
                    "dir" -> result.success(
                        if (Build.VERSION.SDK_INT >= 30 && Environment.isExternalStorageManager()) {
                            File(Environment.getExternalStorageDirectory(),
                                if (packageName == "com.kuhy.kartka") "Kartka" else packageName).path
                        } else null)
                    "request" -> {
                        if (Build.VERSION.SDK_INT >= 30) startActivity(Intent(
                            Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION,
                            Uri.parse("package:$packageName")))
                        result.success(null)
                    }
                    else -> result.notImplemented()
                }
            }
    }
}
