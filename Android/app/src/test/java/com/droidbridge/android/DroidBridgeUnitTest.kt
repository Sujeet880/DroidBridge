package com.droidbridge.android

import com.droidbridge.android.data.MockDeviceRepository
import com.droidbridge.android.data.MockTransferRepository
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.model.formatFileSize
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test

class DroidBridgeUnitTest {

    @Test
    fun formatFileSize_formatsExpectedUnits() {
        assertEquals("Unknown size", formatFileSize(null))
        assertEquals("512 B", formatFileSize(512L))
        assertEquals("2.0 KB", formatFileSize(2048L))
        assertEquals("1.5 MB", formatFileSize(1_572_864L))
    }

    @Test
    fun mockDeviceRepository_updatesSelectionAndStates() {
        val repo = MockDeviceRepository()
        assertEquals("mac-air-1", repo.selectedDeviceId.value)

        repo.selectDevice("mac-pro-1")
        assertEquals("mac-pro-1", repo.selectedDeviceId.value)

        repo.setDeviceConnectionState("mac-pro-1", DeviceConnectionState.CONNECTED)
        assertEquals(
            DeviceConnectionState.CONNECTED,
            repo.devices.value.first { it.id == "mac-pro-1" }.connectionState,
        )

        repo.clearAllDevices()
        assertTrue(repo.devices.value.isEmpty())
        assertNull(repo.selectedDeviceId.value)
    }

    @Test
    fun mockTransferRepository_cancelUpdatesStatusAndAppendsHistory() {
        val repo = MockTransferRepository()
        val initialCount = repo.history.value.size

        repo.cancelActiveTransfer()

        assertEquals(TransferStatus.CANCELLED, repo.activeTransfer.value?.status)
        assertEquals(initialCount + 1, repo.history.value.size)
        assertEquals(TransferStatus.CANCELLED, repo.history.value.first().status)
    }
}
