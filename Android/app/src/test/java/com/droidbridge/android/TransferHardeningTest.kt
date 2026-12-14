package com.droidbridge.android

import com.droidbridge.android.data.BatchLimitExceededException
import com.droidbridge.android.data.DuplicateSessionException
import com.droidbridge.android.data.LocalTransferRepository
import com.droidbridge.android.data.history.TransferHistoryStore
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.transfer.DestinationPublisher
import com.droidbridge.android.transfer.DirectoryDestinationPublisher
import com.droidbridge.android.transfer.IntegrityVerificationException
import com.droidbridge.android.transfer.ReceivingStorageManager
import com.droidbridge.android.transfer.StreamingEngine
import com.droidbridge.android.transfer.UnsafePathException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class TransferHardeningTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    private val abcSha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"

    @Test
    fun directoryPublisher_rejectsSymlinkTraversalAndSiblingPrefixEscape() {
        val base = tempFolder.newFolder("base")
        val destRoot = File(base, "dest").apply { mkdirs() }
        val siblingEvil = File(base, "dest_evil").apply { mkdirs() }
        val symlinkInside = File(destRoot, "link_out")
        Files.createSymbolicLink(symlinkInside.toPath(), siblingEvil.toPath())

        val staged = tempFolder.newFile("staged.part").apply { writeText("abc") }
        val publisher = DirectoryDestinationPublisher(destRoot)

        var threw = false
        try {
            publisher.publish(staged, listOf("link_out", "pwn.txt"), "text/plain")
        } catch (_: UnsafePathException) {
            threw = true
        }
        assertTrue("Expected UnsafePathException for symlink escape", threw)
        assertFalse(File(siblingEvil, "pwn.txt").exists())
    }

    @Test
    fun directoryPublisher_resolvesConcurrentCollisionsWithoutOverwrite() = runBlocking {
        val destRoot = tempFolder.newFolder("concurrent_dest")
        val publisher = DirectoryDestinationPublisher(destRoot)

        val paths = (1..4).map { idx ->
            async {
                val staged = File(tempFolder.root, "staged-$idx.part").apply { writeText("payload-$idx") }
                publisher.publish(staged, listOf("sample.txt"), "text/plain")
            }
        }.awaitAll()

        assertEquals(4, paths.toSet().size)
        val names = paths.map { File(it).name }.toSet()
        assertEquals(setOf("sample.txt", "sample (1).txt", "sample (2).txt", "sample (3).txt"), names)
    }

    @Test
    fun receivingStorageManager_rejectsOversizedStreamAndCleansUpFailedPublish() = runBlocking {
        val staging = tempFolder.newFolder("oversize_staging")
        val dest = tempFolder.newFolder("oversize_dest")
        val failingPublisher = object : DestinationPublisher {
            override fun publish(stagedFile: File, relativePath: List<String>, mimeType: String?): String {
                throw IOException("Simulated publish failure")
            }
        }

        val manager = ReceivingStorageManager(
            stagingDir = staging,
            publisher = failingPublisher,
            availableBytesProvider = { 100_000L },
        )

        // 1. Oversized stream (expected 3 bytes, sending 10 bytes) rejected immediately
        val oversizeRes = manager.receiveAndPublish(
            input = ByteArrayInputStream("0123456789".toByteArray()),
            relativePath = listOf("a.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = abcSha256,
        )
        assertTrue(oversizeRes.isFailure)
        assertTrue(oversizeRes.exceptionOrNull() is IntegrityVerificationException)
        assertEquals(0, staging.listFiles()?.size ?: 0)

        // 2. Failed publish cleans up staged file and leaves nothing in dest
        val publishFailRes = manager.receiveAndPublish(
            input = ByteArrayInputStream("abc".toByteArray()),
            relativePath = listOf("a.txt"),
            expectedSizeBytes = 3L,
            expectedSha256Hex = abcSha256,
        )
        assertTrue(publishFailRes.isFailure)
        assertEquals(0, staging.listFiles()?.size ?: 0)
        assertEquals(0, dest.listFiles()?.size ?: 0)
    }

    @Test
    fun receivingStorageManager_cleansAbandonedStagingFilesAndPreservesActiveAndUserFiles() {
        val staging = tempFolder.newFolder("abandoned_staging")
        val dest = tempFolder.newFolder("abandoned_dest")
        val abandonedRecv = File(staging, ".recv-old.part").apply { writeText("junk") }
        val abandonedPrep = File(staging, ".prep-old.part").apply { writeText("junk") }
        val activeRecv = File(staging, ".recv-active.part").apply { writeText("keep") }
        val unrelated = File(staging, "user_note.txt").apply { writeText("keep") }

        val manager = ReceivingStorageManager(staging, DirectoryDestinationPublisher(dest))
        val removed = manager.cleanupAbandonedStagingFiles(activeStagingNames = setOf(".recv-active.part"))

        assertEquals(2, removed)
        assertFalse(abandonedRecv.exists())
        assertFalse(abandonedPrep.exists())
        assertTrue(activeRecv.exists())
        assertTrue(unrelated.exists())
    }

    @Test
    fun localTransferRepository_rejectsDuplicateIdsHoldsSlotUntilCleanupAndRunsCleanupOnce() = runBlocking {
        val historyFile = File(tempFolder.root, "hardened_history.json")
        val store = TransferHistoryStore(historyFile)
        val repo = LocalTransferRepository(store)

        val streamExited = AtomicBoolean(false)
        val cleanupCount = AtomicInteger(0)
        val cleanupRanWhileActive = AtomicBoolean(false)
        val cleanupGate = CompletableDeferred<Unit>()
        val startedGate = CompletableDeferred<Unit>()

        repo.startSession(
            fileName = "f1.bin",
            deviceId = "d1",
            deviceName = "Mac 1",
            direction = TransferDirection.SENT,
            totalBytes = 10L,
            transferId = "dup-id",
            onCleanup = {
                if (!streamExited.get()) cleanupRanWhileActive.set(true)
                cleanupCount.incrementAndGet()
                // Hold cleanup briefly until test checks slot occupancy
                runBlocking { cleanupGate.await() }
            },
        ) {
            startedGate.complete(Unit)
            try {
                delay(10_000L)
            } finally {
                streamExited.set(true)
            }
        }

        startedGate.await()

        // Duplicate active session ID must be rejected
        var dupRejected = false
        try {
            repo.startSession("f1-dup.bin", "d1", "Mac 1", TransferDirection.SENT, 10L, transferId = "dup-id") {}
        } catch (_: DuplicateSessionException) {
            dupRejected = true
        }
        assertTrue(dupRejected)

        // Start 2nd session
        val gate2 = CompletableDeferred<Unit>()
        repo.startSession("f2.bin", "d2", "Mac 2", TransferDirection.RECEIVED, 20L, transferId = "id-2") {
            gate2.await()
        }

        // Cancel dup-id while cleanupGate is still locked -> slot must STILL be occupied!
        repo.cancelTransfer("dup-id")
        repo.cancelTransfer("dup-id") // Repeated cancel must be idempotent

        delay(100)
        var thirdRejectedDuringCleanup = false
        try {
            repo.startSession("f3.bin", "d3", "Mac 3", TransferDirection.SENT, 5L, transferId = "id-3") {}
        } catch (_: BatchLimitExceededException) {
            thirdRejectedDuringCleanup = true
        }
        assertTrue("Slot should remain occupied until cleanup finishes", thirdRejectedDuringCleanup)

        // Release cleanupGate -> cleanup completes exactly once, slot frees, 3rd session succeeds
        cleanupGate.complete(Unit)
        delay(100)
        assertFalse(cleanupRanWhileActive.get())
        assertEquals(1, cleanupCount.get())

        val gate3 = CompletableDeferred<Unit>()
        repo.startSession("f3.bin", "d3", "Mac 3", TransferDirection.SENT, 5L, transferId = "id-3") {
            gate3.await()
        }
        gate2.complete(Unit)
        gate3.complete(Unit)
        delay(150)

        val persisted = TransferHistoryStore(historyFile).loadHistory()
        assertEquals(3, persisted.size)
        assertEquals(1, persisted.count { it.id == "rec-dup-id" && it.status == TransferStatus.CANCELLED })
        assertEquals(1, persisted.count { it.id == "rec-id-2" && it.status == TransferStatus.COMPLETED })
        assertEquals(1, persisted.count { it.id == "rec-id-3" && it.status == TransferStatus.COMPLETED })

        // Clearing history removes records without touching any external files
        repo.clearHistory()
        assertTrue(repo.history.value.isEmpty())
        assertTrue(TransferHistoryStore(historyFile).loadHistory().isEmpty())
    }
}
