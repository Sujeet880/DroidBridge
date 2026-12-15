package com.droidbridge.android.data.remotefs

import android.content.Context
import android.net.Uri
import android.os.Build
import android.util.LruCache
import com.droidbridge.android.data.AuthenticatedPeerConnection
import com.droidbridge.android.data.LocalTransferRepository
import com.droidbridge.android.data.SharedStreamBudget
import com.droidbridge.android.data.WifiDeviceRepository
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.network.api.RemoteFsApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.RemoteEntryDto
import com.droidbridge.android.network.protocol.RemoteGrantDto
import com.droidbridge.android.transfer.LocalFilePreparer
import com.droidbridge.android.transfer.MediaStoreDownloadsPublisher
import com.droidbridge.android.transfer.ReceivingStorageManager
import com.droidbridge.android.transfer.SafTreeDestinationPublisher
import com.droidbridge.android.ui.screens.ReceivingDestinationMode
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.util.UUID

sealed interface RemoteFsResult<out T> {
    data class Success<T>(val data: T) : RemoteFsResult<T>
    data class Error(
        val message: String,
        val isUnsupported: Boolean = false,
        val isCursorExpired: Boolean = false,
    ) : RemoteFsResult<Nothing>
}

data class RemoteDirectoryPage(
    val entries: List<RemoteEntryDto>,
    val nextCursor: String?,
    val truncated: Boolean,
)

/**
 * Coordinates Phase 3 Android -> Mac remote browsing, thumbnail caching,
 * and grant-scoped downloads/uploads through [LocalTransferRepository].
 */
class RemoteBrowseRepository(
    context: Context,
    private val wifiDeviceRepository: WifiDeviceRepository,
    private val localTransferRepository: LocalTransferRepository,
    private val remoteFsApiClient: RemoteFsApiClient,
    private val stagingRoot: File,
    private val sharedStreamBudget: SharedStreamBudget = SharedStreamBudget(),
) {
    private val appContext = context.applicationContext
    private val thumbnailCache = LruCache<String, ByteArray>(48)
    private val localFilePreparer = LocalFilePreparer(
        appContext.contentResolver,
        File(stagingRoot, "remote_upload_prep").apply { mkdirs() },
    )

    fun resolveConnectedPeer(macId: String): AuthenticatedPeerConnection? =
        wifiDeviceRepository.getAuthenticatedPeers().firstOrNull {
            it.macId.equals(macId, ignoreCase = true)
        }

    suspend fun listGrants(macId: String): RemoteFsResult<List<RemoteGrantDto>> {
        var peer = resolveConnectedPeer(macId)
            ?: return RemoteFsResult.Error("MacBook is not connected.")
        if (!peer.supportsRemoteFs) {
            wifiDeviceRepository.verifyTrustedDevice(macId)
            peer = resolveConnectedPeer(macId)
                ?: return RemoteFsResult.Error("MacBook is not connected.")
        }
        if (!peer.supportsRemoteFs) {
            return RemoteFsResult.Error(
                "This MacBook hasn't enabled Phase 3 remote browsing yet.",
                isUnsupported = true,
            )
        }
        return when (val res = remoteFsApiClient.listMacGrants(peer.host, peer.port, peer.spkiSha256, peer.bearerToken)) {
            is W2ApiResult.Success -> RemoteFsResult.Success(res.data.grants)
            is W2ApiResult.Unauthorized -> {
                wifiDeviceRepository.markPeerUnauthorized(peer.macId, res.message)
                RemoteFsResult.Error("Authentication expired. Pair again to browse.")
            }
            is W2ApiResult.CertificateMismatch -> RemoteFsResult.Error("Device verification failed.")
            is W2ApiResult.HttpError -> {
                if (res.httpCode == 404 || res.httpCode == 501) {
                    RemoteFsResult.Error("MacBook does not support remote browsing yet.", isUnsupported = true)
                } else {
                    RemoteFsResult.Error(res.message)
                }
            }
            is W2ApiResult.NetworkError -> RemoteFsResult.Error("Could not reach ${peer.displayName}.")
        }
    }

    suspend fun listDirectory(
        macId: String,
        grantId: String,
        path: List<String>,
        query: String? = null,
        cursor: String? = null,
        limit: Int = 100,
    ): RemoteFsResult<RemoteDirectoryPage> {
        val peer = resolveConnectedPeer(macId)
            ?: return RemoteFsResult.Error("MacBook is not connected.")
        return when (
            val res = remoteFsApiClient.listMacDirectory(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = path,
                query = query,
                cursor = cursor,
                limit = limit,
            )
        ) {
            is W2ApiResult.Success -> RemoteFsResult.Success(
                RemoteDirectoryPage(
                    entries = res.data.entries,
                    nextCursor = res.data.nextCursor,
                    truncated = res.data.truncated,
                ),
            )
            is W2ApiResult.HttpError -> RemoteFsResult.Error(
                message = res.message,
                isCursorExpired = res.httpCode == 410,
            )
            is W2ApiResult.Unauthorized -> RemoteFsResult.Error("Authentication expired.")
            is W2ApiResult.CertificateMismatch -> RemoteFsResult.Error("Device verification failed.")
            is W2ApiResult.NetworkError -> RemoteFsResult.Error("Could not reach ${peer.displayName}.")
        }
    }

    suspend fun renameEntry(
        macId: String,
        grantId: String,
        path: List<String>,
        newName: String,
        expectedModifiedAtEpochMs: Long?,
    ): RemoteFsResult<Unit> {
        if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
            return RemoteFsResult.Error("Remote rename is disabled until Phase 3 acceptance.")
        }
        val peer = resolveConnectedPeer(macId)
            ?: return RemoteFsResult.Error("MacBook is not connected.")
        return when (
            val res = remoteFsApiClient.renameMacEntry(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = path,
                newName = newName,
                expectedModifiedAtEpochMs = expectedModifiedAtEpochMs,
                idempotencyKey = UUID.randomUUID().toString(),
            )
        ) {
            is W2ApiResult.Success -> RemoteFsResult.Success(Unit)
            is W2ApiResult.HttpError -> RemoteFsResult.Error(res.message)
            is W2ApiResult.Unauthorized -> RemoteFsResult.Error("Authentication expired.")
            is W2ApiResult.CertificateMismatch -> RemoteFsResult.Error("Device verification failed.")
            is W2ApiResult.NetworkError -> RemoteFsResult.Error("Connection interrupted. Refresh the folder to verify whether the rename completed.")
        }
    }

    suspend fun deleteEntry(
        macId: String,
        grantId: String,
        path: List<String>,
        expectedModifiedAtEpochMs: Long?,
    ): RemoteFsResult<Unit> {
        if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
            return RemoteFsResult.Error("Remote delete is disabled until Phase 3 acceptance.")
        }
        val peer = resolveConnectedPeer(macId)
            ?: return RemoteFsResult.Error("MacBook is not connected.")
        return when (
            val res = remoteFsApiClient.deleteMacEntry(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = path,
                expectedModifiedAtEpochMs = expectedModifiedAtEpochMs,
                idempotencyKey = UUID.randomUUID().toString(),
            )
        ) {
            is W2ApiResult.Success -> RemoteFsResult.Success(Unit)
            is W2ApiResult.HttpError -> RemoteFsResult.Error(res.message)
            is W2ApiResult.Unauthorized -> RemoteFsResult.Error("Authentication expired.")
            is W2ApiResult.CertificateMismatch -> RemoteFsResult.Error("Device verification failed.")
            is W2ApiResult.NetworkError -> RemoteFsResult.Error("Connection interrupted. Refresh the folder to verify whether the item was deleted.")
        }
    }

    suspend fun preparePreviewFile(
        macId: String,
        grantId: String,
        path: List<String>,
        entry: RemoteEntryDto,
    ): RemoteFsResult<File> = withContext(Dispatchers.IO) {
        if (entry.sizeBytes > MAX_PREVIEW_BYTES) {
            return@withContext RemoteFsResult.Error("Files larger than 128 MiB cannot be previewed in-app. Download the file instead.")
        }
        val peer = resolveConnectedPeer(macId)
            ?: return@withContext RemoteFsResult.Error("MacBook is not connected.")
        val previewDir = File(stagingRoot, "remote_previews").apply { mkdirs() }
        previewDir.listFiles()?.forEach { old ->
            if (System.currentTimeMillis() - old.lastModified() > 300_000L) old.delete()
        }
        val safeLeaf = entry.name.replace(Regex("[^A-Za-z0-9._-]"), "_")
        val target = File(previewDir, "${UUID.randomUUID()}-$safeLeaf")
        val downloadRes = remoteFsApiClient.downloadMacFile(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            grantId = grantId,
            path = path,
        ) { stream, contentLength, headerSha ->
            if ((contentLength ?: entry.sizeBytes) > MAX_PREVIEW_BYTES) {
                throw IllegalStateException("Preview exceeds 128 MiB limit")
            }
            val result = target.outputStream().use { out ->
                com.droidbridge.android.transfer.StreamingEngine.copyAndHash(
                    input = stream,
                    output = out,
                    totalBytes = contentLength ?: entry.sizeBytes,
                    maxBytes = MAX_PREVIEW_BYTES,
                )
            }
            if (headerSha != null && !result.sha256Hex.equals(headerSha, ignoreCase = true)) {
                throw IllegalStateException("Preview integrity verification failed")
            }
            target
        }
        when (downloadRes) {
            is W2ApiResult.Success -> RemoteFsResult.Success(downloadRes.data)
            is W2ApiResult.HttpError -> {
                target.delete()
                RemoteFsResult.Error(downloadRes.message)
            }
            is W2ApiResult.Unauthorized -> {
                target.delete()
                RemoteFsResult.Error("Authentication expired.")
            }
            is W2ApiResult.CertificateMismatch -> {
                target.delete()
                RemoteFsResult.Error("Device verification failed.")
            }
            is W2ApiResult.NetworkError -> {
                target.delete()
                RemoteFsResult.Error(downloadRes.message)
            }
        }
    }

    companion object {
        const val PREVIEW_CONFIRM_THRESHOLD_BYTES = 25L * 1024L * 1024L
        const val MAX_PREVIEW_BYTES = 128L * 1024L * 1024L
    }

    suspend fun loadThumbnail(
        macId: String,
        grantId: String,
        path: List<String>,
    ): ByteArray? = withContext(Dispatchers.IO) {
        val cacheKey = "$macId|$grantId|${path.joinToString("/")}"
        thumbnailCache.get(cacheKey)?.let { return@withContext it }
        val peer = resolveConnectedPeer(macId) ?: return@withContext null
        val res = remoteFsApiClient.fetchMacThumbnail(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            grantId = grantId,
            path = path,
        )
        if (res is W2ApiResult.Success) {
            thumbnailCache.put(cacheKey, res.data.bytes)
            res.data.bytes
        } else {
            null
        }
    }

    suspend fun createDirectory(
        macId: String,
        grantId: String,
        path: List<String>,
    ): RemoteFsResult<Unit> {
        if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
            return RemoteFsResult.Error("Remote folder creation is disabled until Phase 3 acceptance.")
        }
        val peer = resolveConnectedPeer(macId)
            ?: return RemoteFsResult.Error("MacBook is not connected.")
        return when (
            val res = remoteFsApiClient.createMacDirectory(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = path,
            )
        ) {
            is W2ApiResult.Success -> RemoteFsResult.Success(Unit)
            is W2ApiResult.HttpError -> RemoteFsResult.Error(res.message)
            is W2ApiResult.Unauthorized -> RemoteFsResult.Error("Authentication expired.")
            is W2ApiResult.CertificateMismatch -> RemoteFsResult.Error("Device verification failed.")
            is W2ApiResult.NetworkError -> RemoteFsResult.Error("Could not reach ${peer.displayName}.")
        }
    }

    fun startDownload(
        macId: String,
        grantId: String,
        path: List<String>,
        entry: RemoteEntryDto,
        destinationMode: ReceivingDestinationMode,
        safTreeUri: String?,
    ): String? {
        val peer = resolveConnectedPeer(macId) ?: return null
        val publisher = when (destinationMode) {
            ReceivingDestinationMode.SAF_TREE -> {
                val uri = safTreeUri?.let(Uri::parse) ?: return null
                SafTreeDestinationPublisher(appContext.contentResolver, uri)
            }
            ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS -> {
                if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
                MediaStoreDownloadsPublisher(appContext.contentResolver)
            }
        }
        val stagingDir = File(stagingRoot, "remote_downloads").apply { mkdirs() }
        val storageManager = ReceivingStorageManager(stagingDir, publisher)

        return localTransferRepository.startSession(
            fileName = entry.name,
            deviceId = peer.macId,
            deviceName = peer.displayName,
            direction = TransferDirection.RECEIVED,
            totalBytes = entry.sizeBytes,
            initialStatus = TransferStatus.IN_PROGRESS,
            initialSpeedLabel = "Downloading…",
        ) { sessionId ->
            val downloadRes = sharedStreamBudget.withStreamPermit(peer.pairId) {
                remoteFsApiClient.downloadMacFile(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = path,
            ) { stream, contentLength, headerSha ->
                val expectedSize = contentLength ?: entry.sizeBytes
                val shaHex = headerSha
                    ?: throw IllegalStateException("Missing X-DroidBridge-Sha256 integrity header")
                storageManager.receiveAndPublish(
                    input = stream,
                    relativePath = listOf(entry.name),
                    expectedSizeBytes = expectedSize,
                    expectedSha256Hex = shaHex,
                    mimeType = entry.mimeType,
                    onProgress = { prog ->
                        localTransferRepository.updateTransferProgress(sessionId, prog.bytesTransferred, "Downloading…")
                    },
                )
            }
            }
            when (downloadRes) {
                is W2ApiResult.Success -> {
                    val publishResult = downloadRes.data
                    if (publishResult.isSuccess) {
                        localTransferRepository.updateSessionStage(
                            transferId = sessionId,
                            destinationUri = publishResult.getOrNull(),
                        )
                        localTransferRepository.completeTransfer(sessionId)
                    } else {
                        throw publishResult.exceptionOrNull()
                            ?: IllegalStateException("Failed to save downloaded file")
                    }
                }
                is W2ApiResult.HttpError -> throw IllegalStateException(downloadRes.message)
                is W2ApiResult.Unauthorized -> throw IllegalStateException("Authentication expired")
                is W2ApiResult.CertificateMismatch -> throw IllegalStateException("Device verification failed")
                is W2ApiResult.NetworkError -> throw IllegalStateException(downloadRes.message)
            }
        }
    }

    fun startUpload(
        macId: String,
        grantId: String,
        parentPath: List<String>,
        localUri: Uri,
        displayName: String,
        sizeBytes: Long?,
    ): String? {
        if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) return null
        val peer = resolveConnectedPeer(macId) ?: return null
        val transferId = UUID.randomUUID().toString()
        var stagedFiles: List<com.droidbridge.android.transfer.PreparedLocalFile> = emptyList()
        return localTransferRepository.startSession(
            transferId = transferId,
            fileName = displayName,
            deviceId = peer.macId,
            deviceName = peer.displayName,
            direction = TransferDirection.SENT,
            totalBytes = sizeBytes,
            initialStatus = TransferStatus.PREPARING,
            initialSpeedLabel = "Preparing…",
            onCleanup = { localFilePreparer.cleanupStagedFiles(stagedFiles) },
        ) { sessionId ->
            stagedFiles = localFilePreparer.prepareFiles(listOf(localUri)).getOrThrow()
            val prepared = stagedFiles.single()
            localTransferRepository.updateSessionStage(
                transferId = sessionId,
                status = TransferStatus.IN_PROGRESS,
                totalBytes = prepared.sizeBytes,
                speedLabel = "Uploading…",
            )
            val uploadRes = sharedStreamBudget.withStreamPermit(peer.pairId) {
                remoteFsApiClient.uploadMacFile(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                grantId = grantId,
                path = parentPath + displayName,
                expectedSizeBytes = prepared.sizeBytes,
                expectedSha256 = prepared.sha256Hex,
                overwrite = "fail",
                openStream = {
                    val staged = prepared.stagedFile
                    if (staged != null) {
                        staged.inputStream()
                    } else {
                        appContext.contentResolver.openInputStream(localUri)
                            ?: throw IllegalStateException("Cannot reopen source file")
                    }
                },
                onBytesSent = { sent ->
                    localTransferRepository.updateTransferProgress(sessionId, sent, "Uploading…")
                },
            )
            }
            when (uploadRes) {
                is W2ApiResult.Success -> localTransferRepository.completeTransfer(sessionId)
                is W2ApiResult.HttpError -> throw IllegalStateException(uploadRes.message)
                is W2ApiResult.Unauthorized -> throw IllegalStateException("Authentication expired")
                is W2ApiResult.CertificateMismatch -> throw IllegalStateException("Device verification failed")
                is W2ApiResult.NetworkError -> throw IllegalStateException(uploadRes.message)
            }
        }
    }
}
