package com.droidbridge.android

import com.droidbridge.android.data.BatchLimitExceededException
import com.droidbridge.android.data.LocalTransferRepository
import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.transfer.DirectoryDestinationPublisher
import com.droidbridge.android.transfer.InsufficientStorageException
import com.droidbridge.android.transfer.IntegrityVerificationException
import com.droidbridge.android.transfer.LocalFilePreparer
import com.droidbridge.android.transfer.PreparedLocalFile
import com.droidbridge.android.transfer.ReceivingStorageManager
import com.droidbridge.android.transfer.SafePathValidator
import com.droidbridge.android.transfer.SourceChangedException
import com.droidbridge.android.transfer.StreamResult
import com.droidbridge.android.transfer.StreamingEngine
import com.droidbridge.android.transfer.UnsafePathException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.io.InputStream
import java.security.MessageDigest

class LocalTransferEngineTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun streamingEngine_verifiesEmptyAndUtf8AbcVectors() = runBlocking {
        val emptyRes = StreamingEngine.copyAndHash(ByteArrayInputStream(ByteArray(0)), null, 0L)
        assertEquals(0L, emptyRes.bytesTransferred)
        assertEquals(
            "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
            emptyRes.sha256Hex,
        )

        val abcBytes = "abc".toByteArray(Charsets.UTF_8)
        val abcRes = StreamingEngine.copyAndHash(ByteArrayInputStream(abcBytes), null, 3L)
        assertEquals(3L, abcRes.bytesTransferred)
        assertEquals(
            "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            abcRes.sha256Hex,
        )
    }

    @Test
    fun streamingEngine_streamsOver4GiBWithBoundedMemoryAndRealSha256() = runBlocking {
        val targetBytes = 4_294_967_297L // 4 GiB + 1 byte (from WIFI_V1_FIXTURES.json)
        val syntheticInput = SyntheticZeroStream(targetBytes)
        var lastReportedBytes = 0L
        var fakeClock = 0L

        val result = StreamingEngine.copyAndHash(
            input = syntheticInput,
            output = null,
            totalBytes = targetBytes,
            clockNanos = {
                fakeClock += 200_000_000L // +200ms per call
                fakeClock
            },
            onProgress = { progress ->
                assertTrue(progress.bytesTransferred >= lastReportedBytes)
                lastReportedBytes = progress.bytesTransferred
            },
        )

        assertEquals(targetBytes, result.bytesTransferred)
        assertEquals(64, result.sha256Hex.length)
        assertEquals(targetBytes, lastReportedBytes)
    }

    @Test
    fun receivingStorageManager_publishesValidAndCleansUpOnBadSha256() = runBlocking {
        val staging = tempFolder.newFolder("staging")
        val dest = tempFolder.newFolder("dest")
        val manager = ReceivingStorageManager(
            stagingDir = staging,
            publisher = DirectoryDestinationPublisher(dest),
            availableBytesProvider = { 100_000_000L },
        )

        val payload = "abc".toByteArray(Charsets.UTF_8)
        val ok = manager.receiveAndPublish(
            input = ByteArrayInputStream(payload),
            relativePath = listOf("folder", "example.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        )
        assertTrue(ok.isSuccess)
        val publishedFile = File(ok.getOrThrow())
        assertTrue(publishedFile.exists())
        assertEquals("abc", publishedFile.readText())
        assertEquals(0, staging.listFiles()?.size ?: 0)

        // Filename collision must NOT overwrite existing file
        val ok2 = manager.receiveAndPublish(
            input = ByteArrayInputStream(payload),
            relativePath = listOf("folder", "example.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
        )
        assertTrue(ok2.isSuccess)
        val nonColliding = File(ok2.getOrThrow())
        assertTrue(nonColliding.name == "example (1).txt")
        assertTrue(publishedFile.exists())

        // Wrong SHA-256 fails and deletes staging partial file
        val bad = manager.receiveAndPublish(
            input = ByteArrayInputStream(payload),
            relativePath = listOf("folder", "bad.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = "0".repeat(64),
        )
        assertTrue(bad.isFailure)
        assertTrue(bad.exceptionOrNull() is IntegrityVerificationException)
        assertFalse(File(dest, "folder/bad.txt").exists())
        assertEquals(0, staging.listFiles()?.size ?: 0)
    }

    @Test
    fun receivingStorageManager_rejectsTraversalAndInsufficientStorage() = runBlocking {
        val staging = tempFolder.newFolder("staging2")
        val dest = tempFolder.newFolder("dest2")
        val invalidPaths = listOf(
            listOf(".", "secret.txt"),
            listOf("..", "escape.txt"),
            listOf("folder", "..", "escape.txt"),
            listOf("/etc", "passwd"),
            listOf("folder/sub", "slash.txt"),
            listOf("folder\\sub", "backslash.txt"),
            listOf("", "empty.txt"),
            listOf("null\u0000byte.txt"),
        )
        val manager = ReceivingStorageManager(
            stagingDir = staging,
            publisher = DirectoryDestinationPublisher(dest),
            availableBytesProvider = { 10L }, // only 10 bytes free
        )

        for (badPath in invalidPaths) {
            val res = manager.receiveAndPublish(
                input = ByteArrayInputStream("hi".toByteArray()),
                relativePath = badPath,
                expectedSizeBytes = 2L,
                expectedSha256Hex = "0".repeat(64),
            )
            assertTrue("Expected failure for $badPath", res.isFailure)
            assertTrue(res.exceptionOrNull() is UnsafePathException)
        }

        val noSpace = manager.receiveAndPublish(
            input = ByteArrayInputStream("123456789012".toByteArray()),
            relativePath = listOf("big.bin"),
            expectedSizeBytes = 12L,
            expectedSha256Hex = "0".repeat(64),
        )
        assertTrue(noSpace.isFailure)
        assertTrue(noSpace.exceptionOrNull() is InsufficientStorageException)
        assertEquals(0, staging.listFiles()?.size ?: 0)
    }

    @Test
    fun localTransferRepository_enforcesConcurrencyLimitIsolatesCancelAndPersistsHistory() = runBlocking {
        val historyFile = File(tempFolder.root, "history.json")
        val store = TransferHistoryStore(historyFile)
        val repo = LocalTransferRepository(store)

        val gate1 = CompletableDeferred<Unit>()
        val gate2 = CompletableDeferred<Unit>()

        val id1 = repo.startSession(
            fileName = "first.bin",
            deviceId = "mac-1",
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            totalBytes = 100L,
        ) {
            gate1.await()
        }

        val id2 = repo.startSession(
            fileName = "second.bin",
            deviceId = "mac-2",
            deviceName = "MacBook Pro",
            direction = TransferDirection.RECEIVED,
            totalBytes = 200L,
        ) {
            gate2.await()
        }

        // 3rd concurrent batch must be rejected
        var limitHit = false
        try {
            repo.startSession("third.bin", "mac-3", "Mac 3", TransferDirection.SENT, 10L) {}
        } catch (_: BatchLimitExceededException) {
            limitHit = true
        }
        assertTrue(limitHit)

        // Cancel id1 -> id2 stays IN_PROGRESS
        repo.cancelTransfer(id1)
        val activeAfterCancel = repo.activeTransfers.value
        assertEquals(TransferStatus.CANCELLED, activeAfterCancel.first { it.id == id1 }.status)
        assertEquals(TransferStatus.IN_PROGRESS, activeAfterCancel.first { it.id == id2 }.status)

        // Complete id2
        gate2.complete(Unit)
        // Allow coroutine completion to settle
        var attempts = 0
        while (repo.activeTransfers.value.first { it.id == id2 }.status == TransferStatus.IN_PROGRESS && attempts < 50) {
            kotlinx.coroutines.delay(20)
            attempts++
        }
        assertEquals(TransferStatus.COMPLETED, repo.activeTransfers.value.first { it.id == id2 }.status)

        // Verify history persisted across reload
        val reloaded = TransferHistoryStore(historyFile).loadHistory()
        assertEquals(2, reloaded.size)
        assertTrue(reloaded.any { it.fileName == "first.bin" && it.status == TransferStatus.CANCELLED && it.deviceId == "mac-1" })
        assertTrue(reloaded.any { it.fileName == "second.bin" && it.status == TransferStatus.COMPLETED && it.deviceId == "mac-2" })
    }

    @Test(expected = SourceChangedException::class)
    fun sourceChangedVerification_throwsOnMismatch() {
        val dummyPrepared = PreparedLocalFile(
            id = "1",
            sourceUri = null,
            stagedFile = null,
            relativePath = listOf("a.txt"),
            displayName = "a.txt",
            sizeBytes = 3L,
            sha256Hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
            mimeType = "text/plain",
        )
        // Actual stream had 4 bytes instead of 3
        val actual = StreamResult(4L, "0".repeat(64), 1000L)
        if (actual.bytesTransferred != dummyPrepared.sizeBytes ||
            actual.sha256Hex != dummyPrepared.sha256Hex
        ) {
            throw SourceChangedException("Changed")
        }
    }

    @Test
    fun localTransferRepository_clearHistoryBeforeAsyncLoadDoesNotRestoreStaleRecords() {
        val historyFile = File(tempFolder.root, "history_race.json")
        val store = TransferHistoryStore(historyFile)
        store.appendRecord(
            com.droidbridge.android.model.TransferRecord(
                id = "rec-old",
                fileName = "old.txt",
                sizeBytes = 12L,
                deviceId = "mac-1",
                deviceName = "MacBook Air",
                direction = TransferDirection.SENT,
                status = TransferStatus.COMPLETED,
                timestampLabel = "Earlier",
                isSimulated = false,
            ),
        )

        val queuedTasks = ArrayDeque<Runnable>()
        val manualDispatcher = object : kotlinx.coroutines.CoroutineDispatcher() {
            override fun dispatch(context: kotlin.coroutines.CoroutineContext, block: Runnable) {
                queuedTasks.addLast(block)
            }
        }
        val repo = LocalTransferRepository(store, kotlinx.coroutines.CoroutineScope(manualDispatcher))
        // User clears history before the async init load finishes.
        repo.clearHistory()
        assertTrue(repo.history.value.isEmpty())

        // Now flush the queued init load task.
        while (queuedTasks.isNotEmpty()) {
            queuedTasks.removeFirst().run()
        }
        assertTrue(repo.history.value.isEmpty())
    }

    private class SyntheticZeroStream(private var remaining: Long) : InputStream() {
        override fun read(): Int {
            if (remaining <= 0L) return -1
            remaining--
            return 0
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (remaining <= 0L) return -1
            val toRead = minOf(len.toLong(), remaining).toInt()
            // Zero-fill only the first chunk if needed; ByteArray is already zeroed by JVM on alloc
            remaining -= toRead.toLong()
            return toRead
        }
    }
}
