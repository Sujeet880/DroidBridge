package com.droidbridge.android.data

import android.content.Context
import android.net.Uri
import android.os.Build
import com.droidbridge.android.data.remotefs.AndroidRemoteFsRelay
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.network.W1DiagnosticLog
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.TransferFileDto
import com.droidbridge.android.network.protocol.TransferManifestDto
import com.droidbridge.android.network.protocol.TransferStatusDto
import com.droidbridge.android.transfer.DestinationPublisher
import com.droidbridge.android.transfer.DirectoryDestinationPublisher
import com.droidbridge.android.transfer.LocalFilePreparer
import com.droidbridge.android.transfer.MediaStoreDownloadsPublisher
import com.droidbridge.android.transfer.PreparedLocalFile
import com.droidbridge.android.transfer.ReceivingStorageManager
import com.droidbridge.android.transfer.SafTreeDestinationPublisher
import com.droidbridge.android.ui.screens.IncomingFileSummary
import com.droidbridge.android.ui.screens.IncomingTransferOfferUi
import com.droidbridge.android.ui.screens.ReceivingDestinationMode
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import java.io.File
import java.util.UUID
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicReference

data class IncomingWifiOffer(
    val offerKey: String,
    val macId: String,
    val pairId: String,
    val senderName: String,
    val status: TransferStatusDto,
) {
    fun toUi(): IncomingTransferOfferUi = IncomingTransferOfferUi(
        transferId = status.manifest.transferId,
        senderName = senderName,
        files = status.manifest.files.map { file ->
            IncomingFileSummary(
                name = file.path.joinToString("/"),
                sizeBytes = file.sizeBytes,
            )
        },
    )
}

/**
 * Coordinates live Protocol v1.0 W2 bidirectional Wi-Fi transfers:
 * - Polls GET /v1/offers every 2 seconds while foregrounded for connected trusted Macs
 * - Handles Mac-to-Android accept/reject, GET streaming, SHA-256 verification, /receipt, and /complete
 * - Handles Android-to-Mac manifest precomputation, POST /v1/transfers, approval polling, PUT streaming, and /complete
 */
class WifiTransferCoordinator(
    context: Context,
    private val wifiDeviceRepository: WifiDeviceRepository,
    private val localTransferRepository: LocalTransferRepository,
    private val apiClient: DroidBridgeApiClient,
    private val diagnosticLog: W1DiagnosticLog = W1DiagnosticLog(),
    private val remoteFsRelay: AndroidRemoteFsRelay? = null,
    private val textBridgeRepository: com.droidbridge.android.data.textbridge.TextBridgeRepository? = null,
    private val sharedStreamBudget: SharedStreamBudget = SharedStreamBudget(),
    private val scope: CoroutineScope = CoroutineScope(SupervisorJob() + Dispatchers.IO),
) {
    private val appContext = context.applicationContext
    private val stagingRoot = File(appContext.cacheDir, "w2_transfer_staging").apply { mkdirs() }
    private val localFilePreparer = LocalFilePreparer(appContext.contentResolver, File(stagingRoot, "outgoing").apply { mkdirs() })
    private val receivingStagingDir = File(stagingRoot, "incoming").apply { mkdirs() }

    private val _pendingOffers = MutableStateFlow<List<IncomingWifiOffer>>(emptyList())
    val pendingOffers: StateFlow<List<IncomingWifiOffer>> = _pendingOffers.asStateFlow()

    private val _offerErrorMessage = MutableStateFlow<String?>(null)
    val offerErrorMessage: StateFlow<String?> = _offerErrorMessage.asStateFlow()

    fun clearOfferError() {
        _offerErrorMessage.value = null
    }

    private val handledOfferKeys = ConcurrentHashMap.newKeySet<String>()
    private val lastReverifyMs = ConcurrentHashMap<String, Long>()
    private val syncedRelayPeers = ConcurrentHashMap.newKeySet<String>()
    private val grantSyncMutex = Mutex()
    private val perPeerTextJobs = ConcurrentHashMap<String, Job>()
    private val immediatePollJobs = ConcurrentHashMap.newKeySet<Job>()
    private var pollingJob: Job? = null
    private var relayPollingJob: Job? = null
    private var textPollingJob: Job? = null

    private val startupCleanupJob: Job = scope.launch {
        ReceivingStorageManager(
            receivingStagingDir,
            DirectoryDestinationPublisher(receivingStagingDir),
        ).cleanupAbandonedStagingFiles()
    }

    @Volatile
    private var currentPollIntervalMs: Long = OFFER_POLL_INTERVAL_MS

    fun startForegroundPolling() {
        startPolling(OFFER_POLL_INTERVAL_MS)
    }

    fun startPolling(pollIntervalMs: Long = OFFER_POLL_INTERVAL_MS) {
        currentPollIntervalMs = pollIntervalMs.coerceIn(1_500L, 5_000L)
        if (pollingJob?.isActive != true) {
            pollingJob = scope.launch {
                while (isActive) {
                    pollOffersOnce()
                    delay(currentPollIntervalMs)
                }
            }
        }
        if (remoteFsRelay != null && relayPollingJob?.isActive != true) {
            relayPollingJob = scope.launch {
                while (isActive) {
                    val peers = wifiDeviceRepository.getAuthenticatedPeers()
                        .filter { it.supportsRemoteFs }
                    val activeEndpointKeys = peers.map { endpointSyncKey(it) }.toSet()
                    syncedRelayPeers.retainAll(activeEndpointKeys)
                    for (peer in peers) {
                        val endpointKey = endpointSyncKey(peer)
                        if (endpointKey !in syncedRelayPeers) {
                            grantSyncMutex.withLock {
                                if (endpointKey !in syncedRelayPeers) {
                                    if (remoteFsRelay.syncGrantsForPeer(peer)) {
                                        syncedRelayPeers.add(endpointKey)
                                    }
                                }
                            }
                        }
                        val pollOk = remoteFsRelay.pollAndHandleOnce(peer, waitMs = 2_000L)
                        if (!pollOk) {
                            syncedRelayPeers.remove(endpointKey)
                        }
                    }
                    delay(if (peers.isEmpty()) currentPollIntervalMs else 500L)
                }
            }
        }
        if (textBridgeRepository != null && textPollingJob?.isActive != true) {
            textPollingJob = scope.launch {
                while (isActive) {
                    val peers = wifiDeviceRepository.getAuthenticatedPeers()
                        .filter { it.supportsTextBridge }
                    val activeKeys = peers.map { it.pairId.lowercase() }.toSet()
                    perPeerTextJobs.keys.filter { it !in activeKeys }.forEach { staleKey ->
                        perPeerTextJobs.remove(staleKey)?.cancel()
                    }
                    for (peer in peers) {
                        val key = peer.pairId.lowercase()
                        if (perPeerTextJobs[key]?.isActive != true) {
                            perPeerTextJobs[key] = scope.launch {
                                while (isActive) {
                                    val currentPeer = wifiDeviceRepository.getAuthenticatedPeers()
                                        .firstOrNull { it.pairId.equals(key, ignoreCase = true) && it.supportsTextBridge }
                                        ?: break
                                    textBridgeRepository.pollInboxForPeer(currentPeer)
                                    delay(currentPollIntervalMs)
                                }
                                perPeerTextJobs.remove(key)
                            }
                        }
                    }
                    delay(currentPollIntervalMs)
                }
            }
        }
    }

    fun clearOffersForPair(pairId: String) {
        _pendingOffers.update { list -> list.filterNot { it.pairId.equals(pairId, ignoreCase = true) } }
    }

    fun pollNow(offers: Boolean = true, text: Boolean = true) {
        if (offers) {
            val job = scope.launch { pollOffersOnce() }
            trackImmediatePollJob(job)
        }
        if (text && textBridgeRepository != null) {
            val peers = wifiDeviceRepository.getAuthenticatedPeers()
                .filter { it.supportsTextBridge }
            for (peer in peers) {
                val job = scope.launch { textBridgeRepository.pollInboxForPeer(peer) }
                trackImmediatePollJob(job)
            }
        }
    }

    private fun trackImmediatePollJob(job: Job) {
        immediatePollJobs.add(job)
        job.invokeOnCompletion { immediatePollJobs.remove(job) }
    }

    internal fun activeImmediatePollJobCountForTest(): Int =
        immediatePollJobs.count { it.isActive }

    fun syncRemoteGrantsNow(pairId: String) {
        val relay = remoteFsRelay ?: return
        val prefix = "${pairId.lowercase()}@"
        syncedRelayPeers.removeAll { it.startsWith(prefix) }
        scope.launch {
            grantSyncMutex.withLock {
                val peer = wifiDeviceRepository.getAuthenticatedPeers()
                    .firstOrNull { it.pairId.equals(pairId, ignoreCase = true) && it.supportsRemoteFs }
                if (peer != null) {
                    if (relay.syncGrantsForPeer(peer)) {
                        syncedRelayPeers.add(endpointSyncKey(peer))
                    }
                } else {
                    val macId = wifiDeviceRepository.devices.value.firstOrNull { dev ->
                        wifiDeviceRepository.trustedPeerFor(dev.id)?.pairId.equals(pairId, ignoreCase = true)
                    }?.id
                    if (macId != null) {
                        wifiDeviceRepository.verifyTrustedDevice(macId)
                    }
                }
            }
        }
    }

    private fun endpointSyncKey(peer: AuthenticatedPeerConnection): String =
        "${peer.pairId.lowercase()}@${peer.host}:${peer.port}"

    fun stopForegroundPolling() {
        stopPolling()
    }

    fun stopPolling() {
        pollingJob?.cancel()
        pollingJob = null
        relayPollingJob?.cancel()
        relayPollingJob = null
        textPollingJob?.cancel()
        textPollingJob = null
        perPeerTextJobs.values.forEach { it.cancel() }
        perPeerTextJobs.clear()
        immediatePollJobs.toList().forEach { it.cancel() }
        immediatePollJobs.clear()
        syncedRelayPeers.clear()
    }

    internal suspend fun pollOffersOnce() {
        val peers = wifiDeviceRepository.getAuthenticatedPeers()
        if (peers.isEmpty()) {
            if (_pendingOffers.value.isNotEmpty()) {
                _pendingOffers.value = emptyList()
            }
            return
        }

        val discoveredOffers = mutableListOf<IncomingWifiOffer>()
        val activePeerIds = peers.map { it.macId.lowercase() }.toSet()

        for (peer in peers) {
            when (val res = apiClient.getOffers(peer.host, peer.port, peer.spkiSha256, peer.bearerToken)) {
                is W2ApiResult.Success -> {
                    for (offer in res.data.offers) {
                        if (offer.manifest.direction != "mac_to_phone") continue
                        if (offer.state != "pending") continue
                        val key = offerKey(peer.pairId, offer.manifest.transferId)
                        if (handledOfferKeys.contains(key)) continue
                        discoveredOffers.add(
                            IncomingWifiOffer(
                                offerKey = key,
                                macId = peer.macId,
                                pairId = peer.pairId,
                                senderName = peer.displayName,
                                status = offer,
                            ),
                        )
                    }
                }
                is W2ApiResult.Unauthorized -> {
                    wifiDeviceRepository.markPeerUnauthorized(peer.macId, res.message)
                }
                is W2ApiResult.CertificateMismatch -> {
                    wifiDeviceRepository.markPeerCertMismatch(peer.macId, res.reason)
                }
                is W2ApiResult.NetworkError -> {
                    val now = System.currentTimeMillis()
                    val key = peer.macId.lowercase()
                    val prev = lastReverifyMs[key] ?: 0L
                    if (now - prev >= 3_000L) {
                        lastReverifyMs[key] = now
                        scope.launch { wifiDeviceRepository.verifyTrustedDevice(peer.macId) }
                    }
                    _pendingOffers.value
                        .filter { it.macId.equals(peer.macId, ignoreCase = true) }
                        .let { discoveredOffers.addAll(it) }
                }
                is W2ApiResult.HttpError -> Unit
            }
        }

        val deduped = discoveredOffers
            .filter { it.macId.lowercase() in activePeerIds }
            .distinctBy { it.offerKey }
        _pendingOffers.value = deduped
    }

    fun rejectOffer(offer: IncomingWifiOffer) {
        handledOfferKeys.add(offer.offerKey)
        _pendingOffers.update { list -> list.filterNot { it.offerKey == offer.offerKey } }
        scope.launch {
            val peer = wifiDeviceRepository.getAuthenticatedPeer(offer.macId) ?: return@launch
            apiClient.decideOffer(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                transferId = offer.status.manifest.transferId,
                accept = false,
            )
        }
    }

    fun acceptOffer(
        offer: IncomingWifiOffer,
        destinationMode: ReceivingDestinationMode,
        safTreeUri: String?,
    ): Result<String> {
        val peer = wifiDeviceRepository.getAuthenticatedPeer(offer.macId)
            ?: return Result.failure(IllegalStateException("MacBook is not connected."))

        val publisher: DestinationPublisher = when (destinationMode) {
            ReceivingDestinationMode.SAF_TREE -> {
                val parsed = safTreeUri?.let { runCatching { Uri.parse(it) }.getOrNull() }
                    ?: return Result.failure(IllegalStateException("Choose a destination folder first."))
                SafTreeDestinationPublisher(appContext.contentResolver, parsed)
            }
            ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
                    return Result.failure(IllegalStateException("Choose a destination folder on this Android version."))
                }
                MediaStoreDownloadsPublisher(appContext.contentResolver)
            }
        }

        handledOfferKeys.add(offer.offerKey)
        _pendingOffers.update { list -> list.filterNot { it.offerKey == offer.offerKey } }

        val files = offer.status.manifest.files
        val totalBytes = files.sumOf { it.sizeBytes.coerceAtLeast(0L) }
        val batchLabel = if (files.size == 1) files.first().path.last() else "${files.size} files"
        val transferId = offer.status.manifest.transferId

        return runCatching {
            localTransferRepository.startSession(
                fileName = batchLabel,
                deviceId = peer.macId,
                deviceName = peer.displayName,
                direction = TransferDirection.RECEIVED,
                totalBytes = totalBytes,
                initialStatus = TransferStatus.IN_PROGRESS,
                initialSpeedLabel = "Accepting…",
                transferId = transferId,
            ) { sessionId ->
                executeIncomingTransfer(
                    sessionId = sessionId,
                    peer = peer,
                    offer = offer,
                    publisher = publisher,
                    totalBytes = totalBytes,
                )
            }
        }
    }

    private suspend fun executeIncomingTransfer(
        sessionId: String,
        peer: AuthenticatedPeerConnection,
        offer: IncomingWifiOffer,
        publisher: DestinationPublisher,
        totalBytes: Long,
    ) {
        val transferId = offer.status.manifest.transferId
        val decision = apiClient.decideOffer(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            transferId = transferId,
            accept = true,
        )
        handleControlError(peer.macId, decision)
        val decisionState = (decision as W2ApiResult.Success).data.state
        if (decisionState != "accepted" && decisionState != "transferring") {
            throw IllegalStateException("Offer is no longer active ($decisionState)")
        }

        startupCleanupJob.join()
        val storageManager = ReceivingStorageManager(receivingStagingDir, publisher)
        val files = offer.status.manifest.files
        val estimator = MonotonicSpeedTracker()
        var completedBytesBeforeCurrentFile = 0L
        var verifiedFiles = 0
        var lastPublishedUri: String? = null
        var lastProgressEmitMs = 0L

        try {
            for (file in files) {
                val downloadResult = sharedStreamBudget.withStreamPermit(peer.pairId) {
                    apiClient.downloadFile(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    transferId = transferId,
                    fileId = file.fileId,
                    expectedSizeBytes = file.sizeBytes,
                ) { inputStream ->
                    storageManager.receiveAndPublish(
                        input = inputStream,
                        relativePath = file.path,
                        expectedSizeBytes = file.sizeBytes,
                        expectedSha256Hex = file.sha256,
                    ) { progress ->
                        val overall = completedBytesBeforeCurrentFile + progress.bytesTransferred
                        val nowMs = System.currentTimeMillis()
                        if (nowMs - lastProgressEmitMs >= 150L || overall >= totalBytes) {
                            lastProgressEmitMs = nowMs
                            localTransferRepository.updateTransferProgress(
                                transferId = sessionId,
                                transferredBytes = overall,
                                speedLabel = estimator.formatSpeedAndEta(overall, totalBytes),
                            )
                        }
                    }
                }
                }

                handleControlError(peer.macId, downloadResult)
                val publishResult = (downloadResult as W2ApiResult.Success).data
                val publishedUri = publishResult.getOrElse { err ->
                    throw err
                }
                lastPublishedUri = publishedUri

                val receipt = apiClient.sendDownloadReceipt(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    transferId = transferId,
                    fileId = file.fileId,
                    sizeBytes = file.sizeBytes,
                    sha256Hex = file.sha256,
                )
                handleControlError(peer.macId, receipt)
                if (!(receipt as W2ApiResult.Success).data.verified) {
                    throw IllegalStateException("MacBook rejected file receipt for ${file.path.last()}")
                }

                verifiedFiles++
                completedBytesBeforeCurrentFile += file.sizeBytes
                localTransferRepository.updateTransferProgress(
                    transferId = sessionId,
                    transferredBytes = completedBytesBeforeCurrentFile,
                    speedLabel = estimator.formatSpeedAndEta(completedBytesBeforeCurrentFile, totalBytes),
                )
            }

            localTransferRepository.updateTransferProgress(
                transferId = sessionId,
                transferredBytes = totalBytes,
                speedLabel = "Verifying…",
            )
            val completeRes = apiClient.completeTransfer(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                transferId = transferId,
            )
            handleControlError(peer.macId, completeRes)
            localTransferRepository.updateSessionStage(
                transferId = sessionId,
                destinationUri = if (files.size == 1) lastPublishedUri else null,
            )
        } catch (ce: CancellationException) {
            if (verifiedFiles > 0) {
                localTransferRepository.updateSessionStage(
                    transferId = sessionId,
                    errorDetail = "Cancelled after saving $verifiedFiles of ${files.size} file(s)",
                )
            }
            withContext(NonCancellable) {
                apiClient.cancelTransfer(peer.host, peer.port, peer.spkiSha256, peer.bearerToken, transferId)
            }
            throw ce
        } catch (t: Throwable) {
            val detail = if (verifiedFiles > 0) {
                "Saved $verifiedFiles of ${files.size} file(s); ${t.message ?: "failed"}"
            } else {
                t.message ?: "Transfer failed"
            }
            localTransferRepository.updateSessionStage(
                transferId = sessionId,
                errorDetail = detail,
                destinationUri = if (verifiedFiles == 1) lastPublishedUri else null,
            )
            withContext(NonCancellable) {
                apiClient.failTransfer(peer.host, peer.port, peer.spkiSha256, peer.bearerToken, transferId, message = detail)
            }
            throw IllegalStateException(detail, t)
        }
    }

    fun sendFiles(deviceId: String, uris: List<Uri>): Result<String> {
        if (uris.isEmpty()) {
            return Result.failure(IllegalArgumentException("Select at least one file to send."))
        }
        if (uris.size > ProtocolJsonParser.MAX_FILES_PER_BATCH) {
            return Result.failure(IllegalArgumentException("Maximum ${ProtocolJsonParser.MAX_FILES_PER_BATCH} files per batch."))
        }
        val peer = wifiDeviceRepository.getAuthenticatedPeer(deviceId)
            ?: return Result.failure(IllegalStateException("Selected MacBook is not connected."))

        val transferId = UUID.randomUUID().toString()
        val preparedRef = AtomicReference<List<PreparedLocalFile>>(emptyList())
        val initialName = if (uris.size == 1) "Preparing 1 file…" else "Preparing ${uris.size} files…"

        return runCatching {
            localTransferRepository.startSession(
                fileName = initialName,
                deviceId = peer.macId,
                deviceName = peer.displayName,
                direction = TransferDirection.SENT,
                totalBytes = null,
                initialStatus = TransferStatus.PREPARING,
                initialSpeedLabel = "Preparing files…",
                onCleanup = { localFilePreparer.cleanupStagedFiles(preparedRef.get()) },
                transferId = transferId,
            ) { sessionId ->
                executeOutgoingTransfer(sessionId, peer, uris, preparedRef)
            }
        }
    }

    private suspend fun executeOutgoingTransfer(
        sessionId: String,
        peer: AuthenticatedPeerConnection,
        uris: List<Uri>,
        preparedRef: AtomicReference<List<PreparedLocalFile>>,
    ) {
        var transferCreatedOnServer = false
        try {
            val prepared = localFilePreparer.prepareFiles(uris).getOrElse { err ->
                throw IllegalStateException(err.message ?: "Could not read selected files", err)
            }
            preparedRef.set(prepared)

            val totalBytes = prepared.sumOf { it.sizeBytes }
            val batchLabel = if (prepared.size == 1) prepared.first().displayName else "${prepared.size} files"
            localTransferRepository.updateSessionStage(
                transferId = sessionId,
                fileName = batchLabel,
                totalBytes = totalBytes,
                speedLabel = "Waiting for Mac approval…",
            )

            val manifest = TransferManifestDto(
                v = ProtocolJsonParser.SUPPORTED_VERSION,
                transferId = sessionId,
                direction = "phone_to_mac",
                files = prepared.map { file ->
                    TransferFileDto(
                        fileId = file.id,
                        path = file.relativePath,
                        sizeBytes = file.sizeBytes,
                        sha256 = file.sha256Hex,
                    )
                },
            )
            val createRes = apiClient.createTransfer(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                manifest = manifest,
            )
            handleControlError(peer.macId, createRes)
            transferCreatedOnServer = true

            // Poll GET /v1/transfers/{id} until accepted/transferring or terminal
            var currentStatus = pollUntilAccepted(peer, sessionId)
            val verifiedIds = currentStatus.verifiedFileIds.map { it.lowercase() }.toMutableSet()

            localTransferRepository.updateSessionStage(
                transferId = sessionId,
                status = TransferStatus.IN_PROGRESS,
                speedLabel = "Starting…",
            )

            val estimator = MonotonicSpeedTracker()
            var completedBytes = prepared
                .filter { it.id.lowercase() in verifiedIds }
                .sumOf { it.sizeBytes }
            var lastProgressEmitMs = 0L

            for (file in prepared) {
                if (file.id.lowercase() in verifiedIds) continue

                var uploadResult: W2ApiResult<*>? = null
                localFilePreparer.streamPreparedFile(file) { _, _ ->
                    // streamPreparedFile validates source accessibility; openStream lambda opens fresh per request
                }
                uploadResult = sharedStreamBudget.withStreamPermit(peer.pairId) {
                    apiClient.uploadFile(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    transferId = sessionId,
                    fileId = file.id,
                    expectedSizeBytes = file.sizeBytes,
                    expectedSha256Hex = file.sha256Hex,
                    openStream = {
                        val staged = file.stagedFile
                        if (staged != null && staged.exists()) {
                            staged.inputStream()
                        } else {
                            val uri = file.sourceUri
                                ?: throw IllegalStateException("Missing source URI for ${file.displayName}")
                            appContext.contentResolver.openInputStream(uri)
                                ?: throw IllegalStateException("Source URI no longer accessible: ${file.displayName}")
                        }
                    },
                    onBytesSent = { sent ->
                        val overall = completedBytes + sent
                        val nowMs = System.currentTimeMillis()
                        if (nowMs - lastProgressEmitMs >= 150L || overall >= totalBytes) {
                            lastProgressEmitMs = nowMs
                            localTransferRepository.updateTransferProgress(
                                transferId = sessionId,
                                transferredBytes = overall,
                                speedLabel = estimator.formatSpeedAndEta(overall, totalBytes),
                            )
                        }
                    },
                )
                }

                handleControlError(peer.macId, uploadResult)
                val verifiedDto = (uploadResult as W2ApiResult.Success<com.droidbridge.android.network.protocol.FileVerifiedResponseDto>).data
                if (!verifiedDto.verified) {
                    throw IllegalStateException("MacBook rejected verification for ${file.displayName}")
                }
                verifiedIds.add(file.id.lowercase())
                completedBytes += file.sizeBytes
                localTransferRepository.updateTransferProgress(
                    transferId = sessionId,
                    transferredBytes = completedBytes,
                    speedLabel = estimator.formatSpeedAndEta(completedBytes, totalBytes),
                )
            }

            localTransferRepository.updateTransferProgress(
                transferId = sessionId,
                transferredBytes = totalBytes,
                speedLabel = "Verifying…",
            )
            val completeRes = apiClient.completeTransfer(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                transferId = sessionId,
            )
            handleControlError(peer.macId, completeRes)
        } catch (ce: CancellationException) {
            if (transferCreatedOnServer) {
                withContext(NonCancellable) {
                    apiClient.cancelTransfer(peer.host, peer.port, peer.spkiSha256, peer.bearerToken, sessionId)
                }
            }
            throw ce
        } catch (t: Throwable) {
            val msg = t.message ?: "Transfer failed"
            localTransferRepository.updateSessionStage(transferId = sessionId, errorDetail = msg)
            if (transferCreatedOnServer) {
                withContext(NonCancellable) {
                    apiClient.failTransfer(peer.host, peer.port, peer.spkiSha256, peer.bearerToken, sessionId, message = msg)
                }
            }
            throw IllegalStateException(msg, t)
        }
    }

    private suspend fun pollUntilAccepted(
        peer: AuthenticatedPeerConnection,
        transferId: String,
    ): TransferStatusDto {
        val deadline = System.currentTimeMillis() + APPROVAL_TIMEOUT_MS
        while (System.currentTimeMillis() < deadline) {
            val res = apiClient.getTransferStatus(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                transferId = transferId,
            )
            handleControlError(peer.macId, res)
            val status = (res as W2ApiResult.Success).data
            when (status.state) {
                "accepted", "transferring" -> return status
                "rejected" -> throw IllegalStateException("MacBook declined the transfer")
                "cancelled" -> throw CancellationException("Cancelled on MacBook")
                "expired" -> throw IllegalStateException("Transfer request expired")
                "failed" -> throw IllegalStateException("Transfer failed on MacBook")
            }
            delay(STATUS_POLL_INTERVAL_MS)
        }
        throw IllegalStateException("Timed out waiting for Mac approval")
    }

    private fun handleControlError(macId: String, result: W2ApiResult<*>) {
        when (result) {
            is W2ApiResult.Success -> Unit
            is W2ApiResult.Unauthorized -> {
                wifiDeviceRepository.markPeerUnauthorized(macId, result.message)
                throw IllegalStateException(result.message)
            }
            is W2ApiResult.CertificateMismatch -> {
                wifiDeviceRepository.markPeerCertMismatch(macId, result.reason)
                throw IllegalStateException(result.reason)
            }
            is W2ApiResult.HttpError -> {
                diagnosticLog.record("W2", "HTTP ${result.httpCode} (${result.errorCode}): ${result.message}")
                throw IllegalStateException(result.message)
            }
            is W2ApiResult.NetworkError -> {
                diagnosticLog.record("W2", "NetworkError: ${result.message}")
                throw IllegalStateException(result.message)
            }
        }
    }

    private fun offerKey(pairId: String, transferId: String): String =
        "${pairId.lowercase()}:${transferId.lowercase()}"

    companion object {
        const val OFFER_POLL_INTERVAL_MS = 2_000L
        const val STATUS_POLL_INTERVAL_MS = 1_000L
        const val APPROVAL_TIMEOUT_MS = 10 * 60_000L
    }
}

private class MonotonicSpeedTracker(
    private val clockNanos: () -> Long = { System.nanoTime() },
) {
    private val startNanos = clockNanos()

    fun formatSpeedAndEta(transferredBytes: Long, totalBytes: Long): String {
        val elapsedNanos = (clockNanos() - startNanos).coerceAtLeast(1L)
        val elapsedSec = elapsedNanos / 1_000_000_000.0
        if (elapsedSec < 0.1 || transferredBytes <= 0L) return "Transferring…"
        val bytesPerSec = transferredBytes / elapsedSec
        val speedStr = when {
            bytesPerSec >= 1_048_576.0 -> String.format(java.util.Locale.US, "%.1f MiB/s", bytesPerSec / 1_048_576.0)
            bytesPerSec >= 1024.0 -> String.format(java.util.Locale.US, "%.0f KiB/s", bytesPerSec / 1024.0)
            else -> String.format(java.util.Locale.US, "%.0f B/s", bytesPerSec)
        }
        val remaining = (totalBytes - transferredBytes).coerceAtLeast(0L)
        val etaSec = if (bytesPerSec > 0.0) (remaining / bytesPerSec).toLong() else 0L
        return if (etaSec > 0L) "$speedStr • ${etaSec}s left" else speedStr
    }
}
