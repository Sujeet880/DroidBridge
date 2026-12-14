package com.droidbridge.android

import android.content.ClipData
import android.content.Intent
import android.net.Uri
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.droidbridge.android.share.ShareIntentParser
import com.droidbridge.android.transfer.DirectoryDestinationPublisher
import com.droidbridge.android.transfer.LocalFilePreparer
import com.droidbridge.android.transfer.ReceivingStorageManager
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.io.File

@RunWith(AndroidJUnit4::class)
class AndroidTransferPrepAndShareTest {

    @Test
    fun receivingStorageManager_worksOnRealAndroidDevice(): Unit = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val staging = File(context.cacheDir, "qa_staging").apply { deleteRecursively(); mkdirs() }
        val dest = File(context.cacheDir, "qa_dest").apply { deleteRecursively(); mkdirs() }

        val manager = ReceivingStorageManager(
            stagingDir = staging,
            publisher = DirectoryDestinationPublisher(dest),
        )

        val res = manager.receiveAndPublish(
            input = ByteArrayInputStream("abc".toByteArray(Charsets.UTF_8)),
            relativePath = listOf("sub", "hello.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        )
        assertTrue(res.isSuccess)
        assertEquals("abc", File(res.getOrThrow()).readText())

        staging.deleteRecursively()
        dest.deleteRecursively()
    }

    @Test
    fun shareIntentParser_rejectsNonContentUrisAndHandlesEmptyClipsSafely() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val fileUriIntent = Intent(Intent.ACTION_SEND).apply {
            type = "text/plain"
            putExtra(Intent.EXTRA_STREAM, Uri.parse("file:///sdcard/secret.txt"))
        }
        val parsed = ShareIntentParser.parseIncomingIntent(fileUriIntent, context.contentResolver)
        assertTrue(parsed.items.isEmpty())
        assertEquals(1, parsed.rejectedCount)

        val multiIntent = Intent(Intent.ACTION_SEND_MULTIPLE).apply {
            type = "*/*"
            clipData = ClipData.newRawUri("bad", Uri.parse("file:///data/local/tmp/x"))
        }
        val parsedMulti = ShareIntentParser.parseIncomingIntent(multiIntent, context.contentResolver)
        assertTrue(parsedMulti.items.isEmpty())
        assertEquals(1, parsedMulti.rejectedCount)
    }

    @Test
    fun localFilePreparer_cleansUpStagingOnMissingUri(): Unit = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val staging = File(context.cacheDir, "qa_prep_staging").apply { deleteRecursively(); mkdirs() }
        val preparer = LocalFilePreparer(context.contentResolver, staging)

        val res = preparer.prepareFiles(listOf(Uri.parse("content://com.droidbridge.nonexistent/1")))
        assertTrue(res.isFailure)
        assertEquals(0, staging.listFiles()?.size ?: 0)
        staging.deleteRecursively()
        Unit
    }
}
