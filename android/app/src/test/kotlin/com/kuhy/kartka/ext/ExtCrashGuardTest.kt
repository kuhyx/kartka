package com.kuhy.kartka.ext

import org.junit.Assert.assertEquals
import org.junit.Test
import java.lang.reflect.Proxy
import java.net.URLClassLoader

class ExtCrashGuardTest {
    private val logged = mutableListOf<Throwable>()
    private val passedOn = mutableListOf<Throwable>()
    private val main = Thread()
    private val extension = loader()
    private val guard =
        ExtCrashGuard(main, { _, e -> passedOn += e }, { listOf(loader(), extension) }, { logged += it })

    private fun loader() = URLClassLoader(emptyArray(), javaClass.classLoader)

    /** The name of a class that only [loader] has: a proxy made in it. */
    private fun classOnlyIn(loader: ClassLoader): String =
        Proxy.newProxyInstance(loader, arrayOf(Runnable::class.java)) { _, _, _ -> null }.javaClass.name

    private fun errorIn(className: String) = NoClassDefFoundError("ProtoNumber").apply {
        stackTrace = arrayOf(StackTraceElement(className, "serializer", null, 1)) + stackTrace
    }

    /** An error thrown in a class that only the extension's APK has. */
    private fun extError() = errorIn(classOnlyIn(extension))

    @Test
    fun `an extension's own thread may fail`() {
        val e = extError()
        guard.uncaughtException(Thread(), e)
        assertEquals(listOf<Throwable>(e), logged)
        assertEquals(emptyList<Throwable>(), passedOn)
    }

    @Test
    fun `the cause counts too`() {
        val e = IllegalStateException(extError())
        guard.uncaughtException(Thread(), e)
        assertEquals(listOf<Throwable>(e), logged)
    }

    @Test
    fun `the app's own errors still end it`() {
        val e = IllegalStateException()
        guard.uncaughtException(Thread(), e)
        assertEquals(listOf<Throwable>(e), passedOn)
        assertEquals(emptyList<Throwable>(), logged)
    }

    @Test
    fun `a class neither the app nor an extension has still ends it`() {
        // As the WebView's: Android loads it with a loader of its own.
        val errors = listOf(errorIn(classOnlyIn(loader())), errorIn("org.chromium.Gone"))
        errors.forEach { guard.uncaughtException(Thread(), it) }
        assertEquals(errors, passedOn)
        assertEquals(emptyList<Throwable>(), logged)
    }

    @Test
    fun `an error on the main thread still ends the app`() {
        val e = extError()
        guard.uncaughtException(main, e)
        assertEquals(listOf<Throwable>(e), passedOn)
    }
}
