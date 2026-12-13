package com.droidbridge.android.data

import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow

/**
 * Phase 1 mock repository for transfer progress and transfer history.
 * Clearly marks all records and active states as simulated.
 */
class MockTransferRepository {

    private val initialActiveTransfer = ActiveTransfer(
        id = "mock-active-1",
        fileName = "Sample_Design_Review.pdf",
        deviceName = "MacBook Air",
        totalBytes = 24_500_000L,
        transferredBytes = 14_210_000L,
        speedLabel = "Simulated • 18.4 MB/s",
        status = TransferStatus.IN_PROGRESS,
    )

    private val initialHistory = listOf(
        TransferRecord(
            id = "hist-1",
            fileName = "IMG_20261212_1845.jpg",
            sizeBytes = 4_820_000L,
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            status = TransferStatus.COMPLETED,
            timestampLabel = "Today, 10:14 AM",
        ),
        TransferRecord(
            id = "hist-2",
            fileName = "Project_Brief_v2.pdf",
            sizeBytes = 2_140_000L,
            deviceName = "MacBook Pro",
            direction = TransferDirection.RECEIVED,
            status = TransferStatus.COMPLETED,
            timestampLabel = "Yesterday, 6:42 PM",
        ),
        TransferRecord(
            id = "hist-3",
            fileName = "Screen_Recording_04.mp4",
            sizeBytes = 128_400_000L,
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            status = TransferStatus.CANCELLED,
            timestampLabel = "Yesterday, 3:10 PM",
        ),
        TransferRecord(
            id = "hist-4",
            fileName = "Archive_Backup.zip",
            sizeBytes = 64_000_000L,
            deviceName = "Work MacBook Pro",
            direction = TransferDirection.RECEIVED,
            status = TransferStatus.FAILED,
            timestampLabel = "Dec 11, 9:05 PM",
        ),
    )

    private val _activeTransfer = MutableStateFlow<ActiveTransfer?>(initialActiveTransfer)
    val activeTransfer: StateFlow<ActiveTransfer?> = _activeTransfer.asStateFlow()

    private val _history = MutableStateFlow(initialHistory)
    val history: StateFlow<List<TransferRecord>> = _history.asStateFlow()

    fun cancelActiveTransfer() {
        val current = _activeTransfer.value ?: return
        if (current.status != TransferStatus.IN_PROGRESS) return
        _activeTransfer.value = current.copy(
            status = TransferStatus.CANCELLED,
            speedLabel = "Cancelled (Simulated)",
        )
        _history.value = listOf(
            TransferRecord(
                id = "hist-${System.currentTimeMillis()}",
                fileName = current.fileName,
                sizeBytes = current.totalBytes,
                deviceName = current.deviceName,
                direction = TransferDirection.SENT,
                status = TransferStatus.CANCELLED,
                timestampLabel = "Just now (Simulated)",
            ),
        ) + _history.value
    }

    fun dismissActiveTransfer() {
        _activeTransfer.value = null
    }

    fun restoreSampleActiveTransfer(deviceName: String) {
        _activeTransfer.value = initialActiveTransfer.copy(deviceName = deviceName)
    }

    fun clearHistory() {
        _history.value = emptyList()
    }

    fun restoreSampleHistory() {
        _history.value = initialHistory
    }
}
