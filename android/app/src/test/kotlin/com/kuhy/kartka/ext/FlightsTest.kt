package com.kuhy.kartka.ext

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineName
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Test
import java.util.concurrent.atomic.AtomicInteger

class FlightsTest {
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    /** The caller has joined, and waits, by the time `async` returns. */
    private val joined = CoroutineStart.UNDISPATCHED

    @Test
    fun theCallRunsWithTheContextTheCallerHandsOver() = runBlocking {
        val flights = Flights<String>(scope)
        val seen = flights.join("k", 1, CoroutineName("ahead")) {
            currentCoroutineContext()[CoroutineName]?.name ?: "none"
        }
        assertEquals("ahead", seen)
    }

    @Test
    fun callersOfTheSameRankShareOneCall() = runBlocking {
        val flights = Flights<Int>(scope)
        val gate = CompletableDeferred<Unit>()
        val runs = AtomicInteger()
        val body: suspend () -> Int = {
            gate.await()
            runs.incrementAndGet()
        }
        val a = async(start = joined) { flights.join("k", 1, CoroutineName("a"), body) }
        val b = async(start = joined) { flights.join("k", 1, CoroutineName("b"), body) }
        gate.complete(Unit)
        assertEquals(1, a.await())
        assertEquals(1, b.await())
        assertEquals(1, runs.get())
    }

    @Test
    fun aMoreUrgentCallerJoinsTheCallInFlightInsteadOfRunningBesideIt() = runBlocking {
        val flights = Flights<String>(scope)
        val gate = CompletableDeferred<Unit>()
        val running = AtomicInteger()
        val peak = AtomicInteger()
        val body: suspend (String) -> String = { name ->
            peak.accumulateAndGet(running.incrementAndGet()) { x, y -> maxOf(x, y) }
            gate.await()
            running.decrementAndGet()
            name
        }
        val ahead = async(start = joined) { flights.join("k", 1, CoroutineName("ahead")) { body("ahead") } }
        val shown = async(start = joined) { flights.join("k", 0, CoroutineName("shown")) { body("shown") } }
        gate.complete(Unit)
        assertEquals("ahead", ahead.await())
        assertEquals("ahead", shown.await())
        assertEquals(1, peak.get())
    }

    @Test
    fun aLessUrgentCallerJoinsAnUrgentOne() = runBlocking {
        val flights = Flights<String>(scope)
        val gate = CompletableDeferred<Unit>()
        val shown = async(start = joined) { flights.join("k", 0, CoroutineName("shown")) { gate.await(); "shown" } }
        val ahead = async(start = joined) { flights.join("k", 1, CoroutineName("ahead")) { "ahead" } }
        gate.complete(Unit)
        assertEquals("shown", shown.await())
        assertEquals("shown", ahead.await())
    }

    @Test
    fun aFinishedCallIsNotJoined() = runBlocking {
        val flights = Flights<Int>(scope)
        val runs = AtomicInteger()
        repeat(2) { flights.join("k", 0, CoroutineName("x")) { runs.incrementAndGet() } }
        assertEquals(2, runs.get())
    }

    @Test
    fun aLookAheadCallerTakesAResultThatFinishedAMomentAgo() = runBlocking {
        var now = 1_000L
        val flights = Flights<Int>(scope, reuseMs = 5_000, clock = { now })
        val runs = AtomicInteger()
        val body: suspend () -> Int = { runs.incrementAndGet() }
        assertEquals(1, flights.join("k", 0, CoroutineName("shown"), body))
        now += 4_000
        assertEquals(1, flights.join("k", 1, CoroutineName("ahead"), body))
        assertEquals(1, flights.join("k", 2, CoroutineName("background"), body))
        assertEquals(1, runs.get())
    }

    @Test
    fun aShownCallerAlwaysAsksTheSource() = runBlocking {
        var now = 1_000L
        val flights = Flights<Int>(scope, reuseMs = 5_000, clock = { now })
        val runs = AtomicInteger()
        repeat(2) {
            flights.join("k", 0, CoroutineName("shown")) { runs.incrementAndGet() }
            now += 10
        }
        assertEquals(2, runs.get())
    }

    @Test
    fun anOldResultIsNotTaken() = runBlocking {
        var now = 1_000L
        val flights = Flights<Int>(scope, reuseMs = 5_000, clock = { now })
        val runs = AtomicInteger()
        val body: suspend () -> Int = { runs.incrementAndGet() }
        flights.join("k", 0, CoroutineName("shown"), body)
        now += 5_000
        assertEquals(2, flights.join("k", 1, CoroutineName("ahead"), body))
    }

    @Test
    fun aFailedCallLeavesNothingToTake() = runBlocking {
        val flights = Flights<Int>(scope, reuseMs = 5_000, clock = { 1_000L })
        runCatching { flights.join("k", 0, CoroutineName("shown")) { error("down") } }
        assertEquals(7, flights.join("k", 1, CoroutineName("ahead")) { 7 })
    }
}
