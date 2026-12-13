package com.droidbridge.android.data

import android.content.ContentResolver
import android.net.Uri
import android.provider.OpenableColumns
import com.droidbridge.android.model.PickedFileItem

/**
 * Safely resolves display metadata for system-picked content URIs without broad storage permissions.
 */
object UriFileMetadataReader {

    fun readMetadata(contentResolver: ContentResolver, uri: Uri): Result<PickedFileItem> {
        return runCatching {
            var displayName: String? = null
            var sizeBytes: Long? = null

            contentResolver.query(
                uri,
                arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
                null,
                null,
                null,
            )?.use { cursor ->
                if (cursor.moveToFirst()) {
                    val nameIndex = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                    if (nameIndex >= 0 && !cursor.isNull(nameIndex)) {
                        displayName = cursor.getString(nameIndex)
                    }
                    val sizeIndex = cursor.getColumnIndex(OpenableColumns.SIZE)
                    if (sizeIndex >= 0 && !cursor.isNull(sizeIndex)) {
                        sizeBytes = cursor.getLong(sizeIndex)
                    }
                }
            }

            val resolvedName = displayName?.takeIf { it.isNotBlank() }
                ?: uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
                ?: "Selected file"

            PickedFileItem(
                uri = uri,
                displayName = resolvedName,
                sizeBytes = sizeBytes,
                mimeType = runCatching { contentResolver.getType(uri) }.getOrNull(),
            )
        }
    }
}
