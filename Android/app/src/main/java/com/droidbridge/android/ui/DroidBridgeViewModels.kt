package com.droidbridge.android.ui

import android.content.ContentResolver
import android.net.Uri
import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import com.droidbridge.android.data.AppContainer
import com.droidbridge.android.data.DeviceRepository
import com.droidbridge.android.data.IncomingWifiOffer
import com.droidbridge.android.data.QrPairingOutcome
import com.droidbridge.android.data.SettingsRepository
import com.droidbridge.android.data.TransferRepository
import com.droidbridge.android.data.UnpairOutcome
import com.droidbridge.android.data.UriFileMetadataReader
import com.droidbridge.android.data.WifiDeviceRepository
import com.droidbridge.android.data.WifiTransferCoordinator
import com.droidbridge.android.data.remotefs.AndroidFolderGrant
import com.droidbridge.android.data.remotefs.AndroidFolderGrantStore
import com.droidbridge.android.data.remotefs.AndroidRemoteFsRelay
import com.droidbridge.android.data.remotefs.PeerGrantSyncStatus
import com.droidbridge.android.ui.screens.ReceivingDestinationMode
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.PickedFileItem
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.network.discovery.DiscoveredMacEndpoint
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.map
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class HomeUiState(
    val selectedDevice: MacDevice? = null,
    val unpairedDiscovered: List<DiscoveredMacEndpoint> = emptyList(),
    val incomingOffers: List<IncomingWifiOffer> = emptyList(),
    val safDestinationTreeUri: String? = null,
    val offerErrorMessage: String? = null,
    val activeTransfers: List<ActiveTransfer> = emptyList(),
    val recentTransfers: List<TransferRecord> = emptyList(),
    val isDemoModeEnabled: Boolean = false,
)

class HomeViewModel(
    private val deviceRepository: DeviceRepository,
    private val transferRepository: TransferRepository,
    private val transferCoordinator: WifiTransferCoordinator? = null,
    private val settingsRepository: SettingsRepository? = null,
) : ViewModel() {

    private val wifiRepo = deviceRepository as? WifiDeviceRepository
    private val _offerErrorMessage = MutableStateFlow<String?>(null)

    private val baseStateFlow = combine(
        deviceRepository.selectedDevice,
        wifiRepo?.unpairedDiscoveredDevices ?: MutableStateFlow(emptyList()),
        transferRepository.activeTransfers,
    ) { device, unpaired, transfers ->
        Triple(device, unpaired, transfers)
    }

    val uiState: StateFlow<HomeUiState> = combine(
        baseStateFlow,
        transferCoordinator?.pendingOffers ?: MutableStateFlow(emptyList()),
        settingsRepository?.safDestinationTreeUri ?: MutableStateFlow(null),
        _offerErrorMessage,
        transferRepository.history,
    ) { (device, unpaired, transfers), offers, safTree, offerError, history ->
        HomeUiState(
            selectedDevice = device,
            unpairedDiscovered = unpaired,
            incomingOffers = offers,
            safDestinationTreeUri = safTree,
            offerErrorMessage = offerError,
            activeTransfers = transfers,
            recentTransfers = history.take(2),
            isDemoModeEnabled = transferRepository.isDemoModeEnabled,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = HomeUiState(
            selectedDevice = deviceRepository.selectedDevice.value,
            unpairedDiscovered = wifiRepo?.unpairedDiscoveredDevices?.value ?: emptyList(),
            incomingOffers = transferCoordinator?.pendingOffers?.value ?: emptyList(),
            safDestinationTreeUri = settingsRepository?.safDestinationTreeUri?.value,
            activeTransfers = transferRepository.activeTransfers.value,
            recentTransfers = transferRepository.history.value.take(2),
            isDemoModeEnabled = transferRepository.isDemoModeEnabled,
        ),
    )

    fun onSafFolderSelected(uri: Uri) {
        settingsRepository?.updateSafDestinationTreeUri(uri.toString())
        _offerErrorMessage.value = null
    }

    fun acceptOffer(offer: IncomingWifiOffer, mode: ReceivingDestinationMode) {
        val coordinator = transferCoordinator ?: return
        coordinator.acceptOffer(
            offer = offer,
            destinationMode = mode,
            safTreeUri = settingsRepository?.safDestinationTreeUri?.value,
        ).onFailure { err ->
            _offerErrorMessage.value = err.message ?: "Unable to accept transfer."
        }.onSuccess {
            _offerErrorMessage.value = null
        }
    }

    fun rejectOffer(offer: IncomingWifiOffer) {
        transferCoordinator?.rejectOffer(offer)
        _offerErrorMessage.value = null
    }

    fun dismissOfferError() {
        _offerErrorMessage.value = null
    }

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
    val unpairedDiscovered: List<DiscoveredMacEndpoint> = emptyList(),
    val isDiscovering: Boolean = false,
    val discoveryError: String? = null,
    val storageError: String? = null,
    val statusMessage: String? = null,
    val isDemoModeEnabled: Boolean = false,
)

class DevicesViewModel(
    private val deviceRepository: DeviceRepository,
) : ViewModel() {

    private val wifiRepo = deviceRepository as? WifiDeviceRepository
    private val _statusMessage = MutableStateFlow<String?>(null)

    val uiState: StateFlow<DevicesUiState> = combine(
        deviceRepository.devices,
        deviceRepository.selectedDeviceId,
        wifiRepo?.unpairedDiscoveredDevices ?: MutableStateFlow(emptyList()),
        wifiRepo?.isDiscovering ?: MutableStateFlow(false),
        wifiRepo?.discoveryError ?: MutableStateFlow(null),
    ) { devices, selectedId, unpaired, discovering, discError ->
        DevicesUiState(
            devices = devices,
            selectedDeviceId = selectedId,
            unpairedDiscovered = unpaired,
            isDiscovering = discovering,
            discoveryError = discError,
            storageError = wifiRepo?.storageError?.value,
            statusMessage = _statusMessage.value,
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

    fun startDiscovery() {
        wifiRepo?.startDiscovery()
    }

    fun stopDiscovery() {
        wifiRepo?.stopDiscovery()
    }

    fun selectDevice(deviceId: String) = deviceRepository.selectDevice(deviceId)

    fun verifyTrustedDevice(macId: String, manualHost: String? = null, manualPort: Int? = null) {
        viewModelScope.launch {
            val endpoint = if (manualHost != null && manualPort != null) {
                manualHost to manualPort
            } else {
                null
            }
            wifiRepo?.verifyTrustedDevice(macId, endpoint)
        }
    }

    fun unpairDevice(macId: String) {
        viewModelScope.launch {
            val outcome = wifiRepo?.unpairDevice(macId)
            if (outcome is UnpairOutcome.Removed) {
                _statusMessage.value = outcome.note
            } else {
                deviceRepository.removeDevice(macId)
            }
        }
    }

    suspend fun pairWithQrJson(rawQrJson: String): QrPairingOutcome {
        return wifiRepo?.pairWithQrJson(rawQrJson)
            ?: QrPairingOutcome.Failed("Wi-Fi pairing is unavailable in demo mode.")
    }

    fun dismissStatusMessage() {
        _statusMessage.value = null
    }

    fun cycleConnectionState(deviceId: String) = deviceRepository.cycleConnectionState(deviceId)

    fun clearAllDevices() = deviceRepository.clearAllDevices()

    fun restoreSampleDevices() = deviceRepository.restoreSampleDevices()
}

data class SendFilesUiState(
    val selectedDevice: MacDevice? = null,
    val pickedFiles: List<PickedFileItem> = emptyList(),
    val errorMessage: String? = null,
    val isSubmitting: Boolean = false,
    val isResolvingShare: Boolean = false,
)

class SendFilesViewModel(
    private val deviceRepository: DeviceRepository,
    private val transferCoordinator: WifiTransferCoordinator? = null,
) : ViewModel() {

    private val _pickedFiles = MutableStateFlow<List<PickedFileItem>>(emptyList())
    private val _errorMessage = MutableStateFlow<String?>(null)
    private val _isSubmitting = MutableStateFlow(false)
    private val _isResolvingShare = MutableStateFlow(false)

    val uiState: StateFlow<SendFilesUiState> = combine(
        deviceRepository.selectedDevice,
        _pickedFiles,
        _errorMessage,
        _isSubmitting,
        _isResolvingShare,
    ) { device, files, error, submitting, resolving ->
        SendFilesUiState(
            selectedDevice = device,
            pickedFiles = files,
            errorMessage = error,
            isSubmitting = submitting,
            isResolvingShare = resolving,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = SendFilesUiState(selectedDevice = deviceRepository.selectedDevice.value),
    )

    fun setResolvingShare(resolving: Boolean) {
        _isResolvingShare.value = resolving
    }

    fun onUrisSelected(contentResolver: ContentResolver, uris: List<Uri>) {
        if (uris.isEmpty()) {
            return
        }

        val resolved = mutableListOf<PickedFileItem>()
        var failureCount = 0

        for (uri in uris) {
            val readable = runCatching {
                contentResolver.openInputStream(uri)?.use { true } ?: false
            }.getOrDefault(false)
            if (!readable) {
                failureCount++
                continue
            }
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
            "$failureCount selected file(s) could not be accessed or permission expired."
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

    fun applySharedBatch(batch: com.droidbridge.android.share.ParsedShareResult) {
        if (batch.items.isNotEmpty()) {
            val existingUris = _pickedFiles.value.map { it.uri }.toSet()
            val newItems = batch.items.filterNot { it.uri in existingUris }
            _pickedFiles.value = _pickedFiles.value + newItems
        }
        if (batch.rejectedCount > 0) {
            _errorMessage.value = "${batch.rejectedCount} shared item(s) could not be accessed."
        }
    }

    fun sendSelectedFiles(): Boolean {
        if (_isSubmitting.value) return false
        val coordinator = transferCoordinator ?: return false
        val device = deviceRepository.selectedDevice.value ?: run {
            _errorMessage.value = "Select a connected MacBook first."
            return false
        }
        val uris = _pickedFiles.value.map { it.uri }
        if (uris.isEmpty()) return false
        _isSubmitting.value = true
        val result = coordinator.sendFiles(device.id, uris)
        return result.fold(
            onSuccess = {
                _pickedFiles.value = emptyList()
                _errorMessage.value = null
                _isSubmitting.value = false
                true
            },
            onFailure = { err ->
                _errorMessage.value = err.message ?: "Unable to start transfer."
                _isSubmitting.value = false
                false
            },
        )
    }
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
    val safDestinationTreeUri: String? = null,
    val folderGrants: List<AndroidFolderGrant> = emptyList(),
    val pairedMacs: List<MacDevice> = emptyList(),
    val pairIdsByMacId: Map<String, String> = emptyMap(),
    val grantSyncStatuses: Map<String, PeerGrantSyncStatus> = emptyMap(),
    val storageErrorMessage: String? = null,
    val backgroundAvailabilityEnabled: Boolean = false,
    val connectionSummary: String = "Background availability off",
)

class SettingsViewModel(
    private val settingsRepository: SettingsRepository,
    private val deviceRepository: DeviceRepository,
    private val folderGrantStore: AndroidFolderGrantStore,
    private val wifiDeviceRepository: WifiDeviceRepository?,
    private val wifiTransferCoordinator: WifiTransferCoordinator?,
    private val androidRemoteFsRelay: AndroidRemoteFsRelay? = null,
    private val connectionSupervisor: com.droidbridge.android.lifecycle.ConnectionSupervisor? = null,
) : ViewModel() {

    private val _storageErrorMessage = MutableStateFlow<String?>(null)

    private fun buildPairIdMap(devices: List<MacDevice>): Map<String, String> =
        devices.mapNotNull { dev ->
            wifiDeviceRepository?.trustedPeerFor(dev.id)?.pairId?.let { dev.id to it }
        }.toMap()

    val uiState: StateFlow<SettingsUiState> = combine(
        settingsRepository.localDeviceName,
        settingsRepository.themeMode,
        settingsRepository.safDestinationTreeUri,
        folderGrantStore.grants,
        deviceRepository.devices,
        _storageErrorMessage,
        androidRemoteFsRelay?.grantSyncStatuses ?: MutableStateFlow<Map<String, PeerGrantSyncStatus>>(emptyMap()),
        settingsRepository.backgroundAvailabilityEnabled,
        connectionSupervisor?.connectionSummary ?: MutableStateFlow("Background availability off"),
    ) { values ->
        @Suppress("UNCHECKED_CAST")
        val devices = values[4] as List<MacDevice>
        @Suppress("UNCHECKED_CAST")
        val grants = values[3] as List<AndroidFolderGrant>
        @Suppress("UNCHECKED_CAST")
        val syncMap = values[6] as Map<String, PeerGrantSyncStatus>
        SettingsUiState(
            localDeviceName = values[0] as String,
            themeMode = values[1] as ThemeMode,
            safDestinationTreeUri = values[2] as String?,
            folderGrants = grants,
            pairedMacs = devices,
            pairIdsByMacId = buildPairIdMap(devices),
            grantSyncStatuses = syncMap,
            storageErrorMessage = values[5] as String?,
            backgroundAvailabilityEnabled = values[7] as Boolean,
            connectionSummary = values[8] as String,
        )
    }.stateIn(
        scope = viewModelScope,
        started = SharingStarted.WhileSubscribed(5_000),
        initialValue = SettingsUiState(
            localDeviceName = settingsRepository.localDeviceName.value,
            themeMode = settingsRepository.themeMode.value,
            safDestinationTreeUri = settingsRepository.safDestinationTreeUri.value,
            folderGrants = folderGrantStore.grants.value,
            pairedMacs = deviceRepository.devices.value,
            pairIdsByMacId = buildPairIdMap(deviceRepository.devices.value),
            grantSyncStatuses = androidRemoteFsRelay?.grantSyncStatuses?.value ?: emptyMap(),
            backgroundAvailabilityEnabled = settingsRepository.backgroundAvailabilityEnabled.value,
            connectionSummary = connectionSupervisor?.connectionSummary?.value ?: "Background availability off",
        ),
    )

    fun setBackgroundAvailabilityEnabled(enabled: Boolean) {
        if (enabled) {
            connectionSupervisor?.enableBackgroundAvailability()
                ?: settingsRepository.updateBackgroundAvailabilityEnabled(true)
        } else {
            connectionSupervisor?.stopBackgroundAvailability()
                ?: settingsRepository.updateBackgroundAvailabilityEnabled(false)
        }
    }

    fun updateLocalDeviceName(name: String) = settingsRepository.updateLocalDeviceName(name)

    fun updateThemeMode(mode: ThemeMode) = settingsRepository.updateThemeMode(mode)

    fun updateSafDestinationTreeUri(uriString: String?) =
        settingsRepository.updateSafDestinationTreeUri(uriString)

    fun addFolderGrant(macId: String, treeUri: Uri) {
        val peer = wifiDeviceRepository?.trustedPeerFor(macId) ?: run {
            _storageErrorMessage.value = "Selected MacBook is not paired. Pair it first to share folders."
            return
        }
        _storageErrorMessage.value = null
        folderGrantStore.addGrant(pairId = peer.pairId, treeUri = treeUri)
        wifiTransferCoordinator?.syncRemoteGrantsNow(peer.pairId)
    }

    fun authorizeSharedStorage(macId: String) {
        if (!com.droidbridge.android.data.remotefs.SharedStorageAccessPolicy.isSharedStorageOptInSupported() ||
            !com.droidbridge.android.data.remotefs.SharedStorageAccessPolicy.hasSystemAllFilesAccess()
        ) {
            _storageErrorMessage.value = "Grant All Files Access in Android Settings first."
            return
        }
        val peer = wifiDeviceRepository?.trustedPeerFor(macId) ?: run {
            _storageErrorMessage.value = "Selected MacBook is not paired. Pair it first to share storage."
            return
        }
        _storageErrorMessage.value = null
        folderGrantStore.addSharedStorageGrant(pairId = peer.pairId)
        wifiTransferCoordinator?.syncRemoteGrantsNow(peer.pairId)
    }

    fun retryGrantSync(macId: String) {
        val peer = wifiDeviceRepository?.trustedPeerFor(macId) ?: return
        wifiTransferCoordinator?.syncRemoteGrantsNow(peer.pairId)
    }

    fun toggleGrantAccess(grantId: String) {
        val current = folderGrantStore.grants.value.firstOrNull { it.grantId == grantId } ?: return
        val next = if (current.access == AndroidFolderGrant.ACCESS_READ_WRITE) {
            AndroidFolderGrant.ACCESS_READ_ONLY
        } else {
            AndroidFolderGrant.ACCESS_READ_WRITE
        }
        folderGrantStore.setGrantAccess(grantId, next)
        wifiTransferCoordinator?.syncRemoteGrantsNow(current.pairId)
    }

    fun toggleGrantAllowDelete(grantId: String) {
        val current = folderGrantStore.grants.value.firstOrNull { it.grantId == grantId } ?: return
        if (current.access != AndroidFolderGrant.ACCESS_READ_WRITE) return
        folderGrantStore.setGrantAllowDelete(grantId, !current.allowDelete)
        wifiTransferCoordinator?.syncRemoteGrantsNow(current.pairId)
    }

    fun revokeFolderGrant(grantId: String) {
        androidRemoteFsRelay?.cancelOperationsForGrant(grantId)
        val removed = folderGrantStore.revokeGrant(grantId) ?: return
        wifiTransferCoordinator?.syncRemoteGrantsNow(removed.pairId)
    }

    fun revokeAllGrantsForMac(macId: String) {
        val peer = wifiDeviceRepository?.trustedPeerFor(macId) ?: return
        androidRemoteFsRelay?.cancelOperationsForPair(peer.pairId)
        folderGrantStore.revokeAllForPair(peer.pairId)
        wifiTransferCoordinator?.syncRemoteGrantsNow(peer.pairId)
    }
}

class DroidBridgeViewModelFactory(
    private val container: AppContainer,
) : ViewModelProvider.Factory {
    @Suppress("UNCHECKED_CAST")
    override fun <T : ViewModel> create(modelClass: Class<T>): T {
        return when {
            modelClass.isAssignableFrom(HomeViewModel::class.java) ->
                HomeViewModel(
                    container.deviceRepository,
                    container.transferRepository,
                    container.wifiTransferCoordinator,
                    container.settingsRepository,
                ) as T
            modelClass.isAssignableFrom(DevicesViewModel::class.java) ->
                DevicesViewModel(container.deviceRepository) as T
            modelClass.isAssignableFrom(SendFilesViewModel::class.java) ->
                SendFilesViewModel(container.deviceRepository, container.wifiTransferCoordinator) as T
            modelClass.isAssignableFrom(BrowseMacViewModel::class.java) ->
                BrowseMacViewModel(
                    container.deviceRepository,
                    container.remoteBrowseRepository,
                    container.settingsRepository,
                ) as T
            modelClass.isAssignableFrom(TextBridgeViewModel::class.java) ->
                TextBridgeViewModel(
                    container.deviceRepository,
                    container.wifiDeviceRepository,
                    container.textBridgeRepository,
                ) as T
            modelClass.isAssignableFrom(HistoryViewModel::class.java) ->
                HistoryViewModel(container.transferRepository) as T
            modelClass.isAssignableFrom(SettingsViewModel::class.java) ->
                SettingsViewModel(
                    container.settingsRepository,
                    container.deviceRepository,
                    container.androidFolderGrantStore,
                    container.wifiDeviceRepository,
                    container.wifiTransferCoordinator,
                    container.androidRemoteFsRelay,
                    container.connectionSupervisor,
                ) as T
            else -> throw IllegalArgumentException("Unknown ViewModel class: ${modelClass.name}")
        }
    }
}
