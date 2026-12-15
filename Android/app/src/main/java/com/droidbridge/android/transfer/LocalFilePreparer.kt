package com.droidbridge.android.transfer

import android.content.ContentResolver
import android.net.Uri
import android.os.StatFs
import com.droidbridge.android.data.UriFileMetadataReader
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.io.File
import java.io.FileInputStream
import java.io.FileOutputStream
import java.io.InputStream
import java.util.UUID

data class PreparedLocalFile(
    val id: String,
    val sourceUri: Uri?,
    val stagedFile: File?,
    val relativePath: List<String>,
    val displayName: String,
    val sizeBytes: Long,
    val sha256Hex: String,
    val mimeType: String?,
)

/**
 * Prepares SAF / ContentResolver URIs for transfer:
 * - Precomputes exact Long size and SHA-256 using bounded streaming
 * - Stages unknown-length or non-repeatable sources to private stagingDir
 * - Verifies source has not changed between preparation and streaming
 */
class LocalFilePreparer(
    private val contentResolver: ContentResolver,
    private val stagingDir: File,
) {
    suspend fun prepareFiles(
        uris: List<Uri>,
        forceStageUnknownLength: Boolean = true,
    ): Result<List<PreparedLocalFile>> = withContext(Dispatchers.IO) {
        val prepared = mutableListOf<PreparedLocalFile>()
        try {
            for (uri in uris) {
                val item = UriFileMetadataReader.readMetadata(contentResolver, uri).getOrThrow()
                val safeName = SafePathValidator.sanitizeLeafName(item.displayName)
                val isTransientShareUri = uri.authority?.contains("media", ignoreCase = true) == false &&
                    uri.authority?.contains("com.android.externalstorage", ignoreCase = true) == false &&
                    (item.sizeBytes != null && item.sizeBytes in 0L..(64L * 1024L * 1024L))
                val needsStaging = forceStageUnknownLength &&
                    (item.sizeBytes == null || item.sizeBytes < 0L || isTransientShareUri)

                val result = if (needsStaging) {
                    stageAndHash(uri, item.sizeBytes)
                } else {
                    val stream = contentResolver.openInputStream(uri)
                        ?: throw IllegalStateException("Cannot open source URI: $safeName")
                    val hashRes = stream.use { StreamingEngine.copyAndHash(it, null, item.sizeBytes) }
                    if (item.sizeBytes != null && hashRes.bytesTransferred != item.sizeBytes) {
                        throw SourceChangedException("Source size changed during preparation: $safeName")
                    }
                    null to hashRes
                }

                prepared.add(
                    PreparedLocalFile(
                        id = UUID.randomUUID().toString(),
                        sourceUri = uri,
                        stagedFile = result.first,
                        relativePath = listOf(safeName),
                        displayName = safeName,
                        sizeBytes = result.second.bytesTransferred,
                        sha256Hex = result.second.sha256Hex,
                        mimeType = item.mimeType,
                    ),
                )
            }
            Result.success(prepared)
        } catch (t: Throwable) {
            cleanupStagedFiles(prepared)
            Result.failure(t)
        }
    }

    suspend fun streamPreparedFile(
        prepared: PreparedLocalFile,
        onStream: suspend (InputStream, Long) -> Unit,
    ) = withContext(Dispatchers.IO) {
        val staged = prepared.stagedFile
        val input: InputStream = if (staged != null && staged.exists()) {
            FileInputStream(staged)
        } else {
            val uri = prepared.sourceUri
                ?: throw IllegalStateException("Missing source URI for ${prepared.displayName}")
            contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("Source URI no longer accessible: ${prepared.displayName}")
        }
        input.use { stream ->
            onStream(stream, prepared.sizeBytes)
        }
    }

    /**
     * Verifies a freshly streamed [StreamResult] against the prepared metadata.
     */
    fun verifySourceUnchanged(prepared: PreparedLocalFile, actual: StreamResult) {
        if (actual.bytesTransferred != prepared.sizeBytes ||
            !actual.sha256Hex.equals(prepared.sha256Hex, ignoreCase = false)
        ) {
            throw SourceChangedException("Source file changed before or during transfer: ${prepared.displayName}")
        }
    }

    fun cleanupStagedFiles(files: List<PreparedLocalFile>) {
        for (file in files) {
            file.stagedFile?.let { staged ->
                if (staged.exists()) staged.delete()
            }
        }
    }

    private fun stageAndHash(uri: Uri, expectedHintBytes: Long?): Pair<File, StreamResult> {
        stagingDir.mkdirs()
        if (expectedHintBytes != null && expectedHintBytes > 0L) {
            val avail = StatFs(stagingDir.absolutePath).availableBytes
            if (avail < expectedHintBytes) {
                throw InsufficientStorageException("Insufficient storage to stage source file")
            }
        }
        val tempFile = File(stagingDir, ".prep-${UUID.randomUUID()}.part")
        return try {
            val input = contentResolver.openInputStream(uri)
                ?: throw IllegalStateException("Unable to open URI for staging")
            val result = input.use { inStream ->
                FileOutputStream(tempFile).use { outStream ->
                    kotlinx.coroutines.runBlocking {
                        StreamingEngine.copyAndHash(inStream, outStream, expectedHintBytes)
                    }
                }
            }
            tempFile to result
        } catch (t: Throwable) {
            if (tempFile.exists()) tempFile.delete()
            throw t
        }
    }
}
