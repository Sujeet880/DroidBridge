package com.droidbridge.android.data

import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update

/**
 * Mock implementation of [TransferRepository] supporting multiple independent transfer sessions.
 * When [isDemoModeEnabled] is false, starts empty and disables demo-only mutators.
 */
class MockTransferRepository(
    override val isDemoModeEnabled: Boolean = true,
    initialTransfers: List<ActiveTransfer>? = null,
    initialRecords: List<TransferRecord>? = null,
) : TransferRepository {

    private val defaultSampleTransfers = listOf(
        ActiveTransfer(
            id = "mock-session-1",
            fileName = "Sample_Design_Review.pdf",
            deviceId = "mock-mac-air-1",
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            totalBytes = 24_500_000L,
            transferredBytes = 14_210_000L,
            speedLabel = "Simulated • 18.4 MB/s",
            status = TransferStatus.IN_PROGRESS,
        ),
        ActiveTransfer(
            id = "mock-session-2",
            fileName = "Release_Notes_Draft.md",
            deviceId = "mock-mac-pro-1",
            deviceName = "MacBook Pro",
            direction = TransferDirection.RECEIVED,
            totalBytes = 1_200_000L,
            transferredBytes = 480_000L,
            speedLabel = "Simulated • 9.2 MB/s",
            status = TransferStatus.IN_PROGRESS,
        ),
    )

    private val defaultSampleHistory = listOf(
        TransferRecord(
            id = "hist-1",
            fileName = "IMG_20261212_1845.jpg",
            sizeBytes = 4_820_000L,
            deviceId = "mock-mac-air-1",
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            status = TransferStatus.COMPLETED,
            timestampLabel = "Today, 10:14 AM",
        ),
        TransferRecord(
            id = "hist-2",
            fileName = "Project_Brief_v2.pdf",
            sizeBytes = 2_140_000L,
            deviceId = "mock-mac-pro-1",
            deviceName = "MacBook Pro",
            direction = TransferDirection.RECEIVED,
            status = TransferStatus.COMPLETED,
            timestampLabel = "Yesterday, 6:42 PM",
        ),
        TransferRecord(
            id = "hist-3",
            fileName = "Screen_Recording_04.mp4",
            sizeBytes = 128_400_000L,
            deviceId = "mock-mac-air-1",
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            status = TransferStatus.CANCELLED,
            timestampLabel = "Yesterday, 3:10 PM",
        ),
        TransferRecord(
            id = "hist-4",
            fileName = "Archive_Backup.zip",
            sizeBytes = 64_000_000L,
            deviceId = "mock-mac-pro-2",
            deviceName = "Work MacBook Pro",
            direction = TransferDirection.RECEIVED,
            status = TransferStatus.FAILED,
            timestampLabel = "Dec 11, 9:05 PM",
        ),
    )

    private val _activeTransfers = MutableStateFlow(
        initialTransfers ?: if (isDemoModeEnabled) defaultSampleTransfers else emptyList(),
    )
    override val activeTransfers: StateFlow<List<ActiveTransfer>> = _activeTransfers.asStateFlow()

    private val _history = MutableStateFlow(
        initialRecords ?: if (isDemoModeEnabled) defaultSampleHistory else emptyList(),
    )
    override val history: StateFlow<List<TransferRecord>> = _history.asStateFlow()

    override fun cancelTransfer(transferId: String) {
        var cancelledSession: ActiveTransfer? = null
        _activeTransfers.update { list ->
            list.map { session ->
                if (session.id == transferId && session.status == TransferStatus.IN_PROGRESS) {
                    val updated = session.copy(
                        status = TransferStatus.CANCELLED,
                        speedLabel = "Cancelled (Simulated)",
                    )
                    cancelledSession = updated
                    updated
                } else {
                    session
                }
            }
        }
        cancelledSession?.let { appendHistoryRecord(it, TransferStatus.CANCELLED) }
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
                    val clampedBytes = when (val total = session.totalBytes) {
                        null -> transferredBytes.coerceAtLeast(0L)
                        else -> transferredBytes.coerceIn(0L, total.coerceAtLeast(0L))
                    }
                    session.copy(
                        transferredBytes = clampedBytes,
                        speedLabel = speedLabel ?: session.speedLabel,
                    )
                } else {
                    session
                }
            }
        }
    }

    override fun completeTransfer(transferId: String) {
        var completedSession: ActiveTransfer? = null
        _activeTransfers.update { list ->
            list.map { session ->
                if (session.id == transferId && session.status == TransferStatus.IN_PROGRESS) {
                    val updated = session.copy(
                        transferredBytes = session.totalBytes ?: session.transferredBytes,
                        status = TransferStatus.COMPLETED,
                        speedLabel = "Completed (Simulated)",
                    )
                    completedSession = updated
                    updated
                } else {
                    session
                }
            }
        }
        completedSession?.let { appendHistoryRecord(it, TransferStatus.COMPLETED) }
    }

    override fun restoreSampleTransfers(primaryDevice: MacDevice?, secondaryDevice: MacDevice?) {
        if (!isDemoModeEnabled) return
        val first = defaultSampleTransfers[0].copy(
            deviceId = primaryDevice?.id ?: defaultSampleTransfers[0].deviceId,
            deviceName = primaryDevice?.name ?: defaultSampleTransfers[0].deviceName,
        )
        val second = defaultSampleTransfers[1].copy(
            deviceId = secondaryDevice?.id ?: defaultSampleTransfers[1].deviceId,
            deviceName = secondaryDevice?.name ?: defaultSampleTransfers[1].deviceName,
        )
        _activeTransfers.value = listOf(first, second)
    }

    override fun clearHistory() {
        if (!isDemoModeEnabled) return
        _history.value = emptyList()
    }

    override fun restoreSampleHistory() {
        if (!isDemoModeEnabled) return
        _history.value = defaultSampleHistory
    }

    private fun appendHistoryRecord(session: ActiveTransfer, status: TransferStatus) {
        val record = TransferRecord(
            id = "hist-${session.id}-${System.nanoTime()}",
            fileName = session.fileName,
            sizeBytes = session.totalBytes,
            deviceId = session.deviceId,
            deviceName = session.deviceName,
            direction = session.direction,
            status = status,
            timestampLabel = "Just now (Simulated)",
        )
        _history.update { current -> listOf(record) + current }
    }
}
