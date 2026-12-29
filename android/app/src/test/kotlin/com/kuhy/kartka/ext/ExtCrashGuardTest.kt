package com.kuhy.kartka.ext

import org.junit.Assert.assertEquals
import org.junit.Test

class ExtCrashGuardTest {
    private val logged = mutableListOf<Throwable>()
    private val passedOn = mutableListOf<Throwable>()
    private val main = Thread()
    private val guard = ExtCrashGuard(main, { _, e -> passedOn += e }, { logged += it })

    /** An error thrown in a class that only the extension's APK has. */
    private fun extError(cause: Throwable? = null) = NoClassDefFoundError("ProtoNumber").apply {
        cause?.let(::initCause)
        stackTrace = arrayOf(StackTraceElement("n2", "serializer", null, 1)) + stackTrace
    }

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
    fun `an error on the main thread still ends the app`() {
        val e = extError()
        guard.uncaughtException(main, e)
        assertEquals(listOf<Throwable>(e), passedOn)
    }
}
