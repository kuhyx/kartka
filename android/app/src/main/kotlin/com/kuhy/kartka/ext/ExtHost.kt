package com.kuhy.kartka.ext

import android.app.Application
import android.content.Context
import android.os.Looper
import android.util.Log
import eu.kanade.tachiyomi.network.NetworkHelper
import java.util.Collections
import java.util.WeakHashMap
import kotlinx.serialization.json.Json
import kotlinx.serialization.protobuf.ProtoBuf
import uy.kohesive.injekt.Injekt
import uy.kohesive.injekt.api.addSingleton
import uy.kohesive.injekt.api.addSingletonFactory
import uy.kohesive.injekt.api.fullType

/**
 * The services a loaded Tachiyomi/Keiyoushi extension pulls from Injekt:
 * the app context, the shared HTTP client, a lenient Json and ProtoBuf.
 */
object ExtHost {
    @Volatile
    private var ready = false

    // Weak: a tried-out extension's loader goes once nothing of it runs.
    private val loaders = Collections.newSetFromMap(WeakHashMap<ClassLoader, Boolean>())

    var versionCode: Int = 0
        private set
    var versionName: String = ""
        private set

    /** Tells the crash guard that [loader] holds an extension's classes. */
    fun addLoader(loader: ClassLoader) {
        synchronized(loaders) { loaders += loader }
    }

    @Synchronized
    fun init(app: Application) {
        if (ready) return
        Thread.setDefaultUncaughtExceptionHandler(
            ExtCrashGuard(
                Looper.getMainLooper().thread,
                Thread.getDefaultUncaughtExceptionHandler(),
                { synchronized(loaders) { ArrayList(loaders) } },
            ) {
                Log.w("ExtCrashGuard", "an extension failed in its own work", it)
            },
        )
        val info = app.packageManager.getPackageInfo(app.packageName, 0)
        @Suppress("DEPRECATION")
        versionCode = info.versionCode
        versionName = info.versionName.orEmpty()
        Injekt.addSingleton(fullType<Application>(), app)
        Injekt.addSingleton(fullType<Context>(), app)
        Injekt.addSingletonFactory { NetworkHelper(app) }
        Injekt.addSingletonFactory {
            Json {
                ignoreUnknownKeys = true
                explicitNulls = false
            }
        }
        Injekt.addSingletonFactory<ProtoBuf> { ProtoBuf }
        ready = true
    }
}
