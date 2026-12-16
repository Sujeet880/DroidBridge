package com.droidbridge.android.data.remotefs

import android.content.ContentResolver
import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.provider.DocumentsContract
import android.util.Size
import com.droidbridge.android.data.AuthenticatedPeerConnection
import com.droidbridge.android.data.SharedStreamBudget
import com.droidbridge.android.network.api.RemoteFsApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.AndroidRemoteCommandDto
import com.droidbridge.android.network.protocol.AndroidRemoteCommandResponseDto
import com.droidbridge.android.network.protocol.RemoteEntryDto
import com.droidbridge.android.network.protocol.RemotePathValidator
import com.droidbridge.android.transfer.SafTreeDestinationPublisher
import com.droidbridge.android.transfer.StreamingEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream
import java.security.MessageDigest
import java.util.concurrent.ConcurrentHashMap
import kotlin.coroutines.coroutineContext

enum class GrantSyncState {
    IDLE,
    SYNCING,
    SYNCED,
    FAILED,
}

data class PeerGrantSyncStatus(
    val state: GrantSyncState = GrantSyncState.IDLE,
    val message: String? = null,
    val lastSyncedEpochMs: Long? = null,
)

private data class SafDocNode(
    val docId: String,
    val uri: Uri,
    val name: String,
    val mimeType: String?,
    val isDirectory: Boolean,
    val sizeBytes: Long,
    val modifiedAtEpochMs: Long,
    val flags: Int,
)

/**
 * Executes Mac-to-Android Phase 3 remote filesystem relay commands strictly within
 * user-authorized SAF grants for the calling [pairId].
 */
class AndroidRemoteFsRelay(
    context: Context,
    private val grantStore: AndroidFolderGrantStore,
    private val remoteFsApiClient: RemoteFsApiClient,
    private val stagingDir: File,
    private val sharedStreamBudget: SharedStreamBudget = SharedStreamBudget(),
) {
    private val contentResolver: ContentResolver = context.applicationContext.contentResolver
    private val handledDedupeKeys = LinkedHashMap<String, AndroidRemoteCommandResponseDto>(256, 0.75f, true)
    private val dedupeLock = Any()
    private val activeRelayJobs = ConcurrentHashMap<String, MutableSet<Job>>()
    private val _grantSyncStatuses = MutableStateFlow<Map<String, PeerGrantSyncStatus>>(emptyMap())
    val grantSyncStatuses: StateFlow<Map<String, PeerGrantSyncStatus>> = _grantSyncStatuses.asStateFlow()

    suspend fun syncGrantsForPeer(peer: AuthenticatedPeerConnection): Boolean {
        val pairKey = peer.pairId.lowercase()
        if (!peer.supportsRemoteFs) {
            _grantSyncStatuses.update {
                it + (pairKey to PeerGrantSyncStatus(GrantSyncState.FAILED, "${peer.displayName} has not enabled remote folder sharing."))
            }
            return false
        }
        _grantSyncStatuses.update {
            it + (pairKey to PeerGrantSyncStatus(GrantSyncState.SYNCING, "Syncing folders…"))
        }
        val grants = grantStore.grantsForPair(peer.pairId).map { it.toDto() }
        val result = remoteFsApiClient.syncAndroidGrants(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            grants = grants,
        )
        return when (result) {
            is W2ApiResult.Success -> {
                _grantSyncStatuses.update {
                    it + (pairKey to PeerGrantSyncStatus(GrantSyncState.SYNCED, null, System.currentTimeMillis()))
                }
                true
            }
            is W2ApiResult.HttpError -> {
                _grantSyncStatuses.update {
                    it + (pairKey to PeerGrantSyncStatus(GrantSyncState.FAILED, result.message))
                }
                false
            }
            is W2ApiResult.Unauthorized -> {
                _grantSyncStatuses.update {
                    it + (pairKey to PeerGrantSyncStatus(GrantSyncState.FAILED, "Authorization rejected by ${peer.displayName}."))
                }
                false
            }
            is W2ApiResult.CertificateMismatch -> {
                _grantSyncStatuses.update {
                    it + (pairKey to PeerGrantSyncStatus(GrantSyncState.FAILED, "Certificate verification failed."))
                }
                false
            }
            is W2ApiResult.NetworkError -> {
                _grantSyncStatuses.update {
                    it + (pairKey to PeerGrantSyncStatus(GrantSyncState.FAILED, "Waiting for Wi-Fi connection…"))
                }
                false
            }
        }
    }

    suspend fun pollAndHandleOnce(
        peer: AuthenticatedPeerConnection,
        waitMs: Long = 15_000L,
    ): Boolean {
        if (!peer.supportsRemoteFs) return false
        val result = remoteFsApiClient.pollAndroidRequests(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            waitMs = waitMs,
        )
        if (result !is W2ApiResult.Success) return false
        for (cmd in result.data.requests) {
            handleCommand(peer, cmd)
        }
        return true
    }

    fun cancelOperationsForGrant(grantId: String) {
        activeRelayJobs.entries
            .filter { it.key.endsWith("|${grantId.lowercase()}") }
            .forEach { entry -> entry.value.forEach { it.cancel() } }
    }

    fun cancelOperationsForPair(pairId: String) {
        val prefix = "${pairId.lowercase()}|"
        activeRelayJobs.entries
            .filter { it.key.startsWith(prefix) }
            .forEach { entry -> entry.value.forEach { it.cancel() } }
    }

    internal suspend fun handleCommand(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
    ) {
        val requestDedupeKey = "${peer.pairId}|req|${cmd.requestId}"
        val idempotencyDedupeKey = cmd.idempotencyKey?.let { "${peer.pairId}|idem|$it" }
        synchronized(dedupeLock) {
            val cached = handledDedupeKeys[requestDedupeKey]
                ?: idempotencyDedupeKey?.let { handledDedupeKeys[it] }
            if (cached != null) {
                return@synchronized cached
            }
            null
        }?.let { cached ->
            remoteFsApiClient.postAndroidCommandResponse(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                response = cached.copy(requestId = cmd.requestId),
            )
            return
        }

        val expires = cmd.expiresAtEpochMs
        if (expires != null && System.currentTimeMillis() > expires) {
            postError(peer, cmd.requestId, "EXPIRED", "Remote browse request expired")
            return
        }
        val grant = grantStore.findGrantForPair(peer.pairId, cmd.grantId)
        if (grant == null) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Authorized folder grant not found")
            return
        }
        val path = try {
            RemotePathValidator.validateSegments(cmd.path)
        } catch (_: Exception) {
            postError(peer, cmd.requestId, "INVALID_REQUEST", "Invalid relative path")
            return
        }

        val jobKey = "${peer.pairId.lowercase()}|${cmd.grantId.lowercase()}"
        val currentJob = coroutineContext[Job]
        if (currentJob != null) {
            activeRelayJobs.computeIfAbsent(jobKey) { ConcurrentHashMap.newKeySet() }.add(currentJob)
        }
        try {
        if (grant.scope == AndroidFolderGrant.SCOPE_SHARED_STORAGE) {
            handleSharedStorageCommand(peer, cmd, grant, path)
            return
        }
        when (cmd.op) {
            "list" -> handleList(peer, cmd, grant, path)
            "stat" -> handleStat(peer, cmd, grant, path)
            "thumbnail" -> handleThumbnail(peer, cmd, grant, path)
            "download" -> sharedStreamBudget.withStreamPermit(peer.pairId) { handleDownload(peer, cmd, grant, path) }
            "upload" -> {
                if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
                    postError(peer, cmd.requestId, "DENIED", "Remote mutations are disabled until Phase 3 acceptance")
                } else {
                    sharedStreamBudget.withStreamPermit(peer.pairId) {
                        handleUpload(peer, cmd, grant, path, requestDedupeKey, idempotencyDedupeKey)
                    }
                }
            }
            "mkdir" -> {
                if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
                    postError(peer, cmd.requestId, "DENIED", "Remote mutations are disabled until Phase 3 acceptance")
                } else {
                    handleMkdir(peer, cmd, grant, path, requestDedupeKey, idempotencyDedupeKey)
                }
            }
            "rename" -> {
                if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
                    postError(peer, cmd.requestId, "DENIED", "Remote mutations are disabled until Phase 3 acceptance")
                } else {
                    handleRename(peer, cmd, grant, path, requestDedupeKey, idempotencyDedupeKey)
                }
            }
            "delete" -> {
                if (!RemoteFsSecurityGate.isRemoteMutationsEnabled()) {
                    postError(peer, cmd.requestId, "DENIED", "Remote mutations are disabled until Phase 3 acceptance")
                } else {
                    handleDelete(peer, cmd, grant, path, requestDedupeKey, idempotencyDedupeKey)
                }
            }
            else -> postError(peer, cmd.requestId, "INVALID_REQUEST", "Unsupported operation")
        }
        } finally {
            if (currentJob != null) {
                activeRelayJobs[jobKey]?.remove(currentJob)
            }
        }
    }

    private suspend fun handleList(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        val treeUri = Uri.parse(grant.treeUri)
        val resolution = resolveNodeCheckingDuplicates(treeUri, path)
        if (resolution.isAmbiguous) {
            postError(peer, cmd.requestId, "CONFLICT", "Ambiguous duplicate entry name")
            return@withContext
        }
        val target = resolution.node
        if (target == null || !target.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Directory not found")
            return@withContext
        }
        val queryFilter = cmd.query?.trim()?.takeIf { it.isNotEmpty() }
        val allChildren = listChildren(treeUri, target.docId)
            .let { children ->
                if (queryFilter != null) {
                    children.filter { it.name.contains(queryFilter, ignoreCase = true) }
                } else {
                    children
                }
            }
            .sortedWith(compareBy<SafDocNode>({ !it.isDirectory }, { it.name.lowercase() }))
        val scopeTag = cursorScopeTag(peer.pairId, grant.grantId, path, queryFilter, allChildren)
        val offset = parseCursorOffset(cmd.cursor, scopeTag)
        if (cmd.cursor != null && offset == null) {
            postError(peer, cmd.requestId, "EXPIRED", "Listing cursor expired or out of scope")
            return@withContext
        }
        val startOffset = (offset ?: 0).coerceAtLeast(0)
        val limit = (cmd.limit ?: 100).coerceIn(1, 500)
        val page = allChildren.drop(startOffset).take(limit)
        val nextOffset = startOffset + page.size
        val nextCursor = if (nextOffset < allChildren.size) {
            "$nextOffset:${System.currentTimeMillis() + 300_000L}:$scopeTag"
        } else {
            null
        }
        val canWriteGrant = grant.access == AndroidFolderGrant.ACCESS_READ_WRITE
        val canDeleteGrant = canWriteGrant && grant.allowDelete
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                entries = page.map { it.toEntryDto(canWriteGrant, canDeleteGrant) },
                nextCursor = nextCursor,
                truncated = nextCursor != null,
            ),
        )
    }

    private suspend fun handleStat(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        val treeUri = Uri.parse(grant.treeUri)
        val resolution = resolveNodeCheckingDuplicates(treeUri, path)
        if (resolution.isAmbiguous) {
            postError(peer, cmd.requestId, "CONFLICT", "Ambiguous duplicate entry name")
            return@withContext
        }
        val target = resolution.node
        if (target == null) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Entry not found")
            return@withContext
        }
        val canWriteGrant = grant.access == AndroidFolderGrant.ACCESS_READ_WRITE
        val canDeleteGrant = canWriteGrant && grant.allowDelete
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                entry = target.toEntryDto(canWriteGrant, canDeleteGrant),
            ),
        )
    }

    private suspend fun handleThumbnail(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        val treeUri = Uri.parse(grant.treeUri)
        val target = resolveNode(treeUri, path)
        if (target == null || target.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "File not found")
            return@withContext
        }
        if (!isVisualMime(target.mimeType)) {
            postError(peer, cmd.requestId, "UNSUPPORTED_MEDIA", "Thumbnails are only supported for images and videos")
            return@withContext
        }
        val maxSize = (cmd.maxSize ?: 256).coerceIn(64, 512)
        val bitmap = loadThumbnailBitmap(target.uri, maxSize)
        if (bitmap == null) {
            postError(peer, cmd.requestId, "UNSUPPORTED_MEDIA", "Could not generate thumbnail")
            return@withContext
        }
        val out = ByteArrayOutputStream()
        var quality = 80
        bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
        while (out.size() > RemoteFsApiClient.MAX_THUMBNAIL_BYTES && quality > 30) {
            out.reset()
            quality -= 15
            bitmap.compress(Bitmap.CompressFormat.JPEG, quality, out)
        }
        bitmap.recycle()
        val bytes = out.toByteArray()
        if (bytes.size > RemoteFsApiClient.MAX_THUMBNAIL_BYTES) {
            postError(peer, cmd.requestId, "LIMIT_EXCEEDED", "Thumbnail exceeds 256 KiB limit")
            return@withContext
        }
        val sha = java.security.MessageDigest.getInstance("SHA-256")
            .digest(bytes).joinToString("") { "%02x".format(it) }
        val upload = remoteFsApiClient.uploadAndroidRelayStream(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            requestId = cmd.requestId,
            contentType = "image/jpeg",
            expectedSizeBytes = bytes.size.toLong(),
            expectedSha256 = sha,
            openStream = { ByteArrayInputStream(bytes) },
        )
        if (upload !is W2ApiResult.Success) {
            postError(peer, cmd.requestId, "INTERNAL", "Failed to upload thumbnail")
        }
    }

    private suspend fun handleDownload(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        val treeUri = Uri.parse(grant.treeUri)
        val target = resolveNode(treeUri, path)
        if (target == null || target.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "File not found")
            return@withContext
        }
        val prepared = runCatching {
            contentResolver.openInputStream(target.uri)?.use { stream ->
                StreamingEngine.copyAndHash(stream, null)
            }
        }.getOrNull()
        if (prepared == null) {
            postError(peer, cmd.requestId, "UNAVAILABLE", "Cannot open authorized file")
            return@withContext
        }
        val upload = remoteFsApiClient.uploadAndroidRelayStream(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            requestId = cmd.requestId,
            contentType = "application/octet-stream",
            expectedSizeBytes = prepared.bytesTransferred,
            expectedSha256 = prepared.sha256Hex,
            openStream = {
                contentResolver.openInputStream(target.uri)
                    ?: throw IllegalStateException("Authorized file disappeared")
            },
        )
        if (upload !is W2ApiResult.Success) {
            postError(peer, cmd.requestId, "INTERNAL", "Failed to stream file to Mac")
        }
    }

    private suspend fun handleUpload(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
        requestDedupeKey: String,
        idempotencyDedupeKey: String?,
    ) = withContext(Dispatchers.IO) {
        if (grant.access != AndroidFolderGrant.ACCESS_READ_WRITE) {
            postError(peer, cmd.requestId, "DENIED", "Folder grant is read-only")
            return@withContext
        }
        if (path.isEmpty()) {
            postError(peer, cmd.requestId, "INVALID_REQUEST", "Target filename is required")
            return@withContext
        }
        val treeUri = Uri.parse(grant.treeUri)
        val parent = resolveNode(treeUri, path.dropLast(1))
        if (parent == null || !parent.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Parent directory not found")
            return@withContext
        }
        val requestedName = path.last()
        val existing = listChildren(treeUri, parent.docId).firstOrNull { it.name == requestedName }
        if (existing != null && cmd.overwrite != "rename") {
            postError(peer, cmd.requestId, "CONFLICT", "File already exists")
            return@withContext
        }

        stagingDir.mkdirs()
        val stagedPart = File(stagingDir, ".relay-${cmd.requestId}.part")
        try {
            val downloadResult = remoteFsApiClient.downloadAndroidRelayStream(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                requestId = cmd.requestId,
            ) { stream, contentLength, headerSha ->
                val expectedBytes = cmd.expectedSizeBytes ?: contentLength
                val expectedSha = cmd.expectedSha256 ?: headerSha
                val result = FileOutputStream(stagedPart).use { fos ->
                    StreamingEngine.copyAndHash(
                        input = stream,
                        output = fos,
                        totalBytes = expectedBytes,
                    )
                }
                if (expectedBytes != null && result.bytesTransferred != expectedBytes) {
                    throw IllegalStateException("Upload byte count mismatch")
                }
                if (expectedSha != null && !result.sha256Hex.equals(expectedSha, ignoreCase = true)) {
                    throw IllegalStateException("Upload SHA-256 mismatch")
                }
            }
            if (downloadResult !is W2ApiResult.Success) {
                postError(peer, cmd.requestId, "INTEGRITY_MISMATCH", "Upload stream failed verification")
                return@withContext
            }
            val publisher = SafTreeDestinationPublisher(contentResolver, treeUri)
            val publishResult = runCatching {
                publisher.publish(
                    stagedFile = stagedPart,
                    relativePath = path,
                    mimeType = null,
                )
            }
            if (!publishResult.isSuccess) {
                postError(peer, cmd.requestId, "INTERNAL", "Could not publish file into authorized folder")
                return@withContext
            }
            val resp = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                created = true,
            )
            recordDedupe(requestDedupeKey, idempotencyDedupeKey, resp)
            remoteFsApiClient.postAndroidCommandResponse(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                response = resp,
            )
        } finally {
            stagedPart.delete()
        }
    }

    private suspend fun handleMkdir(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
        requestDedupeKey: String,
        idempotencyDedupeKey: String?,
    ) = withContext(Dispatchers.IO) {
        if (grant.access != AndroidFolderGrant.ACCESS_READ_WRITE) {
            postError(peer, cmd.requestId, "DENIED", "Folder grant is read-only")
            return@withContext
        }
        if (path.isEmpty()) {
            postError(peer, cmd.requestId, "INVALID_REQUEST", "Directory name is required")
            return@withContext
        }
        val treeUri = Uri.parse(grant.treeUri)
        val parent = resolveNode(treeUri, path.dropLast(1))
        if (parent == null || !parent.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Parent directory not found")
            return@withContext
        }
        val dirName = path.last()
        val existing = listChildren(treeUri, parent.docId).firstOrNull { it.name == dirName }
        if (existing != null) {
            if (existing.isDirectory) {
                remoteFsApiClient.postAndroidCommandResponse(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    response = AndroidRemoteCommandResponseDto(
                        v = 1,
                        requestId = cmd.requestId,
                        ok = true,
                        created = false,
                    ),
                )
            } else {
                postError(peer, cmd.requestId, "CONFLICT", "A file with that name already exists")
            }
            return@withContext
        }
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parent.docId)
        val createdUri = runCatching {
            DocumentsContract.createDocument(
                contentResolver,
                parentUri,
                DocumentsContract.Document.MIME_TYPE_DIR,
                dirName,
            )
        }.getOrNull()
        if (createdUri == null) {
            postError(peer, cmd.requestId, "INTERNAL", "Failed to create directory")
            return@withContext
        }
        val resp = AndroidRemoteCommandResponseDto(
            v = 1,
            requestId = cmd.requestId,
            ok = true,
            created = true,
        )
        recordDedupe(requestDedupeKey, idempotencyDedupeKey, resp)
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = resp,
        )
    }

    private suspend fun handleRename(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
        requestDedupeKey: String,
        idempotencyDedupeKey: String?,
    ) = withContext(Dispatchers.IO) {
        if (grant.access != AndroidFolderGrant.ACCESS_READ_WRITE) {
            postError(peer, cmd.requestId, "DENIED", "Folder grant is read-only")
            return@withContext
        }
        val newName = cmd.newName
        if (path.isEmpty() || newName == null || !RemotePathValidator.isValidSegment(newName)) {
            postError(peer, cmd.requestId, "INVALID_REQUEST", "Valid target path and newName are required")
            return@withContext
        }
        val treeUri = Uri.parse(grant.treeUri)
        val parentRes = resolveNodeCheckingDuplicates(treeUri, path.dropLast(1))
        if (parentRes.isAmbiguous) {
            postError(peer, cmd.requestId, "CONFLICT", "Ambiguous duplicate entry name")
            return@withContext
        }
        val parent = parentRes.node
        if (parent == null || !parent.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Parent directory not found")
            return@withContext
        }
        val children = listChildren(treeUri, parent.docId)
        val matching = children.filter { it.name == path.last() }
        if (matching.size > 1) {
            postError(peer, cmd.requestId, "CONFLICT", "Ambiguous duplicate entry name")
            return@withContext
        }
        val target = matching.firstOrNull()
        if (target == null) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Entry not found")
            return@withContext
        }
        if (cmd.expectedModifiedAtEpochMs != null && target.modifiedAtEpochMs != cmd.expectedModifiedAtEpochMs) {
            postError(peer, cmd.requestId, "INVALID_STATE", "Item was modified; refresh and try again")
            return@withContext
        }
        if (children.any { it.name == newName }) {
            postError(peer, cmd.requestId, "CONFLICT", "An item named \"$newName\" already exists")
            return@withContext
        }
        if (target.flags != 0 && (target.flags and DocumentsContract.Document.FLAG_SUPPORTS_RENAME) == 0) {
            postError(peer, cmd.requestId, "DENIED", "Storage provider does not allow renaming this item")
            return@withContext
        }
        val renamedUri = runCatching {
            DocumentsContract.renameDocument(contentResolver, target.uri, newName)
        }.getOrNull()
        if (renamedUri == null) {
            postError(peer, cmd.requestId, "INTERNAL", "Failed to rename item")
            return@withContext
        }
        val resp = AndroidRemoteCommandResponseDto(v = 1, requestId = cmd.requestId, ok = true)
        recordDedupe(requestDedupeKey, idempotencyDedupeKey, resp)
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = resp,
        )
    }

    private suspend fun handleDelete(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
        requestDedupeKey: String,
        idempotencyDedupeKey: String?,
    ) = withContext(Dispatchers.IO) {
        if (grant.access != AndroidFolderGrant.ACCESS_READ_WRITE || !grant.allowDelete) {
            postError(peer, cmd.requestId, "DENIED", "Delete permission is disabled for this folder")
            return@withContext
        }
        if (path.isEmpty()) {
            postError(peer, cmd.requestId, "INVALID_REQUEST", "Cannot delete grant root")
            return@withContext
        }
        val treeUri = Uri.parse(grant.treeUri)
        val resolution = resolveNodeCheckingDuplicates(treeUri, path)
        if (resolution.isAmbiguous) {
            postError(peer, cmd.requestId, "CONFLICT", "Ambiguous duplicate entry name")
            return@withContext
        }
        val target = resolution.node
        if (target == null) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Entry not found")
            return@withContext
        }
        if (cmd.expectedModifiedAtEpochMs != null && target.modifiedAtEpochMs != cmd.expectedModifiedAtEpochMs) {
            postError(peer, cmd.requestId, "INVALID_STATE", "Item was modified; refresh and try again")
            return@withContext
        }
        if (target.flags != 0 && (target.flags and DocumentsContract.Document.FLAG_SUPPORTS_DELETE) == 0) {
            postError(peer, cmd.requestId, "DENIED", "Storage provider does not allow deleting this item")
            return@withContext
        }
        if (target.isDirectory && listChildren(treeUri, target.docId).isNotEmpty()) {
            postError(peer, cmd.requestId, "CONFLICT", "Directory is not empty")
            return@withContext
        }
        val deleted = runCatching { DocumentsContract.deleteDocument(contentResolver, target.uri) }.getOrDefault(false)
        if (!deleted) {
            postError(peer, cmd.requestId, "INTERNAL", "Failed to delete item")
            return@withContext
        }
        val resp = AndroidRemoteCommandResponseDto(v = 1, requestId = cmd.requestId, ok = true)
        recordDedupe(requestDedupeKey, idempotencyDedupeKey, resp)
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = resp,
        )
    }

    private fun recordDedupe(
        requestDedupeKey: String,
        idempotencyDedupeKey: String?,
        response: AndroidRemoteCommandResponseDto,
    ) {
        synchronized(dedupeLock) {
            if (handledDedupeKeys.size >= 256) {
                val oldest = handledDedupeKeys.keys.firstOrNull()
                if (oldest != null) handledDedupeKeys.remove(oldest)
            }
            handledDedupeKeys[requestDedupeKey] = response
            if (idempotencyDedupeKey != null) {
                handledDedupeKeys[idempotencyDedupeKey] = response
            }
        }
    }

    private fun cursorScopeTag(
        pairId: String,
        grantId: String,
        path: List<String>,
        query: String?,
        children: List<SafDocNode>,
    ): String {
        val digest = MessageDigest.getInstance("SHA-256")
        digest.update("${pairId.lowercase()}|${grantId.lowercase()}|${path.joinToString("/")}|${query.orEmpty()}|${children.size}".toByteArray(Charsets.UTF_8))
        children.forEach { node ->
            digest.update("|${node.name}:${node.sizeBytes}:${node.modifiedAtEpochMs}".toByteArray(Charsets.UTF_8))
        }
        return digest.digest()
            .take(8)
            .joinToString("") { "%02x".format(it) }
    }

    private fun parseCursorOffset(cursor: String?, expectedScopeTag: String): Int? {
        if (cursor == null) return 0
        val parts = cursor.split(':')
        if (parts.size != 3) return null
        val offset = parts[0].toIntOrNull() ?: return null
        val expiresAt = parts[1].toLongOrNull() ?: return null
        if (System.currentTimeMillis() > expiresAt) return null
        if (parts[2] != expectedScopeTag) return null
        return offset
    }

    private suspend fun postError(
        peer: AuthenticatedPeerConnection,
        requestId: String,
        code: String,
        message: String,
    ) {
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = requestId,
                ok = false,
                errorCode = code,
                errorMessage = message,
            ),
        )
    }

    private data class NodeResolution(
        val node: SafDocNode? = null,
        val isAmbiguous: Boolean = false,
    )

    private fun resolveNodeCheckingDuplicates(treeUri: Uri, path: List<String>): NodeResolution {
        var currentDocId = DocumentsContract.getTreeDocumentId(treeUri)
        var currentNode = queryNode(treeUri, currentDocId) ?: return NodeResolution()
        for (segment in path) {
            if (!currentNode.isDirectory) return NodeResolution()
            val matches = listChildren(treeUri, currentDocId).filter { it.name == segment }
            if (matches.size > 1) return NodeResolution(isAmbiguous = true)
            val child = matches.firstOrNull() ?: return NodeResolution()
            currentDocId = child.docId
            currentNode = child
        }
        return NodeResolution(node = currentNode)
    }

    private fun resolveNode(treeUri: Uri, path: List<String>): SafDocNode? =
        resolveNodeCheckingDuplicates(treeUri, path).node

    private fun queryNode(treeUri: Uri, docId: String): SafDocNode? {
        val docUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_FLAGS,
        )
        return contentResolver.query(docUri, projection, null, null, null)?.use { cursor ->
            if (!cursor.moveToFirst()) return@use null
            readCursorRow(treeUri, cursor)
        }
    }

    private fun listChildren(treeUri: Uri, parentDocId: String): List<SafDocNode> {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        val projection = arrayOf(
            DocumentsContract.Document.COLUMN_DOCUMENT_ID,
            DocumentsContract.Document.COLUMN_DISPLAY_NAME,
            DocumentsContract.Document.COLUMN_MIME_TYPE,
            DocumentsContract.Document.COLUMN_SIZE,
            DocumentsContract.Document.COLUMN_LAST_MODIFIED,
            DocumentsContract.Document.COLUMN_FLAGS,
        )
        val results = mutableListOf<SafDocNode>()
        contentResolver.query(childrenUri, projection, null, null, null)?.use { cursor ->
            while (cursor.moveToNext()) {
                readCursorRow(treeUri, cursor)?.let { results += it }
            }
        }
        return results
    }

    private fun readCursorRow(treeUri: Uri, cursor: android.database.Cursor): SafDocNode? {
        val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
        val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
        val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
        val sizeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_SIZE)
        val modIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_LAST_MODIFIED)
        val flagsIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_FLAGS)
        if (idIdx < 0 || nameIdx < 0) return null
        val docId = cursor.getString(idIdx) ?: return null
        val name = cursor.getString(nameIdx) ?: return null
        val mime = if (mimeIdx >= 0) cursor.getString(mimeIdx) else null
        val isDir = mime == DocumentsContract.Document.MIME_TYPE_DIR
        val size = if (!isDir && sizeIdx >= 0 && !cursor.isNull(sizeIdx)) cursor.getLong(sizeIdx).coerceAtLeast(0L) else 0L
        val mod = if (modIdx >= 0 && !cursor.isNull(modIdx)) cursor.getLong(modIdx).coerceAtLeast(0L) else 0L
        val flags = if (flagsIdx >= 0 && !cursor.isNull(flagsIdx)) cursor.getInt(flagsIdx) else 0
        return SafDocNode(
            docId = docId,
            uri = DocumentsContract.buildDocumentUriUsingTree(treeUri, docId),
            name = name,
            mimeType = if (isDir) null else mime,
            isDirectory = isDir,
            sizeBytes = size,
            modifiedAtEpochMs = mod,
            flags = flags,
        )
    }

    private fun SafDocNode.toEntryDto(canWriteGrant: Boolean, canDeleteGrant: Boolean): RemoteEntryDto = RemoteEntryDto(
        name = name,
        kind = if (isDirectory) "directory" else "file",
        sizeBytes = if (isDirectory) 0L else sizeBytes,
        modifiedAtEpochMs = modifiedAtEpochMs,
        mimeType = mimeType,
        canRead = true,
        canWrite = canWriteGrant,
        canDelete = canDeleteGrant,
        hasThumbnail = !isDirectory && isVisualMime(mimeType),
    )

    private fun isVisualMime(mime: String?): Boolean {
        val lower = mime?.lowercase() ?: return false
        return lower.startsWith("image/") || lower.startsWith("video/")
    }

    private suspend fun handleSharedStorageCommand(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        if (!SharedStorageAccessPolicy.isSharedStorageOptInSupported() ||
            !SharedStorageAccessPolicy.hasSystemAllFilesAccess()
        ) {
            postError(peer, cmd.requestId, "DENIED", "Full Shared Storage permission is not active")
            return@withContext
        }
        @Suppress("DEPRECATION")
        val rootDir = android.os.Environment.getExternalStorageDirectory()
        val target = SharedStorageAccessPolicy.resolveSafeDescendant(rootDir, path)
        if (target == null) {
            postError(peer, cmd.requestId, "DENIED", "Path is excluded or outside authorized storage")
            return@withContext
        }
        val canWriteGrant = grant.access == AndroidFolderGrant.ACCESS_READ_WRITE &&
            RemoteFsSecurityGate.isRemoteMutationsEnabled()
        val canDeleteGrant = canWriteGrant && grant.allowDelete
        when (cmd.op) {
            "list" -> {
                if (!target.isDirectory) {
                    postError(peer, cmd.requestId, "NOT_FOUND", "Directory not found")
                    return@withContext
                }
                val queryFilter = cmd.query?.trim()?.takeIf { it.isNotEmpty() }
                val children = (target.listFiles()?.toList().orEmpty())
                    .filter { child ->
                        val childPath = path + child.name
                        SharedStorageAccessPolicy.resolveSafeDescendant(rootDir, childPath) != null &&
                            (queryFilter == null || child.name.contains(queryFilter, ignoreCase = true))
                    }
                    .sortedWith(compareBy<File>({ !it.isDirectory }, { it.name.lowercase() }))
                val limit = (cmd.limit ?: 100).coerceIn(1, 500)
                val page = children.take(limit)
                remoteFsApiClient.postAndroidCommandResponse(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    response = AndroidRemoteCommandResponseDto(
                        v = 1,
                        requestId = cmd.requestId,
                        ok = true,
                        entries = page.map { file ->
                            RemoteEntryDto(
                                name = file.name,
                                kind = if (file.isDirectory) "directory" else "file",
                                sizeBytes = if (file.isDirectory) 0L else file.length(),
                                modifiedAtEpochMs = file.lastModified(),
                                mimeType = null,
                                canRead = true,
                                canWrite = canWriteGrant,
                                canDelete = canDeleteGrant,
                                hasThumbnail = false,
                            )
                        },
                        truncated = children.size > page.size,
                    ),
                )
            }
            "stat" -> {
                remoteFsApiClient.postAndroidCommandResponse(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    response = AndroidRemoteCommandResponseDto(
                        v = 1,
                        requestId = cmd.requestId,
                        ok = true,
                        entry = RemoteEntryDto(
                            name = target.name.ifBlank { grant.name },
                            kind = if (target.isDirectory) "directory" else "file",
                            sizeBytes = if (target.isDirectory) 0L else target.length(),
                            modifiedAtEpochMs = target.lastModified(),
                            mimeType = null,
                            canRead = true,
                            canWrite = canWriteGrant,
                            canDelete = canDeleteGrant,
                            hasThumbnail = false,
                        ),
                    ),
                )
            }
            "download" -> sharedStreamBudget.withStreamPermit(peer.pairId) {
                if (!target.isFile) {
                    postError(peer, cmd.requestId, "NOT_FOUND", "File not found")
                    return@withStreamPermit
                }
                val prepared = runCatching {
                    target.inputStream().use { stream ->
                        StreamingEngine.copyAndHash(stream, null)
                    }
                }.getOrNull()
                if (prepared == null) {
                    postError(peer, cmd.requestId, "UNAVAILABLE", "Cannot open authorized file")
                    return@withStreamPermit
                }
                val upload = remoteFsApiClient.uploadAndroidRelayStream(
                    host = peer.host,
                    port = peer.port,
                    expectedSpki = peer.spkiSha256,
                    bearerToken = peer.bearerToken,
                    requestId = cmd.requestId,
                    contentType = "application/octet-stream",
                    expectedSizeBytes = prepared.bytesTransferred,
                    expectedSha256 = prepared.sha256Hex,
                    openStream = { target.inputStream() },
                )
                if (upload !is W2ApiResult.Success) {
                    postError(peer, cmd.requestId, "INTERNAL", "Failed to stream file to Mac")
                }
            }
            "thumbnail" -> postError(peer, cmd.requestId, "NOT_FOUND", "Thumbnail unavailable")
            else -> postError(peer, cmd.requestId, "DENIED", "Remote mutations are disabled until Phase 3/4 acceptance")
        }
    }

    private fun loadThumbnailBitmap(uri: Uri, maxSize: Int): Bitmap? {
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            runCatching {
                return contentResolver.loadThumbnail(uri, Size(maxSize, maxSize), null)
            }
        }
        return runCatching {
            val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
            contentResolver.openInputStream(uri)?.use { BitmapFactory.decodeStream(it, null, opts) }
        }.getOrNull()
    }
}
