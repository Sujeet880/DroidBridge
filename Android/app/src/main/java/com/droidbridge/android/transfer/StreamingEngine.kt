package com.droidbridge.android.transfer

import kotlinx.coroutines.ensureActive
import java.io.InputStream
import java.io.OutputStream
import java.security.MessageDigest
import kotlin.coroutines.coroutineContext

class IntegrityVerificationException(message: String) : Exception(message)
class SourceChangedException(message: String) : Exception(message)
class InsufficientStorageException(message: String) : Exception(message)
class UnsafePathException(message: String) : Exception(message)

data class StreamResult(
    val bytesTransferred: Long,
    val sha256Hex: String,
    val elapsedNanos: Long,
)

data class StreamProgress(
    val bytesTransferred: Long,
    val totalBytes: Long?,
    val bytesPerSecond: Double,
    val etaSeconds: Long?,
)

/**
 * Bounded-buffer streaming engine supporting >4 GiB files, incremental SHA-256,
 * coroutine cancellation, and monotonic-clock speed/ETA calculation.
 */
object StreamingEngine {

    const val DEFAULT_BUFFER_SIZE_BYTES = 128 * 1024 // 128 KiB (within 64-256 KiB bound)

    suspend fun copyAndHash(
        input: InputStream,
        output: OutputStream?,
        totalBytes: Long? = null,
        maxBytes: Long? = totalBytes,
        bufferSize: Int = DEFAULT_BUFFER_SIZE_BYTES,
        clockNanos: () -> Long = { System.nanoTime() },
        onProgress: ((StreamProgress) -> Unit)? = null,
    ): StreamResult {
        require(bufferSize in (64 * 1024)..(256 * 1024)) {
            "Buffer size must be within 64-256 KiB"
        }
        val digest = MessageDigest.getInstance("SHA-256")
        val buffer = ByteArray(bufferSize)
        var totalRead = 0L
        val startNanos = clockNanos()
        var lastReportNanos = startNanos

        while (true) {
            coroutineContext.ensureActive()
            val read = input.read(buffer)
            if (read == -1) break
            if (read > 0) {
                if (maxBytes != null && totalRead + read.toLong() > maxBytes) {
                    throw IntegrityVerificationException(
                        "Incoming stream exceeds expected $maxBytes bytes",
                    )
                }
                digest.update(buffer, 0, read)
                output?.write(buffer, 0, read)
                totalRead += read.toLong()

                val now = clockNanos()
                if (onProgress != null && now - lastReportNanos >= 100_000_000L) {
                    lastReportNanos = now
                    onProgress(buildProgress(totalRead, totalBytes, now - startNanos))
                }
            }
        }
        output?.flush()

        val elapsed = (clockNanos() - startNanos).coerceAtLeast(1L)
        onProgress?.invoke(buildProgress(totalRead, totalBytes, elapsed))

        val sha256Hex = digest.digest().joinToString(separator = "") { "%02x".format(it) }
        return StreamResult(
            bytesTransferred = totalRead,
            sha256Hex = sha256Hex,
            elapsedNanos = elapsed,
        )
    }

    fun formatSpeedAndEta(bytesPerSecond: Double, etaSeconds: Long?): String {
        if (bytesPerSecond <= 0.0) return "0 B/s"
        val mbPerSec = bytesPerSecond / (1024.0 * 1024.0)
        val speedStr = if (mbPerSec >= 0.1) {
            String.format(java.util.Locale.US, "%.1f MB/s", mbPerSec)
        } else {
            val kbPerSec = bytesPerSecond / 1024.0
            String.format(java.util.Locale.US, "%.0f KB/s", kbPerSec)
        }
        return if (etaSeconds != null && etaSeconds > 0L) {
            "$speedStr • ~${etaSeconds}s left"
        } else {
            speedStr
        }
    }

    private fun buildProgress(
        bytesTransferred: Long,
        totalBytes: Long?,
        elapsedNanos: Long,
    ): StreamProgress {
        val elapsedSec = elapsedNanos.toDouble() / 1_000_000_000.0
        val speed = if (elapsedSec > 0.05) bytesTransferred.toDouble() / elapsedSec else 0.0
        val eta = if (totalBytes != null && totalBytes > bytesTransferred && speed > 1.0) {
            ((totalBytes - bytesTransferred).toDouble() / speed).toLong().coerceAtLeast(1L)
        } else {
            null
        }
        return StreamProgress(
            bytesTransferred = bytesTransferred,
            totalBytes = totalBytes,
            bytesPerSecond = speed,
            etaSeconds = eta,
        )
    }
}
