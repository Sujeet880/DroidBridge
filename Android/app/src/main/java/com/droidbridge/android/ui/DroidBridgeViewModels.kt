package com.droidbridge.android.ui

import android.content.ContentResolver
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.droidbridge.android.data.AppContainer
import com.droidbridge.android.data.DeviceRepository
import com.droidbridge.android.data.SettingsRepository
import com.droidbridge.android.data.TransferRepository
import com.droidbridge.android.data.UriFileMetadataReader
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.PickedFileItem
import com.droidbridge.android.model.RemoteFolderPlaceholder
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.model.TransferRecord
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn

data class HomeUiState(
    val selectedDevice: MacDevice? = null,
    val activeTransfers: List<ActiveTransfer> = emptyList(),
    val isDemoModeEnabled: Boolean = false,
)

class HomeViewModel(
    private val deviceRepository: DeviceRepository,
    private val transferRepository: TransferRepository,
) : ViewModel() {

    val uiState: StateFlow<HomeUiState> = combine(
        deviceRepository.selectedDevice,
        transferRepository.activeTransfers,
    ) { device, transfers ->
        HomeUiState(
            selectedDevice = device,
            activeTransfers = transfers,
            isDemoModeEnabled = transferRepository.isDemoModeEnabled,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = HomeUiState(
            selectedDevice = deviceRepository.selectedDevice.value,
            activeTransfers = transferRepository.activeTransfers.value,
            isDemoModeEnabled = transferRepository.isDemoModeEnabled,
        ),
    )

    fun cancelTransfer(transferId: String) = transferRepository.cancelTransfer(transferId)

    fun dismissTransfer(transferId: String) = transferRepository.dismissTransfer(transferId)

    fun restoreSampleTransfers() {
        val list = deviceRepository.devices.value
        val primary = deviceRepository.selectedDevice.value ?: list.firstOrNull()
        val secondary = list.firstOrNull { it.id != primary?.id } ?: primary
        transferRepository.restoreSampleTransfers(primary, secondary)
    }
}

data class DevicesUiState(
    val devices: List<MacDevice> = emptyList(),
    val selectedDeviceId: String? = null,
    val isDemoModeEnabled: Boolean = false,
)

class DevicesViewModel(
    private val deviceRepository: DeviceRepository,
) : ViewModel() {

    val uiState: StateFlow<DevicesUiState> = combine(
        deviceRepository.devices,
        deviceRepository.selectedDeviceId,
    ) { devices, selectedId ->
        DevicesUiState(
            devices = devices,
            selectedDeviceId = selectedId,
            isDemoModeEnabled = deviceRepository.isDemoModeEnabled,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = DevicesUiState(
            devices = deviceRepository.devices.value,
            selectedDeviceId = deviceRepository.selectedDeviceId.value,
            isDemoModeEnabled = deviceRepository.isDemoModeEnabled,
        ),
    )

    fun selectDevice(deviceId: String) = deviceRepository.selectDevice(deviceId)

    fun cycleConnectionState(deviceId: String) = deviceRepository.cycleConnectionState(deviceId)

    fun clearAllDevices() = deviceRepository.clearAllDevices()

    fun restoreSampleDevices() = deviceRepository.restoreSampleDevices()
}

data class SendFilesUiState(
    val selectedDevice: MacDevice? = null,
    val pickedFiles: List<PickedFileItem> = emptyList(),
    val errorMessage: String? = null,
)

class SendFilesViewModel(
    private val deviceRepository: DeviceRepository,
) : ViewModel() {

    private val _pickedFiles = MutableStateFlow<List<PickedFileItem>>(emptyList())
    private val _errorMessage = MutableStateFlow<String?>(null)

    val uiState: StateFlow<SendFilesUiState> = combine(
        deviceRepository.selectedDevice,
        _pickedFiles,
        _errorMessage,
    ) { device, files, error ->
        SendFilesUiState(
            selectedDevice = device,
            pickedFiles = files,
            errorMessage = error,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = SendFilesUiState(selectedDevice = deviceRepository.selectedDevice.value),
    )

    fun onUrisSelected(contentResolver: ContentResolver, uris: List<Uri>) {
        if (uris.isEmpty()) {
            return
        }

        val resolved = mutableListOf<PickedFileItem>()
        var failureCount = 0

        for (uri in uris) {
            UriFileMetadataReader.readMetadata(contentResolver, uri)
                .onSuccess { item -> resolved.add(item) }
                .onFailure { failureCount++ }
        }

        if (resolved.isNotEmpty()) {
            val existingUris = _pickedFiles.value.map { it.uri }.toSet()
            val newItems = resolved.filterNot { it.uri in existingUris }
            _pickedFiles.value = _pickedFiles.value + newItems
        }

        _errorMessage.value = if (failureCount > 0) {
            "Could not read metadata for $failureCount selected item(s)."
        } else {
            null
        }
    }

    fun removeFile(uri: Uri) {
        _pickedFiles.value = _pickedFiles.value.filterNot { it.uri == uri }
    }

    fun clearFiles() {
        _pickedFiles.value = emptyList()
        _errorMessage.value = null
    }

    fun dismissError() {
        _errorMessage.value = null
    }
}

data class BrowseMacUiState(
    val selectedDevice: MacDevice? = null,
    val folders: List<RemoteFolderPlaceholder> = emptyList(),
)

class BrowseMacViewModel(
    private val deviceRepository: DeviceRepository,
) : ViewModel() {

    val uiState: StateFlow<BrowseMacUiState> = deviceRepository.selectedDevice
        .map { device ->
            BrowseMacUiState(
                selectedDevice = device,
                folders = deviceRepository.getPlaceholderFoldersFor(device),
            )
        }
        .stateIn(
            scope = viewModelScope,
            started = SharingStarted.WhileSubscribed(5_000),
            initialValue = BrowseMacUiState(
                selectedDevice = deviceRepository.selectedDevice.value,
                folders = deviceRepository.getPlaceholderFoldersFor(deviceRepository.selectedDevice.value),
            ),
        )
}

data class HistoryUiState(
    val records: List<TransferRecord> = emptyList(),
    val isDemoModeEnabled: Boolean = false,
)

class HistoryViewModel(
    private val transferRepository: TransferRepository,
) : ViewModel() {

    val uiState: StateFlow<HistoryUiState> = transferRepository.history
        .map { records ->
            HistoryUiState(
                records = records,
                isDemoModeEnabled = transferRepository.isDemoModeEnabled,
            )
        }
        .stateIn(
            scope = viewModelScope,
            started = SharingStarted.WhileSubscribed(5_000),
            initialValue = HistoryUiState(
                records = transferRepository.history.value,
                isDemoModeEnabled = transferRepository.isDemoModeEnabled,
            ),
        )

    fun clearHistory() = transferRepository.clearHistory()

    fun restoreSampleHistory() = transferRepository.restoreSampleHistory()
}

data class SettingsUiState(
    val localDeviceName: String = "",
    val themeMode: ThemeMode = ThemeMode.SYSTEM,
)

class SettingsViewModel(
    private val settingsRepository: SettingsRepository,
) : ViewModel() {

    val uiState: StateFlow<SettingsUiState> = combine(
        settingsRepository.localDeviceName,
        settingsRepository.themeMode,
    ) { name, theme ->
        SettingsUiState(localDeviceName = name, themeMode = theme)
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = SettingsUiState(
            localDeviceName = settingsRepository.localDeviceName.value,
            themeMode = settingsRepository.themeMode.value,
        ),
    )

    fun updateLocalDeviceName(name: String) = settingsRepository.updateLocalDeviceName(name)

    fun updateThemeMode(mode: ThemeMode) = settingsRepository.updateThemeMode(mode)
}

class DroidBridgeViewModelFactory(
    private val container: AppContainer,
) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T {
        return when {
            modelClass.isAssignableFrom(HomeViewModel::class.java) ->
                HomeViewModel(container.deviceRepository, container.transferRepository) as T
            modelClass.isAssignableFrom(DevicesViewModel::class.java) ->
                DevicesViewModel(container.deviceRepository) as T
            modelClass.isAssignableFrom(SendFilesViewModel::class.java) ->
                SendFilesViewModel(container.deviceRepository) as T
            modelClass.isAssignableFrom(BrowseMacViewModel::class.java) ->
                BrowseMacViewModel(container.deviceRepository) as T
            modelClass.isAssignableFrom(HistoryViewModel::class.java) ->
                HistoryViewModel(container.transferRepository) as T
            modelClass.isAssignableFrom(SettingsViewModel::class.java) ->
                SettingsViewModel(container.settingsRepository) as T
            else -> throw IllegalArgumentException("Unknown ViewModel class: ${modelClass.name}")
        }
    }
}
