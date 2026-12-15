package com.droidbridge.android

import android.net.Uri
import android.os.Build
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.droidbridge.android.transfer.MediaStoreDownloadsPublisher
import com.droidbridge.android.transfer.ReceivingStorageManager
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.io.File

@RunWith(AndroidJUnit4::class)
class AndroidStorageCompatibilityTest {

    private val abcSha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    @Test
    fun mediaStoreDownloadsPublisher_behavesCorrectlyByApiLevel(): Unit = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val staging = File(context.cacheDir, "ms_staging").apply { deleteRecursively(); mkdirs() }
        val publisher = MediaStoreDownloadsPublisher(context.contentResolver)
        val manager = ReceivingStorageManager(staging, publisher)

        val result = manager.receiveAndPublish(
            input = ByteArrayInputStream("abc".toByteArray(Charsets.UTF_8)),
            relativePath = listOf("DroidBridgeQA", "qa_mediastore.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = abcSha256,
            mimeType = "text/plain",
        )

        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            assertTrue("Expected MediaStore publish success on API ${Build.VERSION.SDK_INT}: $result", result.isSuccess)
            val publishedUri = Uri.parse(result.getOrThrow())
            val readBack = context.contentResolver.openInputStream(publishedUri)?.use {
                it.readBytes().toString(Charsets.UTF_8)
            }
            assertEquals("abc", readBack)
            // Clean up test entry
            context.contentResolver.delete(publishedUri, null, null)
        } else {
            // API 26-28 must reject MediaStore.Downloads cleanly (SAF is used instead)
            assertTrue(result.isFailure)
            assertTrue(result.exceptionOrNull() is UnsupportedOperationException)
        }
        staging.deleteRecursively()
        Unit
    }

    @Test
    fun settingsRepository_persistsBrowseViewModeAndSortBy() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val repo1 = com.droidbridge.android.data.SettingsRepository(context)
        repo1.updateBrowseViewMode("grid")
        repo1.updateBrowseSortBy("size")

        val repo2 = com.droidbridge.android.data.SettingsRepository(context)
        assertEquals("grid", repo2.browseViewMode.value)
        assertEquals("size", repo2.browseSortBy.value)

        // Restore defaults so shared prefs stay clean
        repo2.updateBrowseViewMode("list")
        repo2.updateBrowseSortBy("name")
    }

    @Test
    fun shareIntentParser_parsesPlainTextAndPreservesStreamPriority() {
        val textIntent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(android.content.Intent.EXTRA_TEXT, "  नमस्ते https://example.com  ")
        }
        assertEquals(
            "  नमस्ते https://example.com  ",
            com.droidbridge.android.share.ShareIntentParser.parseIncomingTextIntent(textIntent),
        )

        val blankTextIntent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(android.content.Intent.EXTRA_TEXT, "   \n\t ")
        }
        org.junit.Assert.assertNull(
            com.droidbridge.android.share.ShareIntentParser.parseIncomingTextIntent(blankTextIntent),
        )

        val streamWithCaptionIntent = android.content.Intent(android.content.Intent.ACTION_SEND).apply {
            type = "image/jpeg"
            putExtra(android.content.Intent.EXTRA_STREAM, Uri.parse("content://media/external/images/media/1"))
            putExtra(android.content.Intent.EXTRA_TEXT, "caption")
        }
        org.junit.Assert.assertNull(
            com.droidbridge.android.share.ShareIntentParser.parseIncomingTextIntent(streamWithCaptionIntent),
        )
    }
}
