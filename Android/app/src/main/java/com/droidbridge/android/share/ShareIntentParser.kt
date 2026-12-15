package com.droidbridge.android.share

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import com.droidbridge.android.data.UriFileMetadataReader
import com.droidbridge.android.model.PickedFileItem

data class ParsedShareResult(
    val items: List<PickedFileItem>,
    val rejectedCount: Int,
)

/**
 * Parses ACTION_SEND and ACTION_SEND_MULTIPLE intents safely (EXTRA_STREAM + ClipData).
 * Public manifest <intent-filter> registration remains deferred until W3.
 */
object ShareIntentParser {

    fun parseIncomingTextIntent(intent: Intent?): String? {
        if (intent == null || intent.action != Intent.ACTION_SEND) return null
        val sharedText = intent.getStringExtra(Intent.EXTRA_TEXT)
            ?: intent.getCharSequenceExtra(Intent.EXTRA_TEXT)?.toString()
            ?: return null
        if (sharedText.trim().isEmpty()) return null
        // Preserve file-sharing priority if a stream URI is also attached.
        if (extractSingleStream(intent) != null) return null
        val clip = intent.clipData
        if (clip != null) {
            for (i in 0 until clip.itemCount) {
                if (clip.getItemAt(i).uri != null) return null
            }
        }
        return sharedText
    }

    fun parseIncomingIntent(
        intent: Intent?,
        contentResolver: ContentResolver,
    ): ParsedShareResult {
        if (intent == null) return ParsedShareResult(emptyList(), 0)
        val action = intent.action
        if (action != Intent.ACTION_SEND && action != Intent.ACTION_SEND_MULTIPLE) {
            return ParsedShareResult(emptyList(), 0)
        }

        val rawUris = linkedSetOf<Uri>()

        if (action == Intent.ACTION_SEND) {
            extractSingleStream(intent)?.let { rawUris.add(it) }
        } else {
            extractMultipleStreams(intent).forEach { rawUris.add(it) }
        }

        intent.clipData?.let { clip ->
            for (i in 0 until clip.itemCount) {
                clip.getItemAt(i).uri?.let { rawUris.add(it) }
            }
        }

        val items = mutableListOf<PickedFileItem>()
        var rejected = 0

        for (uri in rawUris) {
            if (!ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true)) {
                rejected++
                continue
            }

            if ((intent.flags and Intent.FLAG_GRANT_PERSISTABLE_URI_PERMISSION) != 0) {
                runCatching {
                    contentResolver.takePersistableUriPermission(
                        uri,
                        Intent.FLAG_GRANT_READ_URI_PERMISSION,
                    )
                }
            }

            UriFileMetadataReader.readMetadata(contentResolver, uri)
                .onSuccess { items.add(it) }
                .onFailure { rejected++ }
        }

        return ParsedShareResult(items = items, rejectedCount = rejected)
    }

    private fun extractSingleStream(intent: Intent): Uri? {
        return if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableExtra(Intent.EXTRA_STREAM)
        }
    }

    private fun extractMultipleStreams(intent: Intent): List<Uri> {
        val list = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU) {
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM, Uri::class.java)
        } else {
            @Suppress("DEPRECATION")
            intent.getParcelableArrayListExtra(Intent.EXTRA_STREAM)
        }
        return list ?: emptyList()
    }
}
