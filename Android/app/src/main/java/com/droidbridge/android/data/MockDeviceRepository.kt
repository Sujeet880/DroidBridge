package com.droidbridge.android.data

import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.RemoteFolderPlaceholder
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.SharingStarted

/**
 * Phase 1 mock repository for trusted MacBooks.
 * Provides a single source of truth for selected-device state and simulated connection transitions.
 */
class MockDeviceRepository {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    private val initialDevices = listOf(
        MacDevice(
            id = "mac-air-1",
            name = "MacBook Air",
            modelLabel = "Apple M3 • 15-inch",
            osVersion = "macOS Sequoia",
            connectionState = DeviceConnectionState.CONNECTED,
            lastSeenLabel = "Connected now (Simulated)",
        ),
        MacDevice(
            id = "mac-pro-1",
            name = "MacBook Pro",
            modelLabel = "Apple M3 Pro • 14-inch",
            osVersion = "macOS Sequoia",
            connectionState = DeviceConnectionState.DISCONNECTED,
            lastSeenLabel = "Last seen 2 hours ago (Simulated)",
        ),
        MacDevice(
            id = "mac-pro-studio",
            name = "Work MacBook Pro",
            modelLabel = "Apple M2 Max • 16-inch",
            osVersion = "macOS Sonoma",
            connectionState = DeviceConnectionState.DISCONNECTED,
            lastSeenLabel = "Last seen yesterday (Simulated)",
        ),
    )

    private val _devices = MutableStateFlow(initialDevices)
    val devices: StateFlow<List<MacDevice>> = _devices.asStateFlow()

    private val _selectedDeviceId = MutableStateFlow<String?>(initialDevices.first().id)
    val selectedDeviceId: StateFlow<String?> = _selectedDeviceId.asStateFlow()

    val selectedDevice: StateFlow<MacDevice?> = combine(_devices, _selectedDeviceId) { list, id ->
        list.firstOrNull { it.id == id }
    }.stateIn(scope, SharingStarted.Eagerly, initialDevices.first())

    fun selectDevice(deviceId: String) {
        if (_devices.value.any { it.id == deviceId }) {
            _selectedDeviceId.value = deviceId
        }
    }

    fun setDeviceConnectionState(deviceId: String, state: DeviceConnectionState) {
        _devices.value = _devices.value.map { device ->
            if (device.id == deviceId) {
                val lastSeen = when (state) {
                    DeviceConnectionState.CONNECTED -> "Connected now (Simulated)"
                    DeviceConnectionState.CONNECTING -> "Connecting… (Simulated)"
                    DeviceConnectionState.DISCONNECTED -> "Disconnected (Simulated)"
                }
                device.copy(connectionState = state, lastSeenLabel = lastSeen)
            } else {
                device
            }
        }
    }

    fun cycleConnectionState(deviceId: String) {
        val current = _devices.value.firstOrNull { it.id == deviceId } ?: return
        val next = when (current.connectionState) {
            DeviceConnectionState.CONNECTED -> DeviceConnectionState.DISCONNECTED
            DeviceConnectionState.DISCONNECTED -> DeviceConnectionState.CONNECTING
            DeviceConnectionState.CONNECTING -> DeviceConnectionState.CONNECTED
        }
        setDeviceConnectionState(deviceId, next)
    }

    fun clearAllDevices() {
        _devices.value = emptyList()
        _selectedDeviceId.value = null
    }

    fun restoreSampleDevices() {
        _devices.value = initialDevices
        _selectedDeviceId.value = initialDevices.first().id
    }

    fun getPlaceholderFoldersFor(device: MacDevice?): List<RemoteFolderPlaceholder> {
        if (device == null || device.connectionState != DeviceConnectionState.CONNECTED) {
            return emptyList()
        }
        return listOf(
            RemoteFolderPlaceholder(
                id = "folder-downloads",
                name = "Downloads",
                itemCountLabel = "Phase 3 placeholder",
                permissionLabel = "Read & Write (Planned)",
            ),
            RemoteFolderPlaceholder(
                id = "folder-desktop",
                name = "Desktop",
                itemCountLabel = "Phase 3 placeholder",
                permissionLabel = "Read Only (Planned)",
            ),
            RemoteFolderPlaceholder(
                id = "folder-droidbridge",
                name = "DroidBridge Inbox",
                itemCountLabel = "Phase 3 placeholder",
                permissionLabel = "Read & Write (Planned)",
            ),
        )
    }
}
