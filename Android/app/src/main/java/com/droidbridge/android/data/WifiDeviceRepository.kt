package com.droidbridge.android.data

import com.droidbridge.android.data.identity.InstallationIdentityStore
import com.droidbridge.android.data.trust.TrustStoreCorruptedException
import com.droidbridge.android.data.trust.TrustedPeerRecord
import com.droidbridge.android.data.trust.TrustedPeerStore
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.DeviceDiscoveryInfo
import com.droidbridge.android.model.DeviceTrustState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.PeerAuthStatus
import com.droidbridge.android.model.RemoteFolderPlaceholder
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.InfoApiResult
import com.droidbridge.android.network.api.PairingApiResult
import com.droidbridge.android.network.api.RevokeApiResult
import com.droidbridge.android.network.discovery.DiscoveredMacEndpoint
import com.droidbridge.android.network.discovery.NsdDiscoveryManager
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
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
import kotlinx.coroutines.launch
import java.util.concurrent.atomic.AtomicBoolean

sealed interface QrPairingOutcome {
    data class Paired(val macName: String) : QrPairingOutcome
    data class Failed(val message: String) : QrPairingOutcome
}

sealed interface UnpairOutcome {
    data class Removed(val remoteRevoked: Boolean, val note: String) : UnpairOutcome
}

/**
 * Production W1 implementation of [DeviceRepository]:
 * - Persists paired MacBooks in [TrustedPeerStore] (Android Keystore encrypted)
 * - Observes untrusted local-network advertisements via [NsdDiscoveryManager]
 * - Verifies identity and bearer credentials via [DroidBridgeApiClient]
 */
class WifiDeviceRepository(
    private val trustedPeerStore: TrustedPeerStore,
    private val identityStore: InstallationIdentityStore,
    private val nsdDiscoveryManager: NsdDiscoveryManager,
    private val apiClient: DroidBridgeApiClient,
    private val settingsRepository: SettingsRepository,
) : DeviceRepository {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val pairingInFlight = AtomicBoolean(false)

    private val _trustedRecords = MutableStateFlow<List<TrustedPeerRecord>>(emptyList())
    private val _authStatuses = MutableStateFlow<Map<String, Pair<PeerAuthStatus, String?>>>(emptyMap())
    private val _selectedDeviceId = MutableStateFlow<String?>(null)
    private val _storageError = MutableStateFlow<String?>(null)

    val storageError: StateFlow<String?> = _storageError.asStateFlow()
    val isDiscovering: StateFlow<Boolean> = nsdDiscoveryManager.isDiscovering
    val discoveryError: StateFlow<String?> = nsdDiscoveryManager.discoveryError

    val unpairedDiscoveredDevices: StateFlow<List<DiscoveredMacEndpoint>> = combine(
        nsdDiscoveryManager.discoveredEndpoints,
        _trustedRecords,
    ) { discovered, trusted ->
        val trustedIds = trusted.map { it.macId.lowercase() }.toSet()
        discovered.filterNot { it.macId.lowercase() in trustedIds }
    }.stateIn(scope, SharingStarted.Eagerly, emptyList())

    override val isDemoModeEnabled: Boolean = false

    override val devices: StateFlow<List<MacDevice>> = combine(
        _trustedRecords,
        nsdDiscoveryManager.discoveredEndpoints,
        _authStatuses,
    ) { trusted, discovered, authMap ->
        val discoveredById = discovered.associateBy { it.macId.lowercase() }
        trusted.map { record ->
            val key = record.macId.lowercase()
            val liveEndpoint = discoveredById[key]
            val authEntry = authMap[key]
            val authStatus = authEntry?.first ?: PeerAuthStatus.TRUSTED_OFFLINE
            val statusMessage = authEntry?.second

            val connectionState = when (authStatus) {
                PeerAuthStatus.AUTHENTICATED -> DeviceConnectionState.CONNECTED
                PeerAuthStatus.PAIRING -> DeviceConnectionState.CONNECTING
                else -> DeviceConnectionState.DISCONNECTED
            }

            val lastSeen = when (authStatus) {
                PeerAuthStatus.AUTHENTICATED -> "Connected"
                PeerAuthStatus.PAIRING -> "Connecting…"
                PeerAuthStatus.AUTH_REJECTED -> "Pairing required"
                PeerAuthStatus.CERT_MISMATCH -> "Verification failed"
                PeerAuthStatus.UNAVAILABLE -> "Offline"
                PeerAuthStatus.TRUSTED_OFFLINE -> {
                    if (liveEndpoint != null) "Available" else "Offline"
                }
                PeerAuthStatus.UNPAIRED_DISCOVERED -> "Available"
            }

            MacDevice(
                id = record.macId,
                name = record.displayName,
                modelLabel = "MacBook",
                osVersion = "",
                connectionState = connectionState,
                lastSeenLabel = lastSeen,
                trustState = DeviceTrustState.TRUSTED,
                authStatus = authStatus,
                discoveryInfo = if (liveEndpoint != null) {
                    DeviceDiscoveryInfo(
                        isDiscovered = true,
                        endpointSummary = null,
                    )
                } else {
                    DeviceDiscoveryInfo(isDiscovered = false)
                },
                isSimulated = false,
            )
        }
    }.stateIn(scope, SharingStarted.Eagerly, emptyList())

    override val selectedDeviceId: StateFlow<String?> = _selectedDeviceId.asStateFlow()

    override val selectedDevice: StateFlow<MacDevice?> = combine(devices, _selectedDeviceId) { list, id ->
        list.firstOrNull { it.id == id }
    }.stateIn(scope, SharingStarted.Eagerly, null)

    init {
        loadTrustedPeers()
        scope.launch {
            nsdDiscoveryManager.discoveredEndpoints.collect { endpoints ->
                // Auto-verify trusted Macs when their NSD endpoint appears or changes
                val trustedMap = _trustedRecords.value.associateBy { it.macId.lowercase() }
                for (ep in endpoints) {
                    if (trustedMap.containsKey(ep.macId.lowercase())) {
                        verifyTrustedDevice(ep.macId, ep.host to ep.port)
                    }
                }
            }
        }
    }

    fun startDiscovery() = nsdDiscoveryManager.startDiscovery()

    fun stopDiscovery() = nsdDiscoveryManager.stopDiscovery()

    fun loadTrustedPeers() {
        try {
            val loaded = trustedPeerStore.loadPeers()
            _trustedRecords.value = loaded
            if (_selectedDeviceId.value == null || loaded.none { it.macId == _selectedDeviceId.value }) {
                _selectedDeviceId.value = loaded.firstOrNull()?.macId
            }
            _storageError.value = null
        } catch (e: TrustStoreCorruptedException) {
            _storageError.value = e.message ?: "Trusted device storage could not be decrypted."
        }
    }

    suspend fun pairWithQrJson(rawQrJson: String): QrPairingOutcome {
        if (!pairingInFlight.compareAndSet(false, true)) {
            return QrPairingOutcome.Failed("Pairing is already in progress.")
        }
        return try {
            val payload = try {
                ProtocolJsonParser.parseQrPairingPayload(rawQrJson)
            } catch (e: ProtocolValidationException) {
                return QrPairingOutcome.Failed(e.message ?: "Invalid DroidBridge pairing QR code.")
            }

            val phoneId = identityStore.getOrCreateInstallationId()
            val phoneName = settingsRepository.localDeviceName.value

            when (val result = apiClient.pair(payload, phoneId, phoneName)) {
                is PairingApiResult.Success -> {
                    val record = TrustedPeerRecord(
                        macId = result.response.macId,
                        displayName = payload.name,
                        spkiSha256 = payload.spki,
                        pairId = result.response.pairId,
                        bearerToken = result.response.token,
                        lastKnownHost = payload.host,
                        lastKnownPort = payload.port,
                        pairedAtEpochMs = System.currentTimeMillis(),
                    )
                    trustedPeerStore.upsertPeer(record)
                    _trustedRecords.update { list ->
                        list.filterNot { it.macId.equals(record.macId, ignoreCase = true) } + record
                    }
                    _authStatuses.update { map ->
                        map + (record.macId.lowercase() to (PeerAuthStatus.AUTHENTICATED to null))
                    }
                    _selectedDeviceId.value = record.macId
                    QrPairingOutcome.Paired(record.displayName)
                }
                is PairingApiResult.CertificateMismatch -> {
                    QrPairingOutcome.Failed("Couldn't verify this device. Pair with it again to continue.")
                }
                is PairingApiResult.Rejected -> {
                    val userMessage = when (result.httpCode) {
                        410 -> "Pairing code expired. Generate a new code on your Mac."
                        403 -> "Pairing was declined on your Mac."
                        429 -> "Too many pairing attempts. Wait a moment and try again."
                        409 -> "This pairing code was already used."
                        else -> "Couldn't pair with this Mac. Please try again."
                    }
                    QrPairingOutcome.Failed(userMessage)
                }
                is PairingApiResult.NetworkFailure -> {
                    QrPairingOutcome.Failed("Couldn't reach your Mac. Check that both devices are on the same Wi-Fi network.")
                }
            }
        } finally {
            pairingInFlight.set(false)
        }
    }

    suspend fun verifyTrustedDevice(
        macId: String,
        manualOrDiscoveredEndpoint: Pair<String, Int>? = null,
    ) {
        val record = _trustedRecords.value.firstOrNull { it.macId.equals(macId, ignoreCase = true) }
            ?: return
        val key = record.macId.lowercase()

        val discovered = nsdDiscoveryManager.discoveredEndpoints.value
            .firstOrNull { it.macId.equals(macId, ignoreCase = true) }
        val host = manualOrDiscoveredEndpoint?.first
            ?: discovered?.host
            ?: record.lastKnownHost
        val port = manualOrDiscoveredEndpoint?.second
            ?: discovered?.port
            ?: record.lastKnownPort

        if (host == null || port == null || !LocalNetworkValidator.isValidLocalLiteralIp(host)) {
            _authStatuses.update {
                it + (key to (PeerAuthStatus.TRUSTED_OFFLINE to "No reachable local endpoint"))
            }
            return
        }

        val result = apiClient.verifyInfo(
            host = host,
            port = port,
            expectedMacId = record.macId,
            expectedSpki = record.spkiSha256,
            expectedPairId = record.pairId,
            bearerToken = record.bearerToken,
        )

        val statusPair = when (result) {
            is InfoApiResult.Authenticated -> {
                if (result.info.name != record.displayName ||
                    host != record.lastKnownHost ||
                    port != record.lastKnownPort
                ) {
                    val updated = record.copy(
                        displayName = result.info.name,
                        lastKnownHost = host,
                        lastKnownPort = port,
                    )
                    runCatching { trustedPeerStore.upsertPeer(updated) }
                    _trustedRecords.update { list ->
                        list.map { if (it.macId.equals(record.macId, ignoreCase = true)) updated else it }
                    }
                }
                PeerAuthStatus.AUTHENTICATED to null
            }
            is InfoApiResult.Unauthorized -> PeerAuthStatus.AUTH_REJECTED to result.message
            is InfoApiResult.IdentityMismatch -> PeerAuthStatus.CERT_MISMATCH to result.message
            is InfoApiResult.CertificateMismatch -> PeerAuthStatus.CERT_MISMATCH to result.reason
            is InfoApiResult.Unavailable -> PeerAuthStatus.UNAVAILABLE to result.message
        }
        _authStatuses.update { it + (key to statusPair) }
    }

    suspend fun unpairDevice(macId: String): UnpairOutcome {
        val record = _trustedRecords.value.firstOrNull { it.macId.equals(macId, ignoreCase = true) }
            ?: return UnpairOutcome.Removed(false, "Device not found.")

        val discovered = nsdDiscoveryManager.discoveredEndpoints.value
            .firstOrNull { it.macId.equals(macId, ignoreCase = true) }
        val host = discovered?.host ?: record.lastKnownHost
        val port = discovered?.port ?: record.lastKnownPort

        val revokeResult = if (host != null && port != null && LocalNetworkValidator.isValidLocalLiteralIp(host)) {
            apiClient.revokePairing(host, port, record.spkiSha256, record.bearerToken)
        } else {
            RevokeApiResult.OfflineOrFailed("MacBook offline")
        }

        trustedPeerStore.removePeer(record.macId)
        _trustedRecords.update { list -> list.filterNot { it.macId.equals(record.macId, ignoreCase = true) } }
        _authStatuses.update { it - record.macId.lowercase() }
        if (_selectedDeviceId.value == record.macId) {
            _selectedDeviceId.value = _trustedRecords.value.firstOrNull()?.macId
        }

        return when (revokeResult) {
            RevokeApiResult.RemoteRevoked ->
                UnpairOutcome.Removed(true, "Pairing revoked on MacBook and removed locally.")
            RevokeApiResult.UnauthorizedOrAlreadyRevoked ->
                UnpairOutcome.Removed(true, "MacBook had already revoked pairing; removed locally.")
            is RevokeApiResult.OfflineOrFailed ->
                UnpairOutcome.Removed(
                    false,
                    "MacBook is offline (${revokeResult.message}). Credential removed locally; revoke on MacBook if needed.",
                )
        }
    }

    override fun selectDevice(deviceId: String) {
        if (_trustedRecords.value.any { it.macId == deviceId }) {
            _selectedDeviceId.value = deviceId
        }
    }

    override fun renameDevice(deviceId: String, newName: String) {
        val sanitized = newName.trim()
        if (sanitized.isEmpty()) return
        val existing = _trustedRecords.value.firstOrNull { it.macId == deviceId } ?: return
        val updated = existing.copy(displayName = sanitized)
        trustedPeerStore.upsertPeer(updated)
        _trustedRecords.update { list -> list.map { if (it.macId == deviceId) updated else it } }
    }

    override fun setDeviceConnectionState(deviceId: String, state: DeviceConnectionState) {
        // Real connection state is driven by authenticated /v1/info verification
    }

    override fun setDeviceTrustState(deviceId: String, trustState: DeviceTrustState) {
        if (trustState == DeviceTrustState.REVOKED) {
            scope.launch { unpairDevice(deviceId) }
        }
    }

    override fun removeDevice(deviceId: String) {
        scope.launch { unpairDevice(deviceId) }
    }

    override fun getPlaceholderFoldersFor(device: MacDevice?): List<RemoteFolderPlaceholder> = emptyList()

    override fun cycleConnectionState(deviceId: String) {}

    override fun clearAllDevices() {}

    override fun restoreSampleDevices() {}
}
