package com.droidbridge.android.data

import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.DeviceTrustState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.RemoteFolderPlaceholder
import com.droidbridge.android.model.TransferRecord
import kotlinx.coroutines.flow.StateFlow

/**
 * Android-domain abstraction for trusted/discovered MacBook state.
 */
interface DeviceRepository {
    val devices: StateFlow<List<MacDevice>>
    val selectedDeviceId: StateFlow<String?>
    val selectedDevice: StateFlow<MacDevice?>
    val isDemoModeEnabled: Boolean

    fun selectDevice(deviceId: String)
    fun renameDevice(deviceId: String, newName: String)
    fun setDeviceConnectionState(deviceId: String, state: DeviceConnectionState)
    fun setDeviceTrustState(deviceId: String, trustState: DeviceTrustState)
    fun removeDevice(deviceId: String)
    fun getPlaceholderFoldersFor(device: MacDevice?): List<RemoteFolderPlaceholder>

    // Demo-only controls (no-op when isDemoModeEnabled is false)
    fun cycleConnectionState(deviceId: String)
    fun clearAllDevices()
    fun restoreSampleDevices()
}

/**
 * Android-domain abstraction for independent transfer sessions and transfer history.
 */
interface TransferRepository {
    val activeTransfers: StateFlow<List<ActiveTransfer>>
    val history: StateFlow<List<TransferRecord>>
    val isDemoModeEnabled: Boolean

    fun cancelTransfer(transferId: String)
    fun dismissTransfer(transferId: String)
    fun updateTransferProgress(
        transferId: String,
        transferredBytes: Long,
        speedLabel: String? = null,
    )
    fun completeTransfer(transferId: String)

    // Demo-only controls (no-op when isDemoModeEnabled is false)
    fun restoreSampleTransfers(primaryDevice: MacDevice?, secondaryDevice: MacDevice?)
    fun clearHistory()
    fun restoreSampleHistory()
}
