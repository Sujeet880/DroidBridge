package com.droidbridge.android.transfer

import android.content.ContentResolver
import android.content.ContentValues
import android.os.Build
import android.os.Environment
import android.os.StatFs
import android.provider.MediaStore
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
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
}

/**
 * Publishes verified staged files into a target directory without overwriting existing files.
 */
class DirectoryDestinationPublisher(
    private val rootDir: File,
) : DestinationPublisher {

    override fun publish(
        stagedFile: File,
        relativePath: List<String>,
        mimeType: String?,
    ): String {
        SafePathValidator.validateRelativePath(relativePath)
        val rootCanonical = rootDir.canonicalFile
        var targetDir = rootCanonical
        for (i in 0 until relativePath.size - 1) {
            targetDir = File(targetDir, relativePath[i])
        }
        targetDir.mkdirs()
        if (!targetDir.canonicalPath.startsWith(rootCanonical.path)) {
            throw UnsafePathException("Path escapes target directory")
        }

        val desiredName = relativePath.last()
        val finalFile = resolveNonCollidingFile(targetDir, desiredName)
        if (!stagedFile.renameTo(finalFile)) {
            FileInputStream(stagedFile).use { input ->
                FileOutputStream(finalFile).use { output ->
                    input.copyTo(output, StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                }
            }
            stagedFile.delete()
        }
        return finalFile.absolutePath
    }

    companion object {
        fun resolveNonCollidingFile(dir: File, desiredName: String): File {
            var candidate = File(dir, desiredName)
            if (!candidate.exists()) return candidate

            val dotIndex = desiredName.lastIndexOf('.')
            val base = if (dotIndex > 0) desiredName.substring(0, dotIndex) else desiredName
            val ext = if (dotIndex > 0) desiredName.substring(dotIndex) else ""

            var counter = 1
            while (candidate.exists()) {
                candidate = File(dir, "$base ($counter)$ext")
                counter++
            }
            return candidate
        }
    }
}

/**
 * Publishes verified staged files to Android MediaStore Downloads on API 29+.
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
                }
            }
            val doneValues = ContentValues().apply {
                put(MediaStore.Downloads.IS_PENDING, 0)
            }
            contentResolver.update(uri, doneValues, null, null)
            stagedFile.delete()
            uri.toString()
        } catch (t: Throwable) {
            contentResolver.delete(uri, null, null)
            throw t
        }
    }
}

/**
 * Stages incoming streams to private temporary files, verifies exact byte length and SHA-256,
 * enforces storage checks, and cleans up partial files on any failure or cancellation.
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
                val available = availableBytesProvider()
                if (available < expectedSizeBytes) {
                    throw InsufficientStorageException(
                        "Need $expectedSizeBytes bytes, only $available bytes available",
                    )
                }
            }

            val streamResult = FileOutputStream(tempFile).use { out ->
                StreamingEngine.copyAndHash(
                    input = input,
                    output = out,
                    totalBytes = expectedSizeBytes,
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
}
