package com.droidbridge.android.transfer

import android.content.ContentResolver
import android.content.ContentValues
import android.net.Uri
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.DocumentsContract
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.nio.file.Files
import java.util.UUID

object SafePathValidator {
    const val MAX_DEPTH = 32

    fun validateRelativePath(segments: List<String>) {
        if (segments.isEmpty()) throw UnsafePathException("Path cannot be empty")
        if (segments.size > MAX_DEPTH) throw UnsafePathException("Path exceeds max depth of $MAX_DEPTH")
        for (segment in segments) {
            if (segment.isEmpty() || segment == "." || segment == "..") {
                throw UnsafePathException("Unsafe path segment: '$segment'")
            }
            if (segment.contains('/') || segment.contains('\\') || segment.contains('\u0000')) {
                throw UnsafePathException("Illegal character in path segment")
            }
            if (segment.any { it.code < 0x20 }) {
                throw UnsafePathException("Control character in path segment")
            }
        }
    }

    fun sanitizeLeafName(rawName: String): String {
        val cleaned = rawName
            .replace('/', '_')
            .replace('\\', '_')
            .replace("\u0000", "")
            .trim()
        return if (cleaned.isEmpty() || cleaned == "." || cleaned == "..") "file" else cleaned
    }
}

interface DestinationPublisher {
    fun publish(
        stagedFile: File,
        relativePath: List<String>,
        mimeType: String?,
    ): String

    fun availableDestinationBytes(): Long? = null
}

/**
 * Publishes verified staged files into a target directory without symlinks, path escape,
 * concurrent filename races, or incomplete destination leftovers.
 */
class DirectoryDestinationPublisher(
    private val rootDir: File,
) : DestinationPublisher {

    private val publishLock = Any()

    override fun availableDestinationBytes(): Long? {
        rootDir.mkdirs()
        return runCatching { StatFs(rootDir.absolutePath).availableBytes }.getOrNull()
    }

    override fun publish(
        stagedFile: File,
        relativePath: List<String>,
        mimeType: String?,
    ): String {
        SafePathValidator.validateRelativePath(relativePath)
        synchronized(publishLock) {
            rootDir.mkdirs()
            val rootCanonical = rootDir.canonicalFile
            val rootPath = rootCanonical.toPath()
            if (Files.isSymbolicLink(rootDir.toPath()) || Files.isSymbolicLink(rootPath)) {
                throw UnsafePathException("Destination root cannot be a symbolic link")
            }

            var current = rootDir
            for (i in 0 until relativePath.size - 1) {
                current = File(current, relativePath[i])
                if (current.exists() && Files.isSymbolicLink(current.toPath())) {
                    throw UnsafePathException("Symlink traversal rejected at ${relativePath[i]}")
                }
                if (!current.exists() && !current.mkdir()) {
                    throw IllegalStateException("Unable to create directory ${relativePath[i]}")
                }
                if (Files.isSymbolicLink(current.toPath())) {
                    throw UnsafePathException("Symlink traversal rejected at ${relativePath[i]}")
                }
                val currentPath = current.canonicalFile.toPath()
                if (!currentPath.startsWith(rootPath)) {
                    throw UnsafePathException("Path escapes target directory")
                }
            }

            val desiredName = relativePath.last()
            val finalFile = reserveNonCollidingFileLocked(current, desiredName, rootPath)
            try {
                // Atomic/clean move when on same filesystem; otherwise stream and rollback on failure
                finalFile.delete()
                if (!stagedFile.renameTo(finalFile)) {
                    FileInputStream(stagedFile).use { input ->
                        FileOutputStream(finalFile).use { output ->
                            input.copyTo(output, StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                        }
                    }
                    stagedFile.delete()
                }
                return finalFile.absolutePath
            } catch (t: Throwable) {
                if (finalFile.exists()) {
                    finalFile.delete()
                }
                throw t
            }
        }
    }

    companion object {
        internal fun reserveNonCollidingFileLocked(
            dir: File,
            desiredName: String,
            rootPath: java.nio.file.Path,
        ): File {
            val dotIndex = desiredName.lastIndexOf('.')
            val base = if (dotIndex > 0) desiredName.substring(0, dotIndex) else desiredName
            val ext = if (dotIndex > 0) desiredName.substring(dotIndex) else ""

            var counter = 0
            while (true) {
                val candidateName = if (counter == 0) desiredName else "$base ($counter)$ext"
                val candidate = File(dir, candidateName)
                if (candidate.exists() && Files.isSymbolicLink(candidate.toPath())) {
                    counter++
                    continue
                }
                if (!candidate.canonicalFile.toPath().startsWith(rootPath)) {
                    throw UnsafePathException("Candidate destination escapes target directory")
                }
                if (candidate.createNewFile()) {
                    return candidate
                }
                counter++
            }
        }
    }
}

/**
 * Publishes verified staged files to Android MediaStore Downloads on API 29+.
 * Verifies update row count and rolls back pending entries on any failure.
 */
class MediaStoreDownloadsPublisher(
    private val contentResolver: ContentResolver,
) : DestinationPublisher {

    override fun publish(
        stagedFile: File,
        relativePath: List<String>,
        mimeType: String?,
    ): String {
        SafePathValidator.validateRelativePath(relativePath)
        if (Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) {
            throw UnsupportedOperationException("MediaStore Downloads requires API 29+; use SAF on API 26-28")
        }
        val subPath = if (relativePath.size > 1) {
            Environment.DIRECTORY_DOWNLOADS + "/DroidBridge/" +
                relativePath.dropLast(1).joinToString("/")
        } else {
            Environment.DIRECTORY_DOWNLOADS + "/DroidBridge"
        }
        val values = ContentValues().apply {
            put(MediaStore.Downloads.DISPLAY_NAME, relativePath.last())
            put(MediaStore.Downloads.MIME_TYPE, mimeType ?: "application/octet-stream")
            put(MediaStore.Downloads.RELATIVE_PATH, subPath)
            put(MediaStore.Downloads.IS_PENDING, 1)
        }
        val uri = contentResolver.insert(MediaStore.Downloads.EXTERNAL_CONTENT_URI, values)
            ?: throw IllegalStateException("Failed to create MediaStore download entry")
        return try {
            val out = contentResolver.openOutputStream(uri)
                ?: throw IllegalStateException("Failed to open MediaStore output stream")
            out.use { output ->
                FileInputStream(stagedFile).use { input ->
                    input.copyTo(output, StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                    output.flush()
                }
            }
            val doneValues = ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            val updatedRows = contentResolver.update(uri, doneValues, null, null)
            if (updatedRows <= 0) {
                throw IllegalStateException("MediaStore pending finalization updated 0 rows")
            }
            stagedFile.delete()
            uri.toString()
        } catch (t: Throwable) {
            runCatching { contentResolver.delete(uri, null, null) }
            throw t
        }
    }
}

/**
 * User-authorized Storage Access Framework (SAF) tree publisher for API 26+ (including API 26-28)
 * without broad storage permissions.
 */
class SafTreeDestinationPublisher(
    private val contentResolver: ContentResolver,
    private val treeUri: Uri,
) : DestinationPublisher {

    private val publishLock = Any()

    override fun publish(
        stagedFile: File,
        relativePath: List<String>,
        mimeType: String?,
    ): String {
        SafePathValidator.validateRelativePath(relativePath)
        synchronized(publishLock) {
            var currentDocId = DocumentsContract.getTreeDocumentId(treeUri)
            for (i in 0 until relativePath.size - 1) {
                currentDocId = getOrCreateChildDirectory(currentDocId, relativePath[i])
            }
            val existingNames = listChildDisplayNames(currentDocId)
            val nonCollidingName = resolveUniqueName(relativePath.last(), existingNames)
            val parentDocUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, currentDocId)
            val createdUri = DocumentsContract.createDocument(
                contentResolver,
                parentDocUri,
                mimeType ?: "application/octet-stream",
                nonCollidingName,
            ) ?: throw IllegalStateException("Failed to create SAF document")

            return try {
                val out = contentResolver.openOutputStream(createdUri)
                    ?: throw IllegalStateException("Failed to open SAF output stream")
                out.use { output ->
                    FileInputStream(stagedFile).use { input ->
                        input.copyTo(output, StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                        output.flush()
                    }
                }
                stagedFile.delete()
                createdUri.toString()
            } catch (t: Throwable) {
                runCatching { DocumentsContract.deleteDocument(contentResolver, createdUri) }
                throw t
            }
        }
    }

    private fun getOrCreateChildDirectory(parentDocId: String, name: String): String {
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        contentResolver.query(
            childrenUri,
            arrayOf(
                DocumentsContract.Document.COLUMN_DOCUMENT_ID,
                DocumentsContract.Document.COLUMN_DISPLAY_NAME,
                DocumentsContract.Document.COLUMN_MIME_TYPE,
            ),
            null,
            null,
            null,
        )?.use { cursor ->
            val idIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DOCUMENT_ID)
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            val mimeIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_MIME_TYPE)
            while (cursor.moveToNext()) {
                if (idIdx >= 0 && nameIdx >= 0 && mimeIdx >= 0) {
                    val docName = cursor.getString(nameIdx)
                    val docMime = cursor.getString(mimeIdx)
                    if (docName == name && docMime == DocumentsContract.Document.MIME_TYPE_DIR) {
                        return cursor.getString(idIdx)
                    }
                }
            }
        }
        val parentUri = DocumentsContract.buildDocumentUriUsingTree(treeUri, parentDocId)
        val createdDir = DocumentsContract.createDocument(
            contentResolver,
            parentUri,
            DocumentsContract.Document.MIME_TYPE_DIR,
            name,
        ) ?: throw IllegalStateException("Unable to create SAF directory $name")
        return DocumentsContract.getDocumentId(createdDir)
    }

    private fun listChildDisplayNames(parentDocId: String): Set<String> {
        val names = HashSet<String>()
        val childrenUri = DocumentsContract.buildChildDocumentsUriUsingTree(treeUri, parentDocId)
        contentResolver.query(
            childrenUri,
            arrayOf(DocumentsContract.Document.COLUMN_DISPLAY_NAME),
            null,
            null,
            null,
        )?.use { cursor ->
            val nameIdx = cursor.getColumnIndex(DocumentsContract.Document.COLUMN_DISPLAY_NAME)
            while (cursor.moveToNext()) {
                if (nameIdx >= 0 && !cursor.isNull(nameIdx)) {
                    names.add(cursor.getString(nameIdx))
                }
            }
        }
        return names
    }

    private fun resolveUniqueName(desiredName: String, existing: Set<String>): String {
        if (desiredName !in existing) return desiredName
        val dotIndex = desiredName.lastIndexOf('.')
        val base = if (dotIndex > 0) desiredName.substring(0, dotIndex) else desiredName
        val ext = if (dotIndex > 0) desiredName.substring(dotIndex) else ""
        var counter = 1
        while (true) {
            val candidate = "$base ($counter)$ext"
            if (candidate !in existing) return candidate
            counter++
        }
    }
}

/**
 * Stages incoming streams to private temporary files, enforces exact byte limits during streaming,
 * verifies SHA-256, checks staging & destination storage, and cleans up abandoned/failed staging files.
 */
class ReceivingStorageManager(
    private val stagingDir: File,
    private val publisher: DestinationPublisher,
    private val availableBytesProvider: () -> Long = {
        stagingDir.mkdirs()
        StatFs(stagingDir.absolutePath).availableBytes
    },
) {
    suspend fun receiveAndPublish(
        input: InputStream,
        relativePath: List<String>,
        expectedSizeBytes: Long?,
        expectedSha256Hex: String,
        mimeType: String? = null,
        onProgress: ((StreamProgress) -> Unit)? = null,
    ): Result<String> = withContext(Dispatchers.IO) {
        val tempFile = File(stagingDir, ".recv-${UUID.randomUUID()}.part")
        try {
            SafePathValidator.validateRelativePath(relativePath)
            stagingDir.mkdirs()

            if (expectedSizeBytes != null) {
                if (expectedSizeBytes < 0L) {
                    throw IntegrityVerificationException("Negative expected file size")
                }
                val stagingAvailable = availableBytesProvider()
                if (stagingAvailable < expectedSizeBytes) {
                    throw InsufficientStorageException(
                        "Insufficient staging space: need $expectedSizeBytes, have $stagingAvailable",
                    )
                }
                val destAvailable = publisher.availableDestinationBytes()
                if (destAvailable != null && destAvailable < expectedSizeBytes) {
                    throw InsufficientStorageException(
                        "Insufficient destination space: need $expectedSizeBytes, have $destAvailable",
                    )
                }
            }

            val streamResult = FileOutputStream(tempFile).use { out ->
                StreamingEngine.copyAndHash(
                    input = input,
                    output = out,
                    totalBytes = expectedSizeBytes,
                    maxBytes = expectedSizeBytes,
                    onProgress = onProgress,
                )
            }

            if (expectedSizeBytes != null && streamResult.bytesTransferred != expectedSizeBytes) {
                throw IntegrityVerificationException(
                    "Expected $expectedSizeBytes bytes, received ${streamResult.bytesTransferred}",
                )
            }
            if (!streamResult.sha256Hex.equals(expectedSha256Hex, ignoreCase = false)) {
                throw IntegrityVerificationException("SHA-256 verification failed")
            }

            val publishedLocation = publisher.publish(tempFile, relativePath, mimeType)
            Result.success(publishedLocation)
        } catch (t: Throwable) {
            if (tempFile.exists()) {
                tempFile.delete()
            }
            Result.failure(t)
        }
    }

    /**
     * Safely cleans abandoned app-owned `.recv-*.part` / `.prep-*.part` staging files
     * while preserving [activeStagingNames] and never touching unrelated files.
     */
    fun cleanupAbandonedStagingFiles(activeStagingNames: Set<String> = emptySet()): Int {
        if (!stagingDir.exists()) return 0
        var removed = 0
        stagingDir.listFiles()?.forEach { file ->
            val name = file.name
            val isAppOwnedPart = file.isFile &&
                (name.startsWith(".recv-") || name.startsWith(".prep-")) &&
                name.endsWith(".part")
            if (isAppOwnedPart && name !in activeStagingNames) {
                if (file.delete()) removed++
            }
        }
        return removed
    }
}
