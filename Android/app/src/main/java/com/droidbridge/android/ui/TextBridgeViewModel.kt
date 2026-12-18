package com.droidbridge.android.ui

import androidx.lifecycle.ViewModel
import androidx.lifecycle.viewModelScope
import com.droidbridge.android.data.DeviceRepository
import com.droidbridge.android.data.WifiDeviceRepository
import com.droidbridge.android.data.textbridge.ReceivedTextRecord
import com.droidbridge.android.data.textbridge.SentTextRecord
import com.droidbridge.android.data.textbridge.TextBridgeRepository
import com.droidbridge.android.data.textbridge.TextBridgeValidation
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.launch

data class TextBridgeUiState(
    val connectedMacs: List<MacDevice> = emptyList(),
    val selectedMacId: String? = null,
    val selectedPairId: String? = null,
    val draftText: String = "",
    val utf8Bytes: Int = 0,
    val isSending: Boolean = false,
    val errorMessage: String? = null,
    val statusBanner: String? = null,
    val sentMessages: List<SentTextRecord> = emptyList(),
    val receivedMessages: List<ReceivedTextRecord> = emptyList(),
) {
    val selectedMac: MacDevice?
        get() = connectedMacs.firstOrNull { it.id.equals(selectedMacId, ignoreCase = true) }
            ?: connectedMacs.firstOrNull()
}

class TextBridgeViewModel(
    private val deviceRepository: DeviceRepository,
    private val wifiDeviceRepository: WifiDeviceRepository,
    private val textBridgeRepository: TextBridgeRepository,
) : ViewModel() {

    private val _selectedMacId = MutableStateFlow<String?>(null)
    private val _draftText = MutableStateFlow("")
    private val _isSending = MutableStateFlow(false)
    private val _errorMessage = MutableStateFlow<String?>(null)
    private val _statusBanner = MutableStateFlow<String?>(null)

    val uiState: StateFlow<TextBridgeUiState> = combine(
        deviceRepository.devices,
        deviceRepository.selectedDevice,
        _selectedMacId,
        _draftText,
        _isSending,
        _errorMessage,
        _statusBanner,
        textBridgeRepository.sentMessages,
        textBridgeRepository.receivedMessages,
    ) { values ->
        @Suppress("UNCHECKED_CAST")
        val allDevices = values[0] as List<MacDevice>
        val defaultSelected = values[1] as MacDevice?
        val explicitMacId = values[2] as String?
        val draft = values[3] as String
        val sending = values[4] as Boolean
        val error = values[5] as String?
        val banner = values[6] as String?
        @Suppress("UNCHECKED_CAST")
        val sent = values[7] as List<SentTextRecord>
        @Suppress("UNCHECKED_CAST")
        val received = values[8] as List<ReceivedTextRecord>

        val connected = allDevices.filter { it.connectionState == DeviceConnectionState.CONNECTED }
        val resolvedMacId = explicitMacId?.takeIf { id ->
            connected.any { it.id.equals(id, ignoreCase = true) }
        } ?: defaultSelected?.takeIf {
            it.connectionState == DeviceConnectionState.CONNECTED
        }?.id ?: connected.firstOrNull()?.id
        val resolvedPairId = resolvedMacId?.let { macId ->
            wifiDeviceRepository.getAuthenticatedPeer(macId)?.pairId
                ?: wifiDeviceRepository.trustedPeerFor(macId)?.pairId
        }
        val filteredSent = filterByPair(sent, resolvedPairId) { it.pairId }
        val filteredReceived = filterByPair(received, resolvedPairId) { it.pairId }

        TextBridgeUiState(
            connectedMacs = connected,
            selectedMacId = resolvedMacId,
            selectedPairId = resolvedPairId,
            draftText = draft,
            utf8Bytes = TextBridgeValidation.utf8ByteCount(draft),
            isSending = sending,
            errorMessage = error,
            statusBanner = banner,
            sentMessages = filteredSent,
            receivedMessages = filteredReceived,
        )
    }.stateIn(viewModelScope, SharingStarted.Eagerly, TextBridgeUiState())

    fun selectMac(macId: String) {
        _selectedMacId.value = macId
        _errorMessage.value = null
    }

    fun updateDraftText(text: String) {
        _draftText.value = text
        _errorMessage.value = null
        _statusBanner.value = null
    }

    fun prefillSharedText(text: String) {
        _draftText.value = text
        _errorMessage.value = null
        _statusBanner.value = "Choose a connected Mac and tap Send Text."
    }

    fun clearDraft() {
        _draftText.value = ""
        _errorMessage.value = null
        _statusBanner.value = null
    }

    fun sendText() {
        if (_isSending.value) return
        val state = uiState.value
        val target = state.selectedMac
        if (target == null) {
            _errorMessage.value = "Connect to a paired MacBook first."
            return
        }
        val text = _draftText.value
        val validationError = TextBridgeValidation.validateOutgoingText(text)
        if (validationError != null) {
            _errorMessage.value = validationError
            return
        }
        val peer = wifiDeviceRepository.getAuthenticatedPeer(target.id)
        if (peer == null) {
            _errorMessage.value = "${target.name} is not currently authenticated."
            return
        }
        viewModelScope.launch {
            _isSending.value = true
            _errorMessage.value = null
            _statusBanner.value = null
            val result = textBridgeRepository.sendText(peer, text)
            _isSending.value = false
            result.onSuccess {
                _draftText.value = ""
                _statusBanner.value = "Delivered to ${peer.displayName}."
            }.onFailure { err ->
                _errorMessage.value = err.message ?: "Could not send text."
            }
        }
    }

    fun deleteReceived(pairId: String, messageId: String) {
        textBridgeRepository.deleteReceived(pairId, messageId)
    }

    fun clearAllReceived() {
        val pairId = uiState.value.selectedPairId
        if (pairId != null) {
            textBridgeRepository.clearReceivedForPair(pairId)
        } else {
            textBridgeRepository.clearAllReceived()
        }
    }

    fun clearFeedback() {
        _errorMessage.value = null
        _statusBanner.value = null
    }

    companion object {
        fun <T> filterByPair(
            items: List<T>,
            selectedPairId: String?,
            pairIdSelector: (T) -> String,
        ): List<T> {
            if (selectedPairId.isNullOrBlank()) return emptyList()
            return items.filter { pairIdSelector(it).equals(selectedPairId, ignoreCase = true) }
        }
    }
}
