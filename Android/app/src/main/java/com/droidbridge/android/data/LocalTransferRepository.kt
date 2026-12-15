package com.droidbridge.android.data

import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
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
import java.util.concurrent.atomic.AtomicBoolean

class BatchLimitExceededException(message: String) : Exception(message)
class DuplicateSessionException(message: String) : Exception(message)

/**
 * Hardened local transfer session manager and persistent history repository.
 * - Rejects duplicate active transfer IDs
 * - Enforces max 2 concurrent slots until stream execution AND cleanup finish
 * - Guarantees exactly-once cleanup after stream exit (never while stream is active)
 * - Prevents startup/cancel races and lost/duplicate history records
 */
class LocalTransferRepository(
    private val historyStore: TransferHistoryStore,
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) : TransferRepository {

    override val isDemoModeEnabled: Boolean = false

    private val _activeTransfers = MutableStateFlow<List<ActiveTransfer>>(emptyList())
    override val activeTransfers: StateFlow<List<ActiveTransfer>> = _activeTransfers.asStateFlow()

    private val _history = MutableStateFlow<List<TransferRecord>>(emptyList())
    override val history: StateFlow<List<TransferRecord>> = _history.asStateFlow()

    private val sessionLock = Any()
    private var historyClearedOrUpdated = false
    private val activeJobs = HashMap<String, Job>()
    private val occupiedSlots = HashSet<String>()
    private val cancelledBeforeStart = HashSet<String>()
    private val cleanupEntries = HashMap<String, Pair<AtomicBoolean, (() -> Unit)?>>()
    private val destinationUris = HashMap<String, String?>()
    private val errorDetails = HashMap<String, String?>()

    init {
        scope.launch {
            val loaded = historyStore.loadHistory()
            synchronized(sessionLock) {
                if (!historyClearedOrUpdated) {
                    _history.value = loaded
                }
            }
        }
    }

    fun startSession(
        fileName: String,
        deviceId: String,
        deviceName: String,
        direction: TransferDirection,
        totalBytes: Long?,
        initialStatus: TransferStatus = TransferStatus.IN_PROGRESS,
        initialSpeedLabel: String = "",
        onCleanup: (() -> Unit)? = null,
        transferId: String = UUID.randomUUID().toString(),
        block: suspend (sessionId: String) -> Unit,
    ): String {
        val job: Job
        synchronized(sessionLock) {
            if (occupiedSlots.contains(transferId) ||
                _activeTransfers.value.any {
                    it.id == transferId && (
                        it.status == TransferStatus.IN_PROGRESS ||
                            it.status == TransferStatus.PREPARING ||
                            it.status == TransferStatus.CANCELLING
                        )
                }
            ) {
                throw DuplicateSessionException("Transfer session '$transferId' is already active")
            }
            if (occupiedSlots.size >= MAX_CONCURRENT_BATCHES) {
                throw BatchLimitExceededException(
                    "Maximum of $MAX_CONCURRENT_BATCHES concurrent transfers reached",
                )
            }

            occupiedSlots.add(transferId)
            cleanupEntries[transferId] = AtomicBoolean(false) to onCleanup
            destinationUris.remove(transferId)
            errorDetails.remove(transferId)

            val session = ActiveTransfer(
                id = transferId,
                fileName = fileName,
                deviceId = deviceId,
                deviceName = deviceName,
                direction = direction,
                totalBytes = totalBytes,
                transferredBytes = 0L,
                speedLabel = initialSpeedLabel,
                status = initialStatus,
                isSimulated = false,
            )
            _activeTransfers.update { list -> list.filterNot { it.id == transferId } + session }

            job = scope.launch(start = CoroutineStart.LAZY) {
                try {
                    val alreadyCancelled = synchronized(sessionLock) {
                        cancelledBeforeStart.remove(transferId)
                    }
                    if (alreadyCancelled) {
                        throw CancellationException("Cancelled before execution")
                    }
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
                    // Run cleanup ONLY after block() has completely exited, then release slot
                    runCleanupOnce(transferId)
                    synchronized(sessionLock) {
                        activeJobs.remove(transferId)
                        occupiedSlots.remove(transferId)
                        cancelledBeforeStart.remove(transferId)
                        destinationUris.remove(transferId)
                        errorDetails.remove(transferId)
                    }
                }
            }
            activeJobs[transferId] = job
        }
        job.start()
        return transferId
    }

    override fun cancelTransfer(transferId: String) {
        val jobToCancel: Job?
        synchronized(sessionLock) {
            cancelledBeforeStart.add(transferId)
            jobToCancel = activeJobs[transferId]
        }
        jobToCancel?.cancel()
        markTerminalAndPersist(transferId, TransferStatus.CANCELLED, "Cancelled")
        if (jobToCancel == null) {
            runCleanupOnce(transferId)
            synchronized(sessionLock) {
                occupiedSlots.remove(transferId)
                cancelledBeforeStart.remove(transferId)
            }
        }
    }

    override fun dismissTransfer(transferId: String) {
        synchronized(sessionLock) {
            val isStillInProgress = _activeTransfers.value.any {
                it.id == transferId && (
                    it.status == TransferStatus.IN_PROGRESS ||
                        it.status == TransferStatus.PREPARING ||
                        it.status == TransferStatus.CANCELLING
                    )
            }
            if (!isStillInProgress) {
                _activeTransfers.update { list -> list.filterNot { it.id == transferId } }
            }
        }
    }

    fun updateSessionStage(
        transferId: String,
        status: TransferStatus? = null,
        totalBytes: Long? = null,
        fileName: String? = null,
        speedLabel: String? = null,
        errorDetail: String? = null,
        destinationUri: String? = null,
    ) {
        synchronized(sessionLock) {
            if (errorDetail != null) errorDetails[transferId] = errorDetail
            if (destinationUri != null) destinationUris[transferId] = destinationUri
            _activeTransfers.update { list ->
                list.map { session ->
                    if (session.id == transferId && (
                            session.status == TransferStatus.IN_PROGRESS ||
                                session.status == TransferStatus.PREPARING ||
                                session.status == TransferStatus.CANCELLING
                            )
                    ) {
                        session.copy(
                            status = status ?: session.status,
                            totalBytes = totalBytes ?: session.totalBytes,
                            fileName = fileName ?: session.fileName,
                            speedLabel = speedLabel ?: session.speedLabel,
                            errorDetail = errorDetail ?: session.errorDetail,
                        )
                    } else {
                        session
                    }
                }
            }
        }
    }

    override fun updateTransferProgress(
        transferId: String,
        transferredBytes: Long,
        speedLabel: String?,
    ) {
        synchronized(sessionLock) {
            _activeTransfers.update { list ->
                list.map { session ->
                    if (session.id == transferId && (
                            session.status == TransferStatus.IN_PROGRESS ||
                                session.status == TransferStatus.PREPARING
                            )
                    ) {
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
    }

    override fun completeTransfer(transferId: String) {
        markTerminalAndPersist(transferId, TransferStatus.COMPLETED, "Completed")
    }

    override fun restoreSampleTransfers(primaryDevice: MacDevice?, secondaryDevice: MacDevice?) {}
    override fun clearHistory() {
        synchronized(sessionLock) {
            historyClearedOrUpdated = true
            historyStore.clear()
            _history.value = emptyList()
        }
    }
    override fun restoreSampleHistory() {}

    private fun runCleanupOnce(transferId: String) {
        val entry = synchronized(sessionLock) { cleanupEntries.remove(transferId) } ?: return
        if (entry.first.compareAndSet(false, true)) {
            runCatching { entry.second?.invoke() }
        }
    }

    private fun markTerminalAndPersist(
        transferId: String,
        status: TransferStatus,
        speedLabel: String,
    ) {
        synchronized(sessionLock) {
            var terminalSession: ActiveTransfer? = null
            val savedUri = destinationUris.remove(transferId)
            val savedError = errorDetails.remove(transferId)
            _activeTransfers.update { list ->
                list.map { session ->
                    if (session.id == transferId && (
                            session.status == TransferStatus.IN_PROGRESS ||
                                session.status == TransferStatus.PREPARING ||
                                session.status == TransferStatus.CANCELLING
                            )
                    ) {
                        val updated = session.copy(
                            transferredBytes = if (status == TransferStatus.COMPLETED) {
                                session.totalBytes ?: session.transferredBytes
                            } else {
                                session.transferredBytes
                            },
                            status = status,
                            speedLabel = speedLabel,
                            errorDetail = savedError ?: session.errorDetail,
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
                    timestampEpochMs = System.currentTimeMillis(),
                    isSimulated = false,
                    destinationUri = if (status == TransferStatus.COMPLETED || savedError != null) savedUri else null,
                    errorDetail = savedError ?: finished.errorDetail,
                )
                historyClearedOrUpdated = true
                _history.value = historyStore.appendRecord(record)
            }
        }
    }

    companion object {
        const val MAX_CONCURRENT_BATCHES = 2
    }
}
