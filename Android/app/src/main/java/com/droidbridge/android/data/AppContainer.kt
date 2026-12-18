package com.droidbridge.android.data

import android.content.Context
import android.content.Intent
import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.share.ParsedShareResult
import com.droidbridge.android.share.ShareIntentParser
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import com.droidbridge.android.data.identity.InstallationIdentityStore
import com.droidbridge.android.data.remotefs.AndroidFolderGrantStore
import com.droidbridge.android.data.remotefs.AndroidRemoteFsRelay
import com.droidbridge.android.data.remotefs.RemoteBrowseRepository
import com.droidbridge.android.data.trust.TrustedPeerStore
import com.droidbridge.android.network.PeerEndpointResolver
import com.droidbridge.android.network.W1DiagnosticLog
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.RemoteFsApiClient
import com.droidbridge.android.network.discovery.NsdDiscoveryManager
import com.droidbridge.android.notifications.TransferNotificationManager
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.launch
import java.io.File

class AppContainer(context: Context) {
    private val appContext = context.applicationContext

    val settingsRepository = SettingsRepository(appContext)
    val installationIdentityStore = InstallationIdentityStore(
        File(appContext.filesDir, "droidbridge_installation_id"),
    )
    val trustedPeerStore = TrustedPeerStore(
        File(appContext.filesDir, "droidbridge_trusted_peers.enc"),
    )
    val transferHistoryStore = TransferHistoryStore(
        File(appContext.filesDir, "droidbridge_transfer_history.json"),
    )
    val nsdDiscoveryManager = NsdDiscoveryManager(appContext)
    val w1DiagnosticLog = W1DiagnosticLog(
        File(appContext.filesDir, "droidbridge_w1_diag.log"),
    )
    val apiClient = DroidBridgeApiClient(
        networkContextProvider = { PeerEndpointResolver.captureLocalNetworkContext(appContext) },
        diagnosticLog = w1DiagnosticLog,
    )

    val androidFolderGrantStore = AndroidFolderGrantStore(
        file = File(appContext.filesDir, "droidbridge_folder_grants.json"),
        contentResolver = appContext.contentResolver,
    )

    private val pairRevokedLock = Any()
    private var relayRef: AndroidRemoteFsRelay? = null
    private var textRepoRef: com.droidbridge.android.data.textbridge.TextBridgeRepository? = null
    private var coordinatorRef: WifiTransferCoordinator? = null

    val wifiDeviceRepository = WifiDeviceRepository(
        trustedPeerStore = trustedPeerStore,
        identityStore = installationIdentityStore,
        nsdDiscoveryManager = nsdDiscoveryManager,
        apiClient = apiClient,
        settingsRepository = settingsRepository,
        networkContextProvider = { PeerEndpointResolver.captureLocalNetworkContext(appContext) },
        onPairRevoked = { pairId ->
            synchronized(pairRevokedLock) {
                androidFolderGrantStore.revokeAllForPair(pairId)
            }
            relayRef?.cancelOperationsForPair(pairId)
            textRepoRef?.clearForPair(pairId)
            coordinatorRef?.clearOffersForPair(pairId)
        },
    )

    val localTransferRepository = LocalTransferRepository(transferHistoryStore)
    val sharedStreamBudget = SharedStreamBudget()

    val remoteFsApiClient = RemoteFsApiClient(apiClient)
    val androidRemoteFsRelay = AndroidRemoteFsRelay(
        context = appContext,
        grantStore = androidFolderGrantStore,
        remoteFsApiClient = remoteFsApiClient,
        stagingDir = File(appContext.cacheDir, "w2_transfer_staging/relay"),
        sharedStreamBudget = sharedStreamBudget,
    ).also { relayRef = it }

    val textBridgeApiClient = com.droidbridge.android.network.api.TextBridgeApiClient(apiClient)
    val textBridgeRepository = com.droidbridge.android.data.textbridge.TextBridgeRepository(
        textBridgeApiClient,
    ).also { textRepoRef = it }

    val wifiTransferCoordinator = WifiTransferCoordinator(
        context = appContext,
        wifiDeviceRepository = wifiDeviceRepository,
        localTransferRepository = localTransferRepository,
        apiClient = apiClient,
        diagnosticLog = w1DiagnosticLog,
        remoteFsRelay = androidRemoteFsRelay,
        textBridgeRepository = textBridgeRepository,
        sharedStreamBudget = sharedStreamBudget,
    ).also { coordinatorRef = it }

    val remoteBrowseRepository = RemoteBrowseRepository(
        context = appContext,
        wifiDeviceRepository = wifiDeviceRepository,
        localTransferRepository = localTransferRepository,
        remoteFsApiClient = remoteFsApiClient,
        stagingRoot = File(appContext.cacheDir, "w2_transfer_staging"),
        sharedStreamBudget = sharedStreamBudget,
    )

    val deviceRepository: DeviceRepository = wifiDeviceRepository
    val transferRepository: TransferRepository = localTransferRepository
    val transferNotificationManager = TransferNotificationManager(appContext)
    val connectionSupervisor = com.droidbridge.android.lifecycle.ConnectionSupervisor(
        context = appContext,
        settingsRepository = settingsRepository,
        wifiDeviceRepository = wifiDeviceRepository,
        wifiTransferCoordinator = wifiTransferCoordinator,
        apiClient = apiClient,
    )
    @Volatile
    var isAppInForeground: Boolean = false

    private val _isTextBridgeVisible = MutableStateFlow(false)
    private val _visibleTextBridgePairId = MutableStateFlow<String?>(null)

    fun setTextBridgeVisible(visible: Boolean) {
        _isTextBridgeVisible.value = visible
        if (!visible) {
            _visibleTextBridgePairId.value = null
        }
    }

    fun setVisibleTextBridgePairId(pairId: String?) {
        _visibleTextBridgePairId.value = pairId
    }

    private val containerScope = CoroutineScope(SupervisorJob() + Dispatchers.Main.immediate)

    init {
        containerScope.launch {
            wifiTransferCoordinator.pendingOffers.collect { offers ->
                transferNotificationManager.syncPendingOffers(offers)
            }
        }
        containerScope.launch {
            localTransferRepository.activeTransfers.collect { transfers ->
                transferNotificationManager.syncActiveTransfers(transfers)
            }
        }
        containerScope.launch {
            kotlinx.coroutines.flow.combine(
                textBridgeRepository.receivedMessages,
                _isTextBridgeVisible,
                _visibleTextBridgePairId,
                connectionSupervisor.isForegroundActive,
            ) { messages, visible, visiblePairId, foreground ->
                val effectivePairId = if (visible && foreground) visiblePairId else null
                messages to effectivePairId
            }.collect { (messages, effectivePairId) ->
                transferNotificationManager.syncReceivedTexts(messages, effectivePairId)
            }
        }
    }

    private val _pendingShareBatch = MutableStateFlow<ParsedShareResult?>(null)
    val pendingShareBatch: StateFlow<ParsedShareResult?> = _pendingShareBatch.asStateFlow()

    private val _pendingSharedText = MutableStateFlow<String?>(null)
    val pendingSharedText: StateFlow<String?> = _pendingSharedText.asStateFlow()

    private val _pendingOpenTextBridge = MutableStateFlow(false)
    val pendingOpenTextBridge: StateFlow<Boolean> = _pendingOpenTextBridge.asStateFlow()

    fun handleShareIntent(intent: Intent?) {
        if (intent?.getBooleanExtra(TransferNotificationManager.EXTRA_OPEN_TEXT_BRIDGE, false) == true) {
            _pendingOpenTextBridge.value = true
            return
        }
        val action = intent?.action ?: return
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) return
        val parsed = ShareIntentParser.parseIncomingIntent(intent, appContext.contentResolver)
        if (parsed.items.isNotEmpty() || parsed.rejectedCount > 0) {
            _pendingShareBatch.value = parsed
            return
        }
        val sharedText = ShareIntentParser.parseIncomingTextIntent(intent)
        if (sharedText != null) {
            _pendingSharedText.value = sharedText
        }
    }

    fun consumePendingShareBatch(): ParsedShareResult? {
        val current = _pendingShareBatch.value
        _pendingShareBatch.value = null
        return current
    }

    fun consumePendingSharedText(): String? {
        val current = _pendingSharedText.value
        _pendingSharedText.value = null
        return current
    }

    fun consumePendingOpenTextBridge(): Boolean {
        val current = _pendingOpenTextBridge.value
        _pendingOpenTextBridge.value = false
        return current
    }
}
