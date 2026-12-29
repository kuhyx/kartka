package com.kuhy.kartka

import android.content.Context
import android.os.Bundle
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

/** The app's screen; its engine is shared with the job (AppEngine.kt). */
class MainActivity : FlutterActivity() {
    private var unused = true

    override fun onCreate(savedInstanceState: Bundle?) {
        super.onCreate(savedInstanceState)
        SourceCheckJob.schedule(this)
    }

    override fun provideFlutterEngine(context: Context): FlutterEngine? = AppEngine.forScreen()

    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        AppEngine.show(application, flutterEngine)
    }

    override fun cleanUpFlutterEngine(flutterEngine: FlutterEngine) {
        super.cleanUpFlutterEngine(flutterEngine)
        unused = AppEngine.hide(flutterEngine)
    }

    // Asked right after cleanUpFlutterEngine: a job may still use the engine.
    override fun shouldDestroyEngineWithHost(): Boolean = unused
}
