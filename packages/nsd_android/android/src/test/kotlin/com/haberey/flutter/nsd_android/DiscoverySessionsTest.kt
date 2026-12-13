package com.haberey.flutter.nsd_android

import org.junit.Assert.*
import org.junit.Test

class DiscoverySessionsTest {
    private class Fixture {
        var held = 0
        var released = 0
        val sessions = DiscoverySessions<Any>({ held++ }, {
            check(held > 0)
            held--
            released++
        })
    }
    @Test fun startFailureReleasesExactlyOnce() {
        val f = Fixture(); val listener = Any()
        f.sessions.begin("a", listener)
        assertTrue(f.sessions.finish("a", listener))
        assertFalse(f.sessions.finish("a", listener))
        assertEquals(0, f.held); assertEquals(1, f.released)
    }
    @Test fun failedStopRetainsLockAndCanRetry() {
        val f = Fixture(); val listener = Any(); var stops = 0
        f.sessions.begin("a", listener)
        f.sessions.stop("a") { stops++ }
        f.sessions.stop("a") { stops++ }
        assertEquals(1, stops); assertEquals(1, f.held)
        assertTrue(f.sessions.stopFailed("a", listener))
        f.sessions.stop("a") { stops++ }
        assertEquals(2, stops); assertEquals(1, f.held)
        f.sessions.finish("a", listener)
        assertFalse(f.sessions.stop("a") { fail("already stopped") })
        assertEquals(1, f.released)
    }
    @Test fun synchronousFailureAllowsRetry() {
        val f = Fixture(); val listener = Any()
        f.sessions.begin("a", listener)
        try { f.sessions.stop("a") { throw IllegalStateException("temporary") }; fail() }
        catch (_: IllegalStateException) { }
        assertEquals(1, f.held)
        assertTrue(f.sessions.stop("a") { })
        f.sessions.finish("a", listener)
        assertEquals(0, f.held)
    }
    @Test fun unregisteredListenerIsAlreadyStopped() {
        val f = Fixture(); val listener = Any()
        f.sessions.begin("a", listener)
        assertFalse(f.sessions.stop("a") { throw IllegalArgumentException("not registered") })
        assertEquals(0, f.held)
        assertFalse(f.sessions.finish("a", listener))
    }
    @Test fun staleCallbackCannotReleaseNewSession() {
        val f = Fixture(); val old = Any(); val current = Any()
        f.sessions.begin("a", old); f.sessions.finish("a", old)
        f.sessions.begin("a", current)
        assertFalse(f.sessions.finish("a", old))
        assertFalse(f.sessions.stopFailed("a", old))
        assertEquals(1, f.held)
        f.sessions.finish("a", current)
        assertEquals(0, f.held)
    }
    @Test fun detachReleasesAllEvenWhenNativeStopFails() {
        val f = Fixture(); val a = Any(); val b = Any()
        f.sessions.begin("a", a); f.sessions.begin("b", b)
        f.sessions.close { throw IllegalStateException("shutdown") }
        assertEquals(0, f.held); assertEquals(2, f.released)
        assertFalse(f.sessions.finish("a", a))
        f.sessions.close { fail("duplicate shutdown") }
        assertEquals(2, f.released)
    }
    @Test fun timeoutAllowsRetryAndOldTimeoutCannotCancelNewAttempt() {
        val f = Fixture(); val listener = Any(); var stops = 0
        f.sessions.begin("a", listener)
        f.sessions.stop("a") { stops++ }
        val first = f.sessions.stopTicket("a", listener)!!
        assertTrue(f.sessions.timeout("a", listener, first))
        f.sessions.stop("a") { stops++ }
        val second = f.sessions.stopTicket("a", listener)!!
        assertFalse(f.sessions.timeout("a", listener, first))
        assertSame(second, f.sessions.stopTicket("a", listener))
        assertEquals(2, stops); assertEquals(1, f.held)
        f.sessions.finish("a", listener)
        assertFalse(f.sessions.timeout("a", listener, second))
        assertEquals(1, f.released)
    }

}
