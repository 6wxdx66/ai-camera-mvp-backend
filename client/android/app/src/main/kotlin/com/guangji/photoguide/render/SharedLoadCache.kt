package com.guangji.photoguide.render

import java.util.concurrent.CompletableFuture
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.Executor

/** One shared computation per key; failed computations are evicted for explicit retry. */
class SharedLoadCache<K, V>(private val executor: Executor, private val loader: (K) -> V) {
    data class Load<V>(val future: CompletableFuture<V>, val hit: Boolean)
    private val entries = ConcurrentHashMap<K, CompletableFuture<V>>()
    fun request(key: K): Load<V> {
        val created = CompletableFuture<V>()
        val previous = entries.putIfAbsent(key, created)
        if (previous != null) return Load(previous, true)
        try { executor.execute {
            try { created.complete(loader(key)) }
            catch (error: Throwable) { entries.remove(key, created); created.completeExceptionally(error) }
        } } catch (error: Throwable) { entries.remove(key, created); created.completeExceptionally(error) }
        return Load(created, false)
    }
    fun ready(key: K): V? = entries[key]?.let { if (it.isDone && !it.isCompletedExceptionally) it.getNow(null) else null }
}

/** Only used on the owning GL thread. No handles survive a context close. */
class ContextResources<K,V>(private val release: (V) -> Unit) {
    private val entries = mutableMapOf<K,V>()
    fun contains(key: K) = entries.containsKey(key)
    fun get(key: K, create: () -> V): V = entries.getOrPut(key, create)
    fun clear() { entries.values.forEach(release); entries.clear() }
}
