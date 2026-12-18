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
import com.droidbridge.android.network.EndpointCandidate
import com.droidbridge.android.network.LocalNetworkContext
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.PeerEndpointResolver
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
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.SharingStarted
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.flow.stateIn
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicBoolean

sealed interface QrPairingOutcome {
    data class Paired(val macName: String) : QrPairingOutcome
    data class Failed(val message: String) : QrPairingOutcome
}

sealed interface UnpairOutcome {
    data class Removed(val remoteRevoked: Boolean, val note: String) : UnpairOutcome
}

data class AuthenticatedPeerConnection(
    val macId: String,
    val displayName: String,
    val host: String,
    val port: Int,
    val spkiSha256: String,
    val pairId: String,
    val bearerToken: String,
    val supportsRemoteFs: Boolean = false,
    val supportsTextBridge: Boolean = false,
    val supportsBackgroundV1: Boolean = false,
) {
    override fun toString(): String =
        "AuthenticatedPeerConnection(macId=$macId, displayName=$displayName, host=$host, port=$port, pairId=$pairId, token=[REDACTED])"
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
    private val networkContextProvider: () -> LocalNetworkContext = { LocalNetworkContext() },
    private val onPairRevoked: (pairId: String) -> Unit = {},
) : DeviceRepository {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)
    private val pairingInFlight = AtomicBoolean(false)
    private val retryJobs = ConcurrentHashMap<String, Job>()
    private val verifyingPeers = ConcurrentHashMap.newKeySet<String>()

    private val _trustedRecords = MutableStateFlow<List<TrustedPeerRecord>>(emptyList())
    private val _authStatuses = MutableStateFlow<Map<String, Pair<PeerAuthStatus, String?>>>(emptyMap())
    private val _peerCapabilities = MutableStateFlow<Map<String, Set<String>>>(emptyMap())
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
        _peerCapabilities,
    ) { trusted, discovered, authMap, capMap ->
        val discoveredById = discovered.associateBy { it.macId.lowercase() }
        trusted.map { record ->
            val key = record.macId.lowercase()
            val liveEndpoint = discoveredById[key]
            val authEntry = authMap[key]
            val authStatus = authEntry?.first ?: PeerAuthStatus.TRUSTED_OFFLINE
            val statusMessage = authEntry?.second
            val caps = capMap[key].orEmpty()

            val connectionState = when (authStatus) {
                PeerAuthStatus.AUTHENTICATED -> DeviceConnectionState.CONNECTED
                PeerAuthStatus.PAIRING -> DeviceConnectionState.CONNECTING
                else -> DeviceConnectionState.DISCONNECTED
            }

            val lastSeen = when (authStatus) {
                PeerAuthStatus.AUTHENTICATED -> "Connected"
                PeerAuthStatus.PAIRING -> statusMessage ?: "Connecting…"
                PeerAuthStatus.AUTH_REJECTED -> statusMessage ?: "Authentication rejected"
                PeerAuthStatus.CERT_MISMATCH -> statusMessage ?: "Certificate verification failed"
                PeerAuthStatus.UNAVAILABLE -> statusMessage ?: "Server unavailable"
                PeerAuthStatus.TRUSTED_OFFLINE -> statusMessage ?: "Disconnected"
                PeerAuthStatus.UNPAIRED_DISCOVERED -> "Available nearby"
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
                supportsRemoteFs = "remote_fs_v1" in caps,
                supportsTextBridge = "text_bridge_v1" in caps,
                supportsBackgroundV1 = "background_v1" in caps,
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
            verifyAllTrustedDevices()
        }
        scope.launch {
            nsdDiscoveryManager.discoveredEndpoints.collect { endpoints ->
                val discoveredIds = endpoints.map { it.macId.lowercase() }.toSet()
                val trustedRecords = _trustedRecords.value
                for (record in trustedRecords) {
                    val key = record.macId.lowercase()
                    val matchingEndpoint = endpoints.firstOrNull { it.macId.equals(record.macId, ignoreCase = true) }
                    if (matchingEndpoint != null) {
                        verifyTrustedDevice(record.macId, matchingEndpoint.host to matchingEndpoint.port)
                    } else if (_authStatuses.value[key]?.first == PeerAuthStatus.AUTHENTICATED &&
                        !discoveredIds.contains(key)
                    ) {
                        verifyTrustedDevice(record.macId)
                    }
                }
            }
        }
    }

    @Volatile
    private var isForegroundDiscoveryActive: Boolean = false

    fun startDiscovery() {
        if (isForegroundDiscoveryActive && nsdDiscoveryManager.isDiscovering.value) return
        isForegroundDiscoveryActive = true
        nsdDiscoveryManager.startDiscovery()
        scope.launch {
            verifyAllTrustedDevices()
        }
    }

    fun stopDiscovery() {
        if (!isForegroundDiscoveryActive && !nsdDiscoveryManager.isDiscovering.value) return
        isForegroundDiscoveryActive = false
        retryJobs.values.forEach { it.cancel() }
        retryJobs.clear()
        nsdDiscoveryManager.stopDiscovery()
    }

    private suspend fun verifyAllTrustedDevices() {
        for (record in _trustedRecords.value) {
            verifyTrustedDevice(record.macId)
        }
    }

    fun loadTrustedPeers() {
        try {
            val loaded = trustedPeerStore.loadPeers()
            _trustedRecords.value = loaded
            val savedId = settingsRepository.selectedMacId.value
            val currentId = _selectedDeviceId.value
            val chosen = when {
                currentId != null && loaded.any { it.macId.equals(currentId, ignoreCase = true) } -> currentId
                savedId != null && loaded.any { it.macId.equals(savedId, ignoreCase = true) } ->
                    loaded.first { it.macId.equals(savedId, ignoreCase = true) }.macId
                else -> loaded.firstOrNull()?.macId
            }
            _selectedDeviceId.value = chosen
            settingsRepository.updateSelectedMacId(chosen)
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

            val candidateEndpoints = PeerEndpointResolver.resolvePairingCandidates(
                payload = payload,
                discoveredEndpoints = nsdDiscoveryManager.discoveredEndpoints.value,
                networkContext = networkContextProvider(),
            )

            var workingHost = payload.host
            var workingPort = payload.port
            var lastResult: PairingApiResult = PairingApiResult.PreRequestNetworkFailure("No reachable local endpoint")

            for (candidate in candidateEndpoints) {
                val candidatePayload = payload.copy(host = candidate.host, port = candidate.port)
                val attempt = apiClient.pair(candidatePayload, phoneId, phoneName)
                lastResult = attempt
                val canTryNextPreRequest = attempt is PairingApiResult.PreRequestNetworkFailure ||
                    attempt is PairingApiResult.EndpointFailure
                if (!canTryNextPreRequest) {
                    workingHost = candidate.host
                    workingPort = candidate.port
                    break
                }
            }

            when (val result = lastResult) {
                is PairingApiResult.Success -> {
                    retryJobs.remove(result.response.macId.lowercase())?.cancel()
                    val record = TrustedPeerRecord(
                        macId = result.response.macId,
                        displayName = payload.name,
                        spkiSha256 = payload.spki,
                        pairId = result.response.pairId,
                        bearerToken = result.response.token,
                        lastKnownHost = workingHost,
                        lastKnownPort = workingPort,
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
                    settingsRepository.updateSelectedMacId(record.macId)
                    scope.launch {
                        verifyTrustedDevice(record.macId)
                    }
                    QrPairingOutcome.Paired(record.displayName)
                }
                is PairingApiResult.CertificateMismatch -> {
                    QrPairingOutcome.Failed("Couldn't verify this device. Pair with it again to continue.")
                }
                is PairingApiResult.TlsFailure -> {
                    QrPairingOutcome.Failed("Couldn't establish a secure connection to your Mac.")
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
                is PairingApiResult.PostRequestNetworkFailure -> {
                    QrPairingOutcome.Failed("Pairing request was interrupted. Generate a new code on your Mac and try again.")
                }
                is PairingApiResult.EndpointFailure,
                is PairingApiResult.PreRequestNetworkFailure,
                -> {
                    QrPairingOutcome.Failed("Couldn't reach your Mac over Wi-Fi. Check that both devices are on the same local network.")
                }
            }
        } finally {
            pairingInFlight.set(false)
        }
    }

    private val manualReconnectInFlight = ConcurrentHashMap.newKeySet<String>()

    suspend fun manualReconnect(macId: String) {
        val record = _trustedRecords.value.firstOrNull { it.macId.equals(macId, ignoreCase = true) }
            ?: return
        val key = record.macId.lowercase()
        if (!manualReconnectInFlight.add(key)) return
        try {
            retryJobs.remove(key)?.cancel()
            _authStatuses.update { it + (key to (PeerAuthStatus.PAIRING to "Discovering…")) }
            isForegroundDiscoveryActive = true
            nsdDiscoveryManager.startDiscovery()

            // Allow brief bounded window for NSD to resolve fresh endpoint if not yet discovered
            var waitedMs = 0L
            while (waitedMs < 1_500L &&
                nsdDiscoveryManager.discoveredEndpoints.value.none { it.macId.equals(macId, ignoreCase = true) }
            ) {
                delay(150L)
                waitedMs += 150L
            }

            _authStatuses.update { it + (key to (PeerAuthStatus.PAIRING to "Reconnecting…")) }
            verifyTrustedDeviceInternal(macId, manualOrDiscoveredEndpoint = null, scheduleRetryOnFailure = true)
        } finally {
            manualReconnectInFlight.remove(key)
        }
    }

    suspend fun verifyTrustedDevice(
        macId: String,
        manualOrDiscoveredEndpoint: Pair<String, Int>? = null,
    ) {
        verifyTrustedDeviceInternal(macId, manualOrDiscoveredEndpoint, scheduleRetryOnFailure = true)
    }

    private suspend fun verifyTrustedDeviceInternal(
        macId: String,
        manualOrDiscoveredEndpoint: Pair<String, Int>? = null,
        scheduleRetryOnFailure: Boolean,
    ) {
        val record = _trustedRecords.value.firstOrNull { it.macId.equals(macId, ignoreCase = true) }
            ?: return
        val key = record.macId.lowercase()
        if (!verifyingPeers.add(key)) return
        try {

        val netCtx = networkContextProvider()
        val candidateEndpoints = PeerEndpointResolver.resolveReconnectCandidates(
            macId = record.macId,
            manualEndpoint = manualOrDiscoveredEndpoint?.let { EndpointCandidate(it.first, it.second) },
            discoveredEndpoints = nsdDiscoveryManager.discoveredEndpoints.value,
            lastKnownEndpoint = record.lastKnownHost?.let { h ->
                record.lastKnownPort?.let { p -> EndpointCandidate(h, p) }
            },
            networkContext = netCtx,
        )

        if (candidateEndpoints.isEmpty()) {
            val hasLocalNet = netCtx.socketFactory != null ||
                netCtx.ipv4Subnets.isNotEmpty() ||
                !netCtx.interfaceName.isNullOrBlank()
            val reason = if (!hasLocalNet) "Network unavailable" else "Trusted peer not discovered"
            _authStatuses.update {
                it + (key to (PeerAuthStatus.TRUSTED_OFFLINE to reason))
            }
            if (scheduleRetryOnFailure) {
                scheduleBoundedReconnect(record.macId)
            }
            return
        }

        var workingHost = candidateEndpoints.first().host
        var workingPort = candidateEndpoints.first().port
        var finalResult: InfoApiResult = InfoApiResult.Unavailable("MacBook unreachable")

        for (candidate in candidateEndpoints) {
            val attempt = apiClient.verifyInfo(
                host = candidate.host,
                port = candidate.port,
                expectedMacId = record.macId,
                expectedSpki = record.spkiSha256,
                expectedPairId = record.pairId,
                bearerToken = record.bearerToken,
            )
            finalResult = attempt
            if (attempt !is InfoApiResult.Unavailable) {
                workingHost = candidate.host
                workingPort = candidate.port
                break
            }
        }

        val statusPair = when (val result = finalResult) {
            is InfoApiResult.Authenticated -> {
                retryJobs.remove(key)?.cancel()
                _peerCapabilities.update { it + (key to result.info.capabilities.toSet()) }
                if (result.info.name != record.displayName ||
                    workingHost != record.lastKnownHost ||
                    workingPort != record.lastKnownPort
                ) {
                    val updated = record.copy(
                        displayName = result.info.name,
                        lastKnownHost = workingHost,
                        lastKnownPort = workingPort,
                    )
                    runCatching { trustedPeerStore.upsertPeer(updated) }
                    _trustedRecords.update { list ->
                        list.map { if (it.macId.equals(record.macId, ignoreCase = true)) updated else it }
                    }
                }
                PeerAuthStatus.AUTHENTICATED to null
            }
            is InfoApiResult.Unauthorized -> {
                retryJobs.remove(key)?.cancel()
                PeerAuthStatus.AUTH_REJECTED to result.message
            }
            is InfoApiResult.IdentityMismatch -> {
                retryJobs.remove(key)?.cancel()
                PeerAuthStatus.CERT_MISMATCH to result.message
            }
            is InfoApiResult.CertificateMismatch -> {
                retryJobs.remove(key)?.cancel()
                PeerAuthStatus.CERT_MISMATCH to result.reason
            }
            is InfoApiResult.Unavailable -> {
                if (scheduleRetryOnFailure) {
                    scheduleBoundedReconnect(record.macId)
                }
                PeerAuthStatus.UNAVAILABLE to "Server unavailable"
            }
        }
        _authStatuses.update { it + (key to statusPair) }
        } finally {
            verifyingPeers.remove(key)
        }
    }

    private fun scheduleBoundedReconnect(macId: String) {
        val key = macId.lowercase()
        if (retryJobs[key]?.isActive == true) return
        retryJobs[key] = scope.launch {
            val backoffsMs = longArrayOf(4_000L, 8_000L, 15_000L)
            var attempt = 0
            while (isForegroundDiscoveryActive) {
                val waitMs = if (attempt < backoffsMs.size) backoffsMs[attempt] else 20_000L
                attempt++
                delay(waitMs)
                if (_trustedRecords.value.none { it.macId.equals(macId, ignoreCase = true) }) break
                if (_authStatuses.value[key]?.first == PeerAuthStatus.AUTHENTICATED) break
                verifyTrustedDeviceInternal(macId, scheduleRetryOnFailure = false)
                val status = _authStatuses.value[key]?.first
                if (status != PeerAuthStatus.UNAVAILABLE && status != PeerAuthStatus.TRUSTED_OFFLINE) break
            }
            retryJobs.remove(key)
        }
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
        onPairRevoked(record.pairId)
        _trustedRecords.update { list -> list.filterNot { it.macId.equals(record.macId, ignoreCase = true) } }
        _authStatuses.update { it - record.macId.lowercase() }
        _peerCapabilities.update { it - record.macId.lowercase() }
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

    fun trustedPeerFor(macId: String): TrustedPeerRecord? =
        _trustedRecords.value.firstOrNull { it.macId.equals(macId, ignoreCase = true) }

    fun getAuthenticatedPeers(): List<AuthenticatedPeerConnection> {
        return _trustedRecords.value.mapNotNull { record ->
            val key = record.macId.lowercase()
            if (_authStatuses.value[key]?.first != PeerAuthStatus.AUTHENTICATED) return@mapNotNull null
            val host = record.lastKnownHost ?: return@mapNotNull null
            val port = record.lastKnownPort ?: return@mapNotNull null
            AuthenticatedPeerConnection(
                macId = record.macId,
                displayName = record.displayName,
                host = host,
                port = port,
                spkiSha256 = record.spkiSha256,
                pairId = record.pairId,
                bearerToken = record.bearerToken,
                supportsRemoteFs = "remote_fs_v1" in _peerCapabilities.value[key].orEmpty(),
                supportsTextBridge = "text_bridge_v1" in _peerCapabilities.value[key].orEmpty(),
                supportsBackgroundV1 = "background_v1" in _peerCapabilities.value[key].orEmpty(),
            )
        }
    }

    fun getAuthenticatedPeer(macId: String): AuthenticatedPeerConnection? =
        getAuthenticatedPeers().firstOrNull { it.macId.equals(macId, ignoreCase = true) }

    fun markPeerUnauthorized(macId: String, message: String) {
        _authStatuses.update { it + (macId.lowercase() to (PeerAuthStatus.AUTH_REJECTED to message)) }
        _trustedRecords.value
            .firstOrNull { it.macId.equals(macId, ignoreCase = true) }
            ?.let { onPairRevoked(it.pairId) }
    }

    fun markPeerCertMismatch(macId: String, message: String) {
        _authStatuses.update { it + (macId.lowercase() to (PeerAuthStatus.CERT_MISMATCH to message)) }
    }

    suspend fun reconnectAllTrusted() {
        _trustedRecords.value.forEach { record ->
            verifyTrustedDevice(record.macId)
        }
    }

    fun markPeerUnavailable(macId: String, message: String) {
        _authStatuses.update { it + (macId.lowercase() to (PeerAuthStatus.UNAVAILABLE to message)) }
    }

    override fun selectDevice(deviceId: String) {
        if (_trustedRecords.value.any { it.macId == deviceId }) {
            _selectedDeviceId.value = deviceId
            settingsRepository.updateSelectedMacId(deviceId)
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
