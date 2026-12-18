package com.droidbridge.android.lifecycle

import android.content.Context
import android.content.Intent
import android.net.ConnectivityManager
import android.net.Network
import android.net.NetworkCapabilities
import android.net.NetworkRequest
import androidx.core.content.ContextCompat
import com.droidbridge.android.data.AuthenticatedPeerConnection
import com.droidbridge.android.data.SettingsRepository
import com.droidbridge.android.data.WifiDeviceRepository
import com.droidbridge.android.data.WifiTransferCoordinator
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.BackgroundHeartbeatRequestDto
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.combine
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import kotlin.math.min
import kotlin.random.Random

enum class BackgroundLeaseState {
    CONNECTED,
    RECONNECTING,
    OFFLINE,
    UNAVAILABLE,
}

data class PeerHeartbeatSession(
    val sessionId: String,
    var nextSequence: Long = 1L,
    var lastAcceptedEpochMs: Long = 0L,
    var leaseSeconds: Int = 45,
    var state: BackgroundLeaseState = BackgroundLeaseState.OFFLINE,
)

/**
 * Single application-scoped owner for Wi-Fi discovery, foreground/background polling,
 * connectivity callbacks, reconnect backoff, and background_v1 heartbeats.
 */
class ConnectionSupervisor(
    private val context: Context,
    private val settingsRepository: SettingsRepository,
    private val wifiDeviceRepository: WifiDeviceRepository,
    private val wifiTransferCoordinator: WifiTransferCoordinator,
    private val apiClient: DroidBridgeApiClient,
) {
    private val appContext = context.applicationContext
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    private val _isForegroundActive = MutableStateFlow(false)
    val isForegroundActive: StateFlow<Boolean> = _isForegroundActive.asStateFlow()

    private val _isBackgroundServiceRunning = MutableStateFlow(false)
    val isBackgroundServiceRunning: StateFlow<Boolean> = _isBackgroundServiceRunning.asStateFlow()

    private val _isLocalNetworkAvailable = MutableStateFlow(true)
    val isLocalNetworkAvailable: StateFlow<Boolean> = _isLocalNetworkAvailable.asStateFlow()

    private val _peerLeaseStates = MutableStateFlow<Map<String, BackgroundLeaseState>>(emptyMap())
    val peerLeaseStates: StateFlow<Map<String, BackgroundLeaseState>> = _peerLeaseStates.asStateFlow()

    private val _connectionSummary = MutableStateFlow("Waiting for connection")
    val connectionSummary: StateFlow<String> = _connectionSummary.asStateFlow()

    private val sessions = ConcurrentHashMap<String, PeerHeartbeatSession>()
    private val pairHeartbeatLocks = ConcurrentHashMap<String, Mutex>()
    private val peerHeartbeatJobs = ConcurrentHashMap<String, Job>()
    private val lastHeartbeatReverifyMs = ConcurrentHashMap<String, Long>()
    private val localNetworks = ConcurrentHashMap.newKeySet<Network>()
    @Volatile
    private var isConnectivityRunning = false
    private var reconnectBackoffJob: Job? = null
    private var networkCallbackRegistered = false

    init {
        registerNetworkCallback()
        scope.launch {
            combine(
                _isForegroundActive,
                settingsRepository.backgroundAvailabilityEnabled,
                _isBackgroundServiceRunning,
                _isLocalNetworkAvailable,
            ) { fg, bg, svc, net ->
                Quad(fg, bg, svc, net)
            }.collect { (fg, bg, svc, net) ->
                reconcileConnectivity(fg, bg, svc, net)
            }
        }
        scope.launch {
            combine(
                _isForegroundActive,
                settingsRepository.backgroundAvailabilityEnabled,
                _isLocalNetworkAvailable,
                wifiDeviceRepository.devices,
            ) { fg, bg, net, devices ->
                Quad(fg, bg, net, devices)
            }.collect { (fg, bg, net, devices) ->
                val connectedMac = devices.firstOrNull {
                    it.connectionState == com.droidbridge.android.model.DeviceConnectionState.CONNECTED
                }
                _connectionSummary.value = when {
                    !net -> "Waiting for Wi-Fi network"
                    connectedMac != null -> "Connected to ${connectedMac.name}"
                    devices.isEmpty() -> "No paired Mac"
                    fg || bg -> "Looking for paired Mac…"
                    else -> "Background availability off"
                }
                if (connectedMac != null && isConnectivityRunning) {
                    reconcilePeerHeartbeatLoops()
                    triggerImmediateHeartbeatForNewPeers()
                }
            }
        }
    }

    fun onForegroundChanged(inForeground: Boolean) {
        _isForegroundActive.value = inForeground
        val bg = settingsRepository.backgroundAvailabilityEnabled.value
        if (inForeground && bg && !_isBackgroundServiceRunning.value) {
            if (ReceivingLifecycleReadiness.inspectReadiness(appContext).hasNotificationPermission) {
                enableBackgroundAvailability()
            } else {
                settingsRepository.updateBackgroundAvailabilityEnabled(false)
            }
        }
        reconcileConnectivity(
            foreground = inForeground,
            backgroundEnabled = settingsRepository.backgroundAvailabilityEnabled.value,
            serviceRunning = _isBackgroundServiceRunning.value,
            networkAvailable = _isLocalNetworkAvailable.value,
        )
    }

    /**
     * Explicit user activation from visible Activity (Settings toggle) or
     * legitimate foreground recovery after app update when previously enabled.
     */
    fun enableBackgroundAvailability() {
        if (!ReceivingLifecycleReadiness.inspectReadiness(appContext).hasNotificationPermission) {
            settingsRepository.updateBackgroundAvailabilityEnabled(false)
            return
        }
        settingsRepository.updateBackgroundAvailabilityEnabled(true)
        if (!_isBackgroundServiceRunning.value) {
            val intent = Intent(appContext, DroidBridgeConnectionService::class.java).apply {
                action = DroidBridgeConnectionService.ACTION_START
            }
            runCatching {
                ContextCompat.startForegroundService(appContext, intent)
            }
        }
        reconcileConnectivity(
            foreground = _isForegroundActive.value,
            backgroundEnabled = true,
            serviceRunning = _isBackgroundServiceRunning.value,
            networkAvailable = _isLocalNetworkAvailable.value,
        )
        scope.launch {
            wifiDeviceRepository.reconnectAllTrusted()
        }
    }

    internal fun onServiceForegroundPromoted() {
        _isBackgroundServiceRunning.value = true
        reconcileConnectivity(
            foreground = _isForegroundActive.value,
            backgroundEnabled = settingsRepository.backgroundAvailabilityEnabled.value,
            serviceRunning = true,
            networkAvailable = _isLocalNetworkAvailable.value,
        )
    }

    /**
     * Explicit Stop from Settings or ongoing notification action.
     * Sends best-effort "unavailable" heartbeat before stopping background polling.
     */
    fun stopBackgroundAvailability() {
        settingsRepository.updateBackgroundAvailabilityEnabled(false)
        _isBackgroundServiceRunning.value = false
        val activePeers = wifiDeviceRepository.getAuthenticatedPeers().filter { it.supportsBackgroundV1 }
        scope.launch {
            activePeers.forEach { peer ->
                sendSingleHeartbeat(peer, mode = "unavailable", receivingEnabled = false)
            }
            sessions.clear()
            _peerLeaseStates.value = emptyMap()
            appContext.stopService(Intent(appContext, DroidBridgeConnectionService::class.java))
            reconcileConnectivity(
                foreground = _isForegroundActive.value,
                backgroundEnabled = false,
                serviceRunning = false,
                networkAvailable = _isLocalNetworkAvailable.value,
            )
        }
    }

    internal fun onServiceDestroyed() {
        _isBackgroundServiceRunning.value = false
        reconcileConnectivity(
            foreground = _isForegroundActive.value,
            backgroundEnabled = settingsRepository.backgroundAvailabilityEnabled.value,
            serviceRunning = false,
            networkAvailable = _isLocalNetworkAvailable.value,
        )
    }

    private fun reconcileConnectivity(
        foreground: Boolean,
        backgroundEnabled: Boolean,
        serviceRunning: Boolean,
        networkAvailable: Boolean,
    ) {
        val shouldRun = computeShouldRunConnectivity(foreground, backgroundEnabled, serviceRunning, networkAvailable)
        if (!shouldRun) {
            isConnectivityRunning = false
            peerHeartbeatJobs.values.forEach { it.cancel() }
            peerHeartbeatJobs.clear()
            reconnectBackoffJob?.cancel()
            reconnectBackoffJob = null
            wifiTransferCoordinator.stopPolling()
            wifiDeviceRepository.stopDiscovery()
            return
        }

        val hasPendingWork = wifiTransferCoordinator.pendingOffers.value.isNotEmpty()
        val pollIntervalMs = if (foreground || hasPendingWork) 2_000L else 5_000L

        if (!isConnectivityRunning) {
            isConnectivityRunning = true
            wifiDeviceRepository.startDiscovery()
        }
        wifiTransferCoordinator.startPolling(pollIntervalMs)
        reconcilePeerHeartbeatLoops()
        triggerImmediateHeartbeatForNewPeers()
    }

    private fun triggerImmediateHeartbeatForNewPeers() {
        val peers = wifiDeviceRepository.getAuthenticatedPeers()
            .filter { it.supportsBackgroundV1 }
        val mode = if (_isForegroundActive.value) "foreground" else "background"
        for (peer in peers) {
            val key = peer.pairId.lowercase()
            val existing = sessions[key]
            if (existing == null || existing.state != BackgroundLeaseState.CONNECTED) {
                scope.launch {
                    sendSingleHeartbeat(peer, mode = mode, receivingEnabled = true)
                    refreshLeaseStates()
                }
            }
        }
    }

    private fun reconcilePeerHeartbeatLoops() {
        val peers = wifiDeviceRepository.getAuthenticatedPeers()
            .filter { it.supportsBackgroundV1 }
        val activeKeys = peers.map { it.pairId.lowercase() }.toSet()
        peerHeartbeatJobs.keys.filter { it !in activeKeys }.forEach { staleKey ->
            peerHeartbeatJobs.remove(staleKey)?.cancel()
        }
        for (peer in peers) {
            val key = peer.pairId.lowercase()
            if (peerHeartbeatJobs[key]?.isActive != true) {
                peerHeartbeatJobs[key] = scope.launch {
                    while (isActive) {
                        val currentPeer = wifiDeviceRepository.getAuthenticatedPeers()
                            .firstOrNull { it.pairId.equals(key, ignoreCase = true) && it.supportsBackgroundV1 }
                            ?: break
                        val mode = if (_isForegroundActive.value) "foreground" else "background"
                        sendSingleHeartbeat(currentPeer, mode = mode, receivingEnabled = true)
                        refreshLeaseStates()
                        delay(HEARTBEAT_INTERVAL_MS)
                    }
                    peerHeartbeatJobs.remove(key)
                }
            }
        }
    }

    internal suspend fun sendSingleHeartbeat(
        peer: AuthenticatedPeerConnection,
        mode: String,
        receivingEnabled: Boolean,
    ) {
        val key = peer.pairId.lowercase()
        val mutex = pairHeartbeatLocks.getOrPut(key) { Mutex() }
        mutex.withLock {
            val session = sessions.getOrPut(key) {
                PeerHeartbeatSession(sessionId = UUID.randomUUID().toString())
            }
            val seq = session.nextSequence
            val request = BackgroundHeartbeatRequestDto(
                v = 1,
                sessionId = session.sessionId,
                sequence = seq,
                mode = mode,
                receivingEnabled = receivingEnabled,
                notificationsEnabled = ReceivingLifecycleReadiness.inspectReadiness(appContext).hasNotificationPermission,
            )
            when (
                val result = apiClient.sendBackgroundHeartbeat(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    request = request,
                )
            ) {
                is W2ApiResult.Success -> {
                    session.nextSequence = seq + 1L
                    session.lastAcceptedEpochMs = System.currentTimeMillis()
                    session.leaseSeconds = result.data.leaseSeconds
                    session.state = if (mode == "unavailable" || !receivingEnabled) {
                        BackgroundLeaseState.UNAVAILABLE
                    } else {
                        BackgroundLeaseState.CONNECTED
                    }
                    if (receivingEnabled &&
                        (result.data.pendingFileOffers > 0 || result.data.pendingTextMessages > 0)
                    ) {
                        wifiTransferCoordinator.pollNow(
                            offers = result.data.pendingFileOffers > 0,
                            text = result.data.pendingTextMessages > 0,
                        )
                    }
                }
                is W2ApiResult.Unauthorized -> {
                    sessions.remove(key)
                    wifiDeviceRepository.markPeerUnauthorized(peer.macId, result.message)
                    session.state = BackgroundLeaseState.UNAVAILABLE
                }
                is W2ApiResult.HttpError -> {
                    if (result.httpCode == 403) {
                        sessions.remove(key)
                        wifiDeviceRepository.markPeerUnauthorized(peer.macId, result.message)
                    } else if (result.httpCode == 409) {
                        // Retired or conflicting session (e.g. Mac server restarted) -> rotate sessionId
                        sessions[key] = PeerHeartbeatSession(sessionId = UUID.randomUUID().toString())
                    } else {
                        scheduleHeartbeatRecovery(peer.macId)
                    }
                }
                else -> scheduleHeartbeatRecovery(peer.macId)
            }
        }
    }

    private fun scheduleHeartbeatRecovery(macId: String) {
        val key = macId.lowercase()
        val now = System.currentTimeMillis()
        val prev = lastHeartbeatReverifyMs[key] ?: 0L
        if (now - prev >= 5_000L) {
            lastHeartbeatReverifyMs[key] = now
            scope.launch {
                wifiDeviceRepository.verifyTrustedDevice(macId)
            }
        }
    }

    internal fun refreshLeaseStates(nowEpochMs: Long = System.currentTimeMillis()) {
        val updated = HashMap<String, BackgroundLeaseState>()
        sessions.forEach { (pairId, session) ->
            val state = computeLeaseState(
                lastAcceptedEpochMs = session.lastAcceptedEpochMs,
                nowEpochMs = nowEpochMs,
                explicitUnavailable = session.state == BackgroundLeaseState.UNAVAILABLE,
            )
            session.state = state
            updated[pairId] = state
        }
        _peerLeaseStates.value = updated
    }

    private fun hasAnyLocalInterface(): Boolean {
        val ctx = com.droidbridge.android.network.PeerEndpointResolver.captureLocalNetworkContext(appContext)
        return ctx.socketFactory != null ||
            ctx.ipv4Subnets.isNotEmpty() ||
            !ctx.interfaceName.isNullOrBlank()
    }

    private fun updateLocalNetworkAvailability() {
        _isLocalNetworkAvailable.value = localNetworks.isNotEmpty() || hasAnyLocalInterface()
    }

    private fun registerNetworkCallback() {
        if (networkCallbackRegistered) return
        val cm = appContext.getSystemService(ConnectivityManager::class.java)
        if (cm == null) {
            _isLocalNetworkAvailable.value = hasAnyLocalInterface()
            return
        }
        @Suppress("DEPRECATION")
        cm.allNetworks.forEach { network ->
            val caps = cm.getNetworkCapabilities(network)
            if (caps?.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) == true ||
                caps?.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET) == true
            ) {
                localNetworks.add(network)
            }
        }
        updateLocalNetworkAvailability()

        val request = NetworkRequest.Builder()
            .addTransportType(NetworkCapabilities.TRANSPORT_WIFI)
            .addTransportType(NetworkCapabilities.TRANSPORT_ETHERNET)
            .build()
        runCatching {
            cm.registerNetworkCallback(
                request,
                object : ConnectivityManager.NetworkCallback() {
                    override fun onAvailable(network: Network) {
                        localNetworks.add(network)
                        scope.launch {
                            updateLocalNetworkAvailability()
                            triggerBoundedReconnect()
                        }
                    }

                    override fun onCapabilitiesChanged(network: Network, caps: NetworkCapabilities) {
                        if (caps.hasTransport(NetworkCapabilities.TRANSPORT_WIFI) ||
                            caps.hasTransport(NetworkCapabilities.TRANSPORT_ETHERNET)
                        ) {
                            localNetworks.add(network)
                        }
                        scope.launch { updateLocalNetworkAvailability() }
                    }

                    override fun onLost(network: Network) {
                        localNetworks.remove(network)
                        scope.launch { updateLocalNetworkAvailability() }
                    }
                },
            )
            networkCallbackRegistered = true
        }
    }

    private fun triggerBoundedReconnect() {
        if (reconnectBackoffJob?.isActive == true) return
        reconnectBackoffJob = scope.launch {
            val delaysMs = listOf(1_000L, 2_000L, 4_000L, 8_000L, 16_000L, 30_000L)
            for (baseDelay in delaysMs) {
                if (!isActive || !_isLocalNetworkAvailable.value) break
                if (!_isForegroundActive.value &&
                    !(settingsRepository.backgroundAvailabilityEnabled.value && _isBackgroundServiceRunning.value)
                ) break
                wifiDeviceRepository.reconnectAllTrusted()
                val jitter = Random.nextLong(0L, 500L)
                delay(min(30_000L, baseDelay + jitter))
                val hasConnected = wifiDeviceRepository.getAuthenticatedPeers().isNotEmpty()
                if (hasConnected) break
            }
        }
    }

    private data class Quad<A, B, C, D>(val first: A, val second: B, val third: C, val fourth: D)

    companion object {
        const val HEARTBEAT_INTERVAL_MS = 15_000L
        const val LEASE_CONNECTED_MS = 45_000L
        const val LEASE_OFFLINE_MS = 90_000L

        fun computeShouldRunConnectivity(
            foreground: Boolean,
            backgroundEnabled: Boolean,
            serviceRunning: Boolean,
            networkAvailable: Boolean,
        ): Boolean = foreground || (backgroundEnabled && serviceRunning && networkAvailable)

        fun computeLeaseState(
            lastAcceptedEpochMs: Long,
            nowEpochMs: Long,
            explicitUnavailable: Boolean = false,
        ): BackgroundLeaseState {
            if (explicitUnavailable) return BackgroundLeaseState.UNAVAILABLE
            if (lastAcceptedEpochMs <= 0L) return BackgroundLeaseState.OFFLINE
            val elapsed = (nowEpochMs - lastAcceptedEpochMs).coerceAtLeast(0L)
            return when {
                elapsed <= LEASE_CONNECTED_MS -> BackgroundLeaseState.CONNECTED
                elapsed <= LEASE_OFFLINE_MS -> BackgroundLeaseState.RECONNECTING
                else -> BackgroundLeaseState.OFFLINE
            }
        }
    }
}
