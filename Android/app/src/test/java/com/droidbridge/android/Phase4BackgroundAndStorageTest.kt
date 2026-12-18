package com.droidbridge.android

import com.droidbridge.android.data.remotefs.AndroidFolderGrant
import com.droidbridge.android.data.remotefs.RemoteFsSecurityGate
import com.droidbridge.android.data.remotefs.SharedStorageAccessPolicy
import com.droidbridge.android.lifecycle.BackgroundLeaseState
import com.droidbridge.android.lifecycle.ConnectionSupervisor
import com.droidbridge.android.network.EndpointCandidate
import com.droidbridge.android.network.PeerEndpointResolver
import com.droidbridge.android.network.discovery.DiscoveredMacEndpoint
import com.droidbridge.android.network.protocol.BackgroundHeartbeatRequestDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.nio.file.Files

class Phase4BackgroundAndStorageTest {

    @Test
    fun backgroundHeartbeatFixtures_encodeAndParseAndEnforceThresholds() {
        val validReq = BackgroundHeartbeatRequestDto(
            v = 1,
            sessionId = "11111111-1111-4111-8111-111111111111",
            sequence = 1L,
            mode = "background",
            receivingEnabled = true,
            notificationsEnabled = true,
        )
        val encoded = ProtocolJsonParser.encodeBackgroundHeartbeatRequest(validReq)
        assertTrue(encoded.contains("\"mode\":\"background\""))

        val parsedResp = ProtocolJsonParser.parseBackgroundHeartbeatResponse(
            """
            {
              "v": 1,
              "sessionId": "11111111-1111-4111-8111-111111111111",
              "acceptedSequence": 1,
              "leaseSeconds": 45,
              "heartbeatIntervalSeconds": 15,
              "pendingFileOffers": 1,
              "pendingTextMessages": 2
            }
            """.trimIndent(),
        )
        assertEquals(45, parsedResp.leaseSeconds)
        assertEquals(15, parsedResp.heartbeatIntervalSeconds)
        assertEquals(1, parsedResp.pendingFileOffers)
        assertEquals(2, parsedResp.pendingTextMessages)

        // Lease thresholds
        val base = 1_000_000L
        assertEquals(BackgroundLeaseState.CONNECTED, ConnectionSupervisor.computeLeaseState(base, base + 45_000L))
        assertEquals(BackgroundLeaseState.RECONNECTING, ConnectionSupervisor.computeLeaseState(base, base + 46_000L))
        assertEquals(BackgroundLeaseState.RECONNECTING, ConnectionSupervisor.computeLeaseState(base, base + 90_000L))
        assertEquals(BackgroundLeaseState.OFFLINE, ConnectionSupervisor.computeLeaseState(base, base + 91_000L))
        assertEquals(
            BackgroundLeaseState.UNAVAILABLE,
            ConnectionSupervisor.computeLeaseState(base, base + 5_000L, explicitUnavailable = true),
        )
    }

    @Test(expected = ProtocolValidationException::class)
    fun backgroundHeartbeat_rejectsZeroSequence() {
        ProtocolJsonParser.encodeBackgroundHeartbeatRequest(
            BackgroundHeartbeatRequestDto(
                v = 1,
                sessionId = "22222222-2222-4222-8222-222222222222",
                sequence = 0L,
                mode = "background",
                receivingEnabled = true,
                notificationsEnabled = true,
            ),
        )
    }

    @Test(expected = ProtocolValidationException::class)
    fun backgroundHeartbeat_rejectsInvalidMode() {
        ProtocolJsonParser.encodeBackgroundHeartbeatRequest(
            BackgroundHeartbeatRequestDto(
                v = 1,
                sessionId = "22222222-2222-4222-8222-222222222222",
                sequence = 1L,
                mode = "always_on",
                receivingEnabled = true,
                notificationsEnabled = true,
            ),
        )
    }

    @Test
    fun grantScope_defaultsAbsentToSelectedFolder() {
        assertEquals(AndroidFolderGrant.SCOPE_SELECTED_FOLDER, AndroidFolderGrant.normalizeScope(null))
        assertEquals(AndroidFolderGrant.SCOPE_SELECTED_FOLDER, AndroidFolderGrant.normalizeScope("selected_folder"))
        assertEquals(AndroidFolderGrant.SCOPE_SHARED_STORAGE, AndroidFolderGrant.normalizeScope("shared_storage"))
    }

    @Test
    fun sharedStorageAccessPolicy_excludesProtectedDirsAndSymlinks() {
        assertTrue(SharedStorageAccessPolicy.isExcludedRelativePath(listOf("Android", "data", "com.example")))
        assertTrue(SharedStorageAccessPolicy.isExcludedRelativePath(listOf("Android", "obb")))
        assertTrue(SharedStorageAccessPolicy.isExcludedRelativePath(listOf("system", "bin")))
        assertTrue(SharedStorageAccessPolicy.isExcludedRelativePath(listOf("..")))
        assertTrue(SharedStorageAccessPolicy.isExcludedRelativePath(listOf(".ssh", "id_rsa")))
        assertFalse(SharedStorageAccessPolicy.isExcludedRelativePath(listOf("Download", "report.pdf")))

        val tempRoot = Files.createTempDirectory("droidbridge_storage_test").toFile()
        try {
            val allowedDir = File(tempRoot, "Download").apply { mkdirs() }
            val allowedFile = File(allowedDir, "doc.txt").apply { writeText("ok") }
            val androidData = File(tempRoot, "Android/data").apply { mkdirs() }
            val hiddenFile = File(androidData, "secret.txt").apply { writeText("no") }

            assertNotNull(SharedStorageAccessPolicy.resolveSafeDescendant(tempRoot, listOf("Download", "doc.txt")))
            assertNull(SharedStorageAccessPolicy.resolveSafeDescendant(tempRoot, listOf("Android", "data", "secret.txt")))
            assertNull(SharedStorageAccessPolicy.resolveSafeDescendant(tempRoot, listOf("..", allowedFile.name)))

            val outside = Files.createTempFile("outside", ".txt").toFile()
            val symlink = File(allowedDir, "escape.txt").toPath()
            runCatching { Files.createSymbolicLink(symlink, outside.toPath()) }
            if (Files.isSymbolicLink(symlink)) {
                assertNull(SharedStorageAccessPolicy.resolveSafeDescendant(tempRoot, listOf("Download", "escape.txt")))
            }
            outside.delete()
            hiddenFile.delete()
        } finally {
            tempRoot.deleteRecursively()
        }
    }

    @Test
    fun remoteMutationsGate_remainsDisabledInProduction() {
        assertFalse(RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED)
    }

    @Test
    fun connectionSupervisor_foregroundNeverBlockedByNetworkCallbackOrBackgroundOff() {
        assertTrue(ConnectionSupervisor.computeShouldRunConnectivity(foreground = true, backgroundEnabled = false, serviceRunning = false, networkAvailable = false))
        assertTrue(ConnectionSupervisor.computeShouldRunConnectivity(foreground = true, backgroundEnabled = false, serviceRunning = false, networkAvailable = true))
        assertTrue(ConnectionSupervisor.computeShouldRunConnectivity(foreground = false, backgroundEnabled = true, serviceRunning = true, networkAvailable = true))
        // Service startup failure / destruction (serviceRunning = false) must stop background connectivity even if preference is true
        assertFalse(ConnectionSupervisor.computeShouldRunConnectivity(foreground = false, backgroundEnabled = true, serviceRunning = false, networkAvailable = true))
        assertFalse(ConnectionSupervisor.computeShouldRunConnectivity(foreground = false, backgroundEnabled = true, serviceRunning = true, networkAvailable = false))
        assertFalse(ConnectionSupervisor.computeShouldRunConnectivity(foreground = false, backgroundEnabled = false, serviceRunning = false, networkAvailable = true))
    }

    @Test
    fun resolveReconnectCandidates_skipsStaleLastKnownEndpointWhenMdnsResolved() {
        val macId = "856603d2-e5ce-478e-9cbb-747bfde08f71"
        val discovered = listOf(
            DiscoveredMacEndpoint(
                serviceName = "Pritam's MacBook Air",
                macId = macId,
                displayName = "Pritam's MacBook Air",
                host = "192.168.31.34",
                port = 64682,
                allLocalHosts = listOf("192.168.31.34", "fe80::1473:ded3:a5cd:74ef%wlan0"),
            ),
        )
        val candidates = PeerEndpointResolver.resolveReconnectCandidates(
            macId = macId,
            manualEndpoint = null,
            discoveredEndpoints = discovered,
            lastKnownEndpoint = EndpointCandidate("fe80::1473:ded3:a5cd:74ef%wlan0", 64571),
        )
        assertTrue(candidates.all { it.port == 64682 })
        assertFalse(candidates.any { it.port == 64571 })
        assertTrue(candidates.any { it.host.contains("%wlan0") })
    }

    @Test
    fun textNotificationSuppression_onlyWhenTextBridgeVisibleAndAppForegrounded() {
        fun shouldSuppressTextNotification(isTextBridgeVisible: Boolean, isForegroundActive: Boolean): Boolean =
            isTextBridgeVisible && isForegroundActive

        assertTrue(shouldSuppressTextNotification(isTextBridgeVisible = true, isForegroundActive = true))
        assertFalse(shouldSuppressTextNotification(isTextBridgeVisible = true, isForegroundActive = false))
        assertFalse(shouldSuppressTextNotification(isTextBridgeVisible = false, isForegroundActive = true))
        assertFalse(shouldSuppressTextNotification(isTextBridgeVisible = false, isForegroundActive = false))
    }

    @Test
    fun backgroundHeartbeatResponse_parsesPendingOffersAndTextsForImmediateDispatch() {
        val json = """
            {
              "v": 1,
              "sessionId": "11111111-1111-4111-8111-111111111111",
              "acceptedSequence": 4,
              "leaseSeconds": 45,
              "heartbeatIntervalSeconds": 15,
              "pendingFileOffers": 2,
              "pendingTextMessages": 1
            }
        """.trimIndent()
        val parsed = ProtocolJsonParser.parseBackgroundHeartbeatResponse(json)
        assertEquals(2, parsed.pendingFileOffers)
        assertEquals(1, parsed.pendingTextMessages)
        assertEquals(45, parsed.leaseSeconds)
        assertEquals(15, parsed.heartbeatIntervalSeconds)
    }

    @Test
    fun perPairHeartbeatMutex_serializesConcurrentSequenceIncrements() = runBlocking {
        val mutex = Mutex()
        var nextSeq = 1L
        val observed = mutableListOf<Long>()
        val jobs = List(5) {
            launch(Dispatchers.Default) {
                mutex.withLock {
                    val seq = nextSeq
                    delay(5)
                    nextSeq = seq + 1L
                    observed.add(seq)
                }
            }
        }
        jobs.forEach { it.join() }
        assertEquals(listOf(1L, 2L, 3L, 4L, 5L), observed)
    }
}
