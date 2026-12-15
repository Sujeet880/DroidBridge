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
import com.droidbridge.android.network.api.RemoteFsApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.AndroidRemoteCommandDto
import com.droidbridge.android.network.protocol.AndroidRemoteCommandResponseDto
import com.droidbridge.android.network.protocol.RemoteEntryDto
import com.droidbridge.android.network.protocol.RemotePathValidator
import com.droidbridge.android.transfer.SafTreeDestinationPublisher
import com.droidbridge.android.transfer.StreamingEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.FileOutputStream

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
) {
    private val contentResolver: ContentResolver = context.applicationContext.contentResolver

    suspend fun syncGrantsForPeer(peer: AuthenticatedPeerConnection): Boolean {
        if (!peer.supportsRemoteFs) return false
        val grants = grantStore.grantsForPair(peer.pairId).map { it.toDto() }
        return remoteFsApiClient.syncAndroidGrants(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            grants = grants,
        ) is W2ApiResult.Success
    }

    suspend fun pollAndHandleOnce(
        peer: AuthenticatedPeerConnection,
        waitMs: Long = 15_000L,
    ) {
        if (!peer.supportsRemoteFs) return
        val result = remoteFsApiClient.pollAndroidRequests(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            waitMs = waitMs,
        )
        if (result !is W2ApiResult.Success) return
        for (cmd in result.data.requests) {
            handleCommand(peer, cmd)
        }
    }

    internal suspend fun handleCommand(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
    ) {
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

        when (cmd.op) {
            "list" -> handleList(peer, cmd, grant, path)
            "stat" -> handleStat(peer, cmd, grant, path)
            "thumbnail" -> handleThumbnail(peer, cmd, grant, path)
            "download" -> handleDownload(peer, cmd, grant, path)
            "upload" -> handleUpload(peer, cmd, grant, path)
            "mkdir" -> handleMkdir(peer, cmd, grant, path)
            else -> postError(peer, cmd.requestId, "INVALID_REQUEST", "Unsupported operation")
        }
    }

    private suspend fun handleList(
        peer: AuthenticatedPeerConnection,
        cmd: AndroidRemoteCommandDto,
        grant: AndroidFolderGrant,
        path: List<String>,
    ) = withContext(Dispatchers.IO) {
        val treeUri = Uri.parse(grant.treeUri)
        val target = resolveNode(treeUri, path)
        if (target == null || !target.isDirectory) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Directory not found")
            return@withContext
        }
        val allChildren = listChildren(treeUri, target.docId)
            .sortedWith(compareBy<SafDocNode>({ !it.isDirectory }, { it.name.lowercase() }))
        val offset = cmd.cursor?.toIntOrNull()?.coerceAtLeast(0) ?: 0
        val limit = (cmd.limit ?: 100).coerceIn(1, 500)
        val page = allChildren.drop(offset).take(limit)
        val nextOffset = offset + page.size
        val nextCursor = if (nextOffset < allChildren.size) nextOffset.toString() else null
        val canWriteGrant = grant.access == AndroidFolderGrant.ACCESS_READ_WRITE
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                entries = page.map { it.toEntryDto(canWriteGrant) },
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
        val target = resolveNode(treeUri, path)
        if (target == null) {
            postError(peer, cmd.requestId, "NOT_FOUND", "Entry not found")
            return@withContext
        }
        val canWriteGrant = grant.access == AndroidFolderGrant.ACCESS_READ_WRITE
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                entry = target.toEntryDto(canWriteGrant),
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
            remoteFsApiClient.postAndroidCommandResponse(
                host = peer.host,
                port = peer.port,
                expectedSpki = peer.spkiSha256,
                bearerToken = peer.bearerToken,
                response = AndroidRemoteCommandResponseDto(
                    v = 1,
                    requestId = cmd.requestId,
                    ok = true,
                    created = true,
                ),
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
        remoteFsApiClient.postAndroidCommandResponse(
            host = peer.host,
            port = peer.port,
            expectedSpki = peer.spkiSha256,
            bearerToken = peer.bearerToken,
            response = AndroidRemoteCommandResponseDto(
                v = 1,
                requestId = cmd.requestId,
                ok = true,
                created = true,
            ),
        )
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

    private fun resolveNode(treeUri: Uri, path: List<String>): SafDocNode? {
        var currentDocId = DocumentsContract.getTreeDocumentId(treeUri)
        var currentNode = queryNode(treeUri, currentDocId) ?: return null
        for (segment in path) {
            if (!currentNode.isDirectory) return null
            val child = listChildren(treeUri, currentDocId).firstOrNull { it.name == segment }
                ?: return null
            currentDocId = child.docId
            currentNode = child
        }
        return currentNode
    }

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

    private fun SafDocNode.toEntryDto(canWriteGrant: Boolean): RemoteEntryDto = RemoteEntryDto(
        name = name,
        kind = if (isDirectory) "directory" else "file",
        sizeBytes = if (isDirectory) 0L else sizeBytes,
        modifiedAtEpochMs = modifiedAtEpochMs,
        mimeType = mimeType,
        canRead = true,
        canWrite = canWriteGrant,
        hasThumbnail = !isDirectory && isVisualMime(mimeType),
    )

    private fun isVisualMime(mime: String?): Boolean {
        val lower = mime?.lowercase() ?: return false
        return lower.startsWith("image/") || lower.startsWith("video/")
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
