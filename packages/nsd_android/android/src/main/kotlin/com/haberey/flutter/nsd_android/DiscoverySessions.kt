package com.haberey.flutter.nsd_android

internal class DiscoverySessions<L : Any>(
    private val acquire: () -> Unit,
    private val release: () -> Unit
) {
    private class Session<L>(val listener: L, var stopping: Any? = null)
    private val sessions = mutableMapOf<String, Session<L>>()

    @Synchronized
    fun begin(handle: String, listener: L) {
        check(!sessions.containsKey(handle))
        acquire()
        sessions[handle] = Session(listener)
    }

    @Synchronized
    fun current(handle: String, listener: L): Boolean = sessions[handle]?.listener === listener

    @Synchronized
    fun finish(handle: String, listener: L): Boolean {
        if (!current(handle, listener)) return false
        sessions.remove(handle)
        release()
        return true
    }

    @Synchronized
    fun stopFailed(handle: String, listener: L): Boolean {
        if (!current(handle, listener)) return false
        sessions[handle]!!.stopping = null
        return true
    }

    @Synchronized
    fun stopTicket(handle: String, listener: L): Any? =
        if (current(handle, listener)) sessions[handle]?.stopping else null

    @Synchronized
    fun timeout(handle: String, listener: L, ticket: Any): Boolean {
        if (!current(handle, listener) || sessions[handle]?.stopping !== ticket) return false
        sessions[handle]!!.stopping = null
        return true
    }

    @Synchronized
    fun stop(handle: String, operation: (L) -> Unit): Boolean {
        val session = sessions[handle] ?: return false
        if (session.stopping != null) return true
        session.stopping = Any()
        try {
            operation(session.listener)
        } catch (_: IllegalArgumentException) {
            finish(handle, session.listener)
            return false
        } catch (failure: Throwable) {
            session.stopping = null
            throw failure
        }
        return true
    }

    @Synchronized
    fun close(operation: (L) -> Unit) {
        val active = sessions.values.toList()
        sessions.clear()
        active.forEach {
            try { operation(it.listener) } catch (_: Exception) { }
            finally { release() }
        }
    }
}
