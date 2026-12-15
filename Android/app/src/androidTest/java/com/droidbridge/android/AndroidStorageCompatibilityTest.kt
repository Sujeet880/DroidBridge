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

    @Test
    fun transferNotificationManager_syncsAndClearsTextNotificationsCleanly() {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val manager = com.droidbridge.android.notifications.TransferNotificationManager(context)
        val msg = com.droidbridge.android.data.textbridge.ReceivedTextRecord(
            messageId = "44444444-4444-4444-8444-444444444444",
            pairId = "pair-1",
            senderName = "Test MacBook",
            text = "Hello  नमस्ते 🙏",
            createdAtEpochMs = 1765800000000L,
            receivedAtEpochMs = 1765800001000L,
        )
        manager.syncReceivedTexts(listOf(msg), isTextBridgeVisible = false)
        manager.syncReceivedTexts(listOf(msg), isTextBridgeVisible = true)
        manager.cancelTextNotification(msg.pairId, msg.messageId)
        manager.syncReceivedTexts(emptyList(), isTextBridgeVisible = false)
    }

    @Test
    fun relay_syncGrantsForPeer_tracksFailureAndRetryStatuses(): Unit = runBlocking {
        val context = InstrumentationRegistry.getInstrumentation().targetContext
        val cert = okhttp3.tls.HeldCertificate.Builder().addSubjectAlternativeName("127.0.0.1").build()
        val serverCerts = okhttp3.tls.HandshakeCertificates.Builder().heldCertificate(cert).build()
        val clientCerts = okhttp3.tls.HandshakeCertificates.Builder().addTrustedCertificate(cert.certificate).build()
        val server = okhttp3.mockwebserver.MockWebServer()
        server.useHttps(serverCerts.sslSocketFactory(), false)
        server.start()
        try {
            val apiClient = com.droidbridge.android.network.api.DroidBridgeApiClient { _, _, _ ->
                okhttp3.OkHttpClient.Builder()
                    .protocols(listOf(okhttp3.Protocol.HTTP_1_1))
                    .sslSocketFactory(clientCerts.sslSocketFactory(), clientCerts.trustManager)
                    .hostnameVerifier { _, _ -> true }
                    .build()
            }
            val remoteFsApi = com.droidbridge.android.network.api.RemoteFsApiClient(apiClient)
            val grantsFile = File(context.cacheDir, "relay_sync_grants.json").apply { delete(); deleteOnExit() }
            val grantStore = com.droidbridge.android.data.remotefs.AndroidFolderGrantStore(grantsFile)
            grantStore.addGrantByUriString(
                pairId = "pair-sync",
                treeUriString = "content://com.android.externalstorage.documents/tree/primary%3ADCIM",
                displayName = "DCIM",
            )
            val stagingDir = File(context.cacheDir, "relay_stage_test").apply { mkdirs(); deleteOnExit() }
            val relay = com.droidbridge.android.data.remotefs.AndroidRemoteFsRelay(
                context = context,
                grantStore = grantStore,
                remoteFsApiClient = remoteFsApi,
                stagingDir = stagingDir,
            )
            val peer = com.droidbridge.android.data.AuthenticatedPeerConnection(
                macId = "mac-sync",
                displayName = "MacBook Air",
                host = "127.0.0.1",
                port = server.port,
                spkiSha256 = "unused",
                pairId = "pair-sync",
                bearerToken = "tok",
                supportsRemoteFs = true,
            )

            server.enqueue(
                okhttp3.mockwebserver.MockResponse()
                    .setResponseCode(500)
                    .setBody("""{"v":1,"error":{"code":"internal","message":"Busy"}}"""),
            )
            org.junit.Assert.assertFalse(relay.syncGrantsForPeer(peer))
            assertEquals(
                com.droidbridge.android.data.remotefs.GrantSyncState.FAILED,
                relay.grantSyncStatuses.value["pair-sync"]?.state,
            )

            server.enqueue(okhttp3.mockwebserver.MockResponse().setResponseCode(200))
            assertTrue(relay.syncGrantsForPeer(peer))
            assertEquals(
                com.droidbridge.android.data.remotefs.GrantSyncState.SYNCED,
                relay.grantSyncStatuses.value["pair-sync"]?.state,
            )
        } finally {
            server.shutdown()
        }
        Unit
    }
}
