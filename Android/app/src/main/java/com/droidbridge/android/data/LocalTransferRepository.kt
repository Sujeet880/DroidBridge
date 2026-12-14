package com.droidbridge.android.data

import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.text.DateFormat
import java.util.Date
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap

class BatchLimitExceededException(message: String) : Exception(message)

/**
 * Production local transfer session manager and persistent history repository.
 * - Enforces max 2 concurrent active batches
 * - Isolates independent session Jobs and cancellation
 * - Persists terminal records to [TransferHistoryStore]
 */
class LocalTransferRepository(
    private val historyStore: TransferHistoryStore,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) : TransferRepository {

    override val isDemoModeEnabled: Boolean = false

    private val _activeTransfers = MutableStateFlow<List<ActiveTransfer>>(emptyList())
    override val activeTransfers: StateFlow<List<ActiveTransfer>> = _activeTransfers.asStateFlow()

    private val _history = MutableStateFlow(historyStore.loadHistory())
    override val history: StateFlow<List<TransferRecord>> = _history.asStateFlow()

    private val activeJobs = ConcurrentHashMap<String, Job>()
    private val cleanupCallbacks = ConcurrentHashMap<String, () -> Unit>()
    private val sessionLock = Any()

    fun startSession(
        fileName: String,
        deviceId: String,
        deviceName: String,
        direction: TransferDirection,
        totalBytes: Long?,
        onCleanup: (() -> Unit)? = null,
        transferId: String = UUID.randomUUID().toString(),
        block: suspend (sessionId: String) -> Unit,
    ): String {
        synchronized(sessionLock) {
            val activeCount = _activeTransfers.value.count { it.status == TransferStatus.IN_PROGRESS }
            if (activeCount >= MAX_CONCURRENT_BATCHES) {
                throw BatchLimitExceededException("Maximum of $MAX_CONCURRENT_BATCHES concurrent transfers reached")
            }

            val session = ActiveTransfer(
                id = transferId,
                fileName = fileName,
                deviceId = deviceId,
                deviceName = deviceName,
                direction = direction,
                totalBytes = totalBytes,
                transferredBytes = 0L,
                speedLabel = "",
                status = TransferStatus.IN_PROGRESS,
                isSimulated = false,
            )
            _activeTransfers.update { it + session }
        }

        if (onCleanup != null) {
            cleanupCallbacks[transferId] = onCleanup
        }

        val job = scope.launch {
            try {
                block(transferId)
                completeTransfer(transferId)
            } catch (_: CancellationException) {
                markTerminalAndPersist(transferId, TransferStatus.CANCELLED, "Cancelled")
            } catch (t: Throwable) {
                markTerminalAndPersist(
                    transferId,
                    TransferStatus.FAILED,
                    t.message ?: "Transfer failed",
                )
            } finally {
                activeJobs.remove(transferId)
                cleanupCallbacks.remove(transferId)?.invoke()
            }
        }
        activeJobs[transferId] = job
        return transferId
    }

    override fun cancelTransfer(transferId: String) {
        val job = activeJobs.remove(transferId)
        job?.cancel()
        markTerminalAndPersist(transferId, TransferStatus.CANCELLED, "Cancelled")
        cleanupCallbacks.remove(transferId)?.invoke()
    }

    override fun dismissTransfer(transferId: String) {
        _activeTransfers.update { list -> list.filterNot { it.id == transferId } }
    }

    override fun updateTransferProgress(
        transferId: String,
        transferredBytes: Long,
        speedLabel: String?,
    ) {
        _activeTransfers.update { list ->
            list.map { session ->
                if (session.id == transferId && session.status == TransferStatus.IN_PROGRESS) {
                    val clamped = when (val total = session.totalBytes) {
                        null -> transferredBytes.coerceAtLeast(0L)
                        else -> transferredBytes.coerceIn(0L, total.coerceAtLeast(0L))
                    }
                    session.copy(
                        transferredBytes = clamped,
                        speedLabel = speedLabel ?: session.speedLabel,
                    )
                } else {
                    session
                }
            }
        }
    }

    override fun completeTransfer(transferId: String) {
        markTerminalAndPersist(transferId, TransferStatus.COMPLETED, "Completed")
    }

    override fun restoreSampleTransfers(primaryDevice: MacDevice?, secondaryDevice: MacDevice?) {}
    override fun clearHistory() {}
    override fun restoreSampleHistory() {}

    private fun markTerminalAndPersist(
        transferId: String,
        status: TransferStatus,
        speedLabel: String,
    ) {
        var terminalSession: ActiveTransfer? = null
        _activeTransfers.update { list ->
            list.map { session ->
                if (session.id == transferId && session.status == TransferStatus.IN_PROGRESS) {
                    val updated = session.copy(
                        transferredBytes = if (status == TransferStatus.COMPLETED) {
                            session.totalBytes ?: session.transferredBytes
                        } else {
                            session.transferredBytes
                        },
                        status = status,
                        speedLabel = speedLabel,
                    )
                    terminalSession = updated
                    updated
                } else {
                    session
                }
            }
        }

        terminalSession?.let { finished ->
            val record = TransferRecord(
                id = "rec-${finished.id}",
                fileName = finished.fileName,
                sizeBytes = finished.totalBytes ?: finished.transferredBytes,
                deviceId = finished.deviceId,
                deviceName = finished.deviceName,
                direction = finished.direction,
                status = status,
                timestampLabel = DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT)
                    .format(Date()),
                isSimulated = false,
            )
            _history.value = historyStore.appendRecord(record)
        }
    }

    companion object {
        const val MAX_CONCURRENT_BATCHES = 2
    }
}
