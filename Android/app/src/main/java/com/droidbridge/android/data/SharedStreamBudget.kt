package com.droidbridge.android.data

import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

/**
 * Shared stream concurrency budget across both W2 batch transfers and Phase 3
 * remote filesystem streams:
 * - Maximum [maxPerPair] concurrent streams per paired Mac
 * - Maximum [maxDeviceWide] concurrent streams across the Android device
 */
class SharedStreamBudget(
    private val maxPerPair: Int = 2,
    private val maxDeviceWide: Int = 2,
) {
    private val deviceSemaphore = Semaphore(maxDeviceWide)
    private val pairSemaphores = ConcurrentHashMap<String, Semaphore>()
    private val activeCount = AtomicInteger(0)

    fun currentActiveStreams(): Int = activeCount.get()

    suspend fun <T> withStreamPermit(pairId: String, block: suspend () -> T): T {
        val pairKey = pairId.lowercase()
        val pairSem = pairSemaphores.computeIfAbsent(pairKey) { Semaphore(maxPerPair) }
        return deviceSemaphore.withPermit {
            pairSem.withPermit {
                activeCount.incrementAndGet()
                try {
                    block()
                } finally {
                    activeCount.decrementAndGet()
                }
            }
        }
    }
}
