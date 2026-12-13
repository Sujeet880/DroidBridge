package com.droidbridge.android.data

import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.DeviceTrustState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.RemoteFolderPlaceholder
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update

/**
 * Mock implementation of [DeviceRepository] for Phase 1/M2-C demo and automated testing.
 * When [isDemoModeEnabled] is false, starts empty and disables demo-only mutators.
 */
class MockDeviceRepository(
    override val isDemoModeEnabled: Boolean = true,
    initialMockDevices: List<MacDevice>? = null,
) : DeviceRepository {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)

    private val defaultSampleDevices = listOf(
        MacDevice(
            id = "mock-mac-air-1",
            name = "MacBook Air",
            modelLabel = "Apple M3 • 15-inch",
            osVersion = "macOS Sequoia",
            connectionState = DeviceConnectionState.CONNECTED,
            lastSeenLabel = "Connected now (Simulated)",
            trustState = DeviceTrustState.TRUSTED,
        ),
        MacDevice(
            id = "mock-mac-pro-1",
            name = "MacBook Pro",
            modelLabel = "Apple M3 Pro • 14-inch",
            osVersion = "macOS Sequoia",
            connectionState = DeviceConnectionState.DISCONNECTED,
            lastSeenLabel = "Last seen 2 hours ago (Simulated)",
            trustState = DeviceTrustState.TRUSTED,
        ),
        MacDevice(
            id = "mock-mac-pro-2",
            name = "Work MacBook Pro",
            modelLabel = "Apple M2 Max • 16-inch",
            osVersion = "macOS Sonoma",
            connectionState = DeviceConnectionState.DISCONNECTED,
            lastSeenLabel = "Last seen yesterday (Simulated)",
            trustState = DeviceTrustState.TRUSTED,
        ),
    )

    private val seedDevices: List<MacDevice> = when {
        initialMockDevices != null -> initialMockDevices
        isDemoModeEnabled -> defaultSampleDevices
        else -> emptyList()
    }

    private val _devices = MutableStateFlow(seedDevices)
    override val devices: StateFlow<List<MacDevice>> = _devices.asStateFlow()

    private val _selectedDeviceId = MutableStateFlow(seedDevices.firstOrNull()?.id)
    override val selectedDeviceId: StateFlow<String?> = _selectedDeviceId.asStateFlow()

    override val selectedDevice: StateFlow<MacDevice?> = combine(_devices, _selectedDeviceId) { list, id ->
        list.firstOrNull { it.id == id }
    }.stateIn(scope, SharingStarted.Eagerly, seedDevices.firstOrNull())

    override fun selectDevice(deviceId: String) {
        if (_devices.value.any { it.id == deviceId }) {
            _selectedDeviceId.value = deviceId
        }
    }

    override fun renameDevice(deviceId: String, newName: String) {
        val sanitized = newName.trim()
        if (sanitized.isEmpty()) return
        _devices.update { list ->
            list.map { device ->
                if (device.id == deviceId) device.copy(name = sanitized) else device
            }
        }
    }

    override fun setDeviceConnectionState(deviceId: String, state: DeviceConnectionState) {
        _devices.update { list ->
            list.map { device ->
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
    }

    override fun setDeviceTrustState(deviceId: String, trustState: DeviceTrustState) {
        _devices.update { list ->
            list.map { device ->
                if (device.id == deviceId) device.copy(trustState = trustState) else device
            }
        }
    }

    override fun removeDevice(deviceId: String) {
        var remaining: List<MacDevice> = emptyList()
        _devices.update { list ->
            remaining = list.filterNot { it.id == deviceId }
            remaining
        }
        if (_selectedDeviceId.value == deviceId) {
            _selectedDeviceId.value = remaining.firstOrNull {
                it.trustState == DeviceTrustState.TRUSTED
            }?.id ?: remaining.firstOrNull()?.id
        }
    }

    override fun cycleConnectionState(deviceId: String) {
        if (!isDemoModeEnabled) return
        val current = _devices.value.firstOrNull { it.id == deviceId } ?: return
        val next = when (current.connectionState) {
            DeviceConnectionState.CONNECTED -> DeviceConnectionState.DISCONNECTED
            DeviceConnectionState.DISCONNECTED -> DeviceConnectionState.CONNECTING
            DeviceConnectionState.CONNECTING -> DeviceConnectionState.CONNECTED
        }
        setDeviceConnectionState(deviceId, next)
    }

    override fun clearAllDevices() {
        if (!isDemoModeEnabled) return
        _devices.value = emptyList()
        _selectedDeviceId.value = null
    }

    override fun restoreSampleDevices() {
        if (!isDemoModeEnabled) return
        _devices.value = defaultSampleDevices
        _selectedDeviceId.value = defaultSampleDevices.first().id
    }

    override fun getPlaceholderFoldersFor(device: MacDevice?): List<RemoteFolderPlaceholder> {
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
