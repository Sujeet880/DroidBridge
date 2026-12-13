package com.droidbridge.android

import com.droidbridge.android.data.DeviceRepository
import com.droidbridge.android.data.MockDeviceRepository
import com.droidbridge.android.data.MockTransferRepository
import com.droidbridge.android.data.TransferRepository
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.DeviceTrustState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.model.formatFileSize
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DroidBridgeUnitTest {

    @Test
    fun formatFileSize_formatsExpectedUnitsAndLargeFiles() {
        assertEquals("Unknown size", formatFileSize(null))
        assertEquals("0 B", formatFileSize(0L))
        assertEquals("512 B", formatFileSize(512L))
        assertEquals("2.0 KB", formatFileSize(2048L))
        assertEquals("1.5 MB", formatFileSize(1_572_864L))
        // > 4 GB Long-based byte counter
        assertEquals("5.00 GB", formatFileSize(5_368_709_120L))
    }

    @Test
    fun deviceRepository_identicalDisplayNamesRemainDistinguishableAndSelectable() {
        val deviceA = MacDevice(
            id = "dev-a",
            name = "MacBook Pro",
            modelLabel = "M3",
            osVersion = "macOS",
            connectionState = DeviceConnectionState.CONNECTED,
            lastSeenLabel = "Now",
        )
        val deviceB = MacDevice(
            id = "dev-b",
            name = "MacBook Pro",
            modelLabel = "M3 Pro",
            osVersion = "macOS",
            connectionState = DeviceConnectionState.DISCONNECTED,
            lastSeenLabel = "Earlier",
        )
        val repo: DeviceRepository = MockDeviceRepository(
            isDemoModeEnabled = true,
            initialMockDevices = listOf(deviceA, deviceB),
        )

        assertEquals("dev-a", repo.selectedDeviceId.value)
        repo.selectDevice("dev-b")
        assertEquals("dev-b", repo.selectedDeviceId.value)
        assertNotEquals(repo.devices.value[0].id, repo.devices.value[1].id)
    }

    @Test
    fun deviceRepository_renameAndAvailabilityPreserveIdentity() {
        val repo: DeviceRepository = MockDeviceRepository(isDemoModeEnabled = true)
        val originalId = repo.devices.value.first().id

        repo.renameDevice(originalId, "Renamed MacBook")
        repo.setDeviceConnectionState(originalId, DeviceConnectionState.DISCONNECTED)

        val updated = repo.devices.value.first { it.id == originalId }
        assertEquals(originalId, updated.id)
        assertEquals("Renamed MacBook", updated.name)
        assertEquals(DeviceConnectionState.DISCONNECTED, updated.connectionState)
        assertEquals(DeviceTrustState.TRUSTED, updated.trustState)
    }

    @Test
    fun deviceRepository_removeSelectedDeviceFallsBackOrBecomesEmpty() {
        val repo: DeviceRepository = MockDeviceRepository(isDemoModeEnabled = true)
        val firstId = repo.devices.value[0].id
        val secondId = repo.devices.value[1].id

        repo.selectDevice(firstId)
        repo.removeDevice(firstId)

        assertEquals(secondId, repo.selectedDeviceId.value)

        repo.clearAllDevices()
        assertTrue(repo.devices.value.isEmpty())
        assertNull(repo.selectedDeviceId.value)
    }

    @Test
    fun transferRepository_independentSessionsAndCancellationDoNotAffectOthers() {
        val deviceRepo: DeviceRepository = MockDeviceRepository(isDemoModeEnabled = true)
        val transferRepo: TransferRepository = MockTransferRepository(isDemoModeEnabled = true)

        val initialHistorySize = transferRepo.history.value.size
        val sessions = transferRepo.activeTransfers.value
        assertEquals(2, sessions.size)
        val session1 = sessions[0]
        val session2 = sessions[1]
        assertNotEquals(session1.deviceId, session2.deviceId)

        // Changing selected MacBook does not redirect existing transfers
        deviceRepo.selectDevice(deviceRepo.devices.value[2].id)
        assertEquals(session1.deviceId, transferRepo.activeTransfers.value[0].deviceId)
        assertEquals(session2.deviceId, transferRepo.activeTransfers.value[1].deviceId)

        // Updating progress on session2 does not mutate session1
        transferRepo.updateTransferProgress(session2.id, 900_000L, "Simulated • 12.0 MB/s")
        assertEquals(session1.transferredBytes, transferRepo.activeTransfers.value[0].transferredBytes)
        assertEquals(900_000L, transferRepo.activeTransfers.value[1].transferredBytes)

        // Cancelling session1 leaves session2 IN_PROGRESS and appends history
        transferRepo.cancelTransfer(session1.id)
        val afterCancel = transferRepo.activeTransfers.value
        assertEquals(TransferStatus.CANCELLED, afterCancel.first { it.id == session1.id }.status)
        assertEquals(TransferStatus.IN_PROGRESS, afterCancel.first { it.id == session2.id }.status)
        assertEquals(initialHistorySize + 1, transferRepo.history.value.size)
        assertEquals(TransferStatus.CANCELLED, transferRepo.history.value.first().status)
        assertEquals(session1.deviceId, transferRepo.history.value.first().deviceId)
    }

    @Test
    fun activeTransfer_handlesLargeZeroByteAndUnknownSizesSafely() {
        val largeTransfer = ActiveTransfer(
            id = "large",
            fileName = "backup.tar",
            deviceId = "d1",
            deviceName = "MacBook Pro",
            direction = TransferDirection.SENT,
            totalBytes = 6_000_000_000L,
            transferredBytes = 3_000_000_000L,
            speedLabel = "Simulated",
            status = TransferStatus.IN_PROGRESS,
        )
        assertEquals(0.5f, largeTransfer.progressFraction ?: -1f, 0.001f)

        val zeroByteInProgress = largeTransfer.copy(
            id = "zero-1",
            totalBytes = 0L,
            transferredBytes = 0L,
        )
        assertEquals(0f, zeroByteInProgress.progressFraction ?: -1f, 0.001f)

        val zeroByteCompleted = zeroByteInProgress.copy(status = TransferStatus.COMPLETED)
        assertEquals(1f, zeroByteCompleted.progressFraction ?: -1f, 0.001f)

        val unknownSize = largeTransfer.copy(
            id = "unknown-1",
            totalBytes = null,
            transferredBytes = 1024L,
        )
        assertNull(unknownSize.progressFraction)
    }

    @Test
    fun nonDemoMode_startsEmptyAndIgnoresDemoMutators() {
        val deviceRepo: DeviceRepository = MockDeviceRepository(isDemoModeEnabled = false)
        val transferRepo: TransferRepository = MockTransferRepository(isDemoModeEnabled = false)

        assertTrue(deviceRepo.devices.value.isEmpty())
        assertTrue(transferRepo.activeTransfers.value.isEmpty())
        assertTrue(transferRepo.history.value.isEmpty())

        deviceRepo.restoreSampleDevices()
        transferRepo.restoreSampleTransfers(null, null)
        transferRepo.restoreSampleHistory()

        assertTrue(deviceRepo.devices.value.isEmpty())
        assertTrue(transferRepo.activeTransfers.value.isEmpty())
        assertTrue(transferRepo.history.value.isEmpty())
    }
}
