package com.kuhy.kartka.ext

/**
 * Keeps the app alive when an extension fails in work of its own: in a
 * coroutine or a thread it started, where no call of ours can catch the
 * error. Such an error is logged and dropped. Every other one goes to
 * [next], which ends the app.
 */
class ExtCrashGuard(
    private val main: Thread,
    private val next: Thread.UncaughtExceptionHandler?,
    private val log: (Throwable) -> Unit,
) : Thread.UncaughtExceptionHandler {
    override fun uncaughtException(thread: Thread, e: Throwable) {
        // An app whose main thread ended hangs, so that error still ends it.
        if (thread !== main && fromExtension(e)) log(e) else next?.uncaughtException(thread, e)
    }

    private fun fromExtension(e: Throwable) = generateSequence(e) { it.cause }
        .take(MAX_CAUSES)
        .any { cause -> cause.stackTrace.any { !isOurs(it.className) } }

    /** Only the extension's own loader finds the classes in its APK. */
    private fun isOurs(name: String) = try {
        Class.forName(name, false, javaClass.classLoader)
        true
    } catch (_: ClassNotFoundException) {
        false
    }

    private companion object {
        const val MAX_CAUSES = 10
    }
}
