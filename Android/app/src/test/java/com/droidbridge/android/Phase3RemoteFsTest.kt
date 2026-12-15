package com.droidbridge.android

import android.net.Uri
import com.droidbridge.android.data.remotefs.AndroidFolderGrant
import com.droidbridge.android.data.remotefs.AndroidFolderGrantStore
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.RemoteFsApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.AndroidRemoteCommandResponseDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import com.droidbridge.android.network.protocol.RemoteFsJsonParser
import com.droidbridge.android.network.protocol.RemoteGrantDto
import com.droidbridge.android.network.protocol.RemotePathValidator
import com.droidbridge.android.transfer.StreamingEngine
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import okio.Buffer
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNull
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test
import org.junit.rules.TemporaryFolder
import java.io.ByteArrayInputStream
import java.io.File
import java.util.concurrent.TimeUnit

class Phase3RemoteFsTest {

    @get:Rule
    val tempFolder = TemporaryFolder()

    @Test
    fun infoResponse_supportsV10WithoutCapabilitiesAndV11WithCapabilities() {
        val v10 = ProtocolJsonParser.parseInfoResponse(
            """{"v":1,"macId":"11111111-1111-4111-8111-111111111111","name":"MacBook","pairId":"22222222-2222-4222-8222-222222222222"}""",
        )
        assertTrue(v10.capabilities.isEmpty())

        val v11 = ProtocolJsonParser.parseInfoResponse(
            """{"v":1,"macId":"11111111-1111-4111-8111-111111111111","name":"MacBook","pairId":"22222222-2222-4222-8222-222222222222","capabilities":["transfer_v1","remote_fs_v1"]}""",
        )
        assertEquals(listOf("transfer_v1", "remote_fs_v1"), v11.capabilities)
    }

    @Test
    fun remotePathValidator_rejectsTraversalDepthAndControlChars() {
        assertEquals(listOf("docs", "2026"), RemotePathValidator.validateSegments(listOf("docs", "2026")))
        assertEquals(List(32) { "d" }, RemotePathValidator.validateSegments(List(32) { "d" }))

        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(listOf(".."))
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(listOf("."))
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(listOf("a/b"))
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(listOf("a\\b"))
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(listOf("a\u0000b"))
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.validateSegments(List(33) { "d" })
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemotePathValidator.parseQueryPath("/leading")
        }
    }

    @Test
    fun remoteFsJsonParser_enforcesStrictValidationAndDuplicateKeys() {
        assertThrows(ProtocolValidationException::class.java) {
            RemoteFsJsonParser.parseGrantsResponse("""{"v":1,"v":1,"grants":[]}""")
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemoteFsJsonParser.parseGrantsResponse(
                """{"v":1,"grants":[{"grantId":"33333333-3333-4333-8333-333333333333","name":"Docs","access":"admin","createdAtEpochMs":1}]}""",
            )
        }
        assertThrows(ProtocolValidationException::class.java) {
            RemoteFsJsonParser.parseAndroidRequestsResponse(
                """{"v":1,"requests":[{"requestId":"44444444-4444-4444-8444-444444444444","op":"chmod","grantId":"33333333-3333-4333-8333-333333333333"}]}""",
            )
        }
        val parsed = RemoteFsJsonParser.parseListResponse(
            """{"v":1,"grantId":"33333333-3333-4333-8333-333333333333","path":["Photos"],"entries":[{"name":"pic.jpg","kind":"file","sizeBytes":42,"modifiedAtEpochMs":100,"mimeType":"image/jpeg","canRead":true,"canWrite":false,"hasThumbnail":true}],"nextCursor":"100","truncated":true}""",
        )
        assertEquals(1, parsed.entries.size)
        assertEquals("100", parsed.nextCursor)
        assertTrue(parsed.truncated)
    }

    @Test
    fun folderGrantStore_enforcesPairIsolationReadOnlyDefaultAndRevocation() {
        val file = File(tempFolder.root, "grants.json")
        val store = AndroidFolderGrantStore(file)
        val uriA = "content://com.android.externalstorage.documents/tree/primary%3ADocsA"
        val uriB = "content://com.android.externalstorage.documents/tree/primary%3ADocsB"

        val gA = store.addGrantByUriString(pairId = "pair-a", treeUriString = uriA, displayName = "Docs A")
        val gB = store.addGrantByUriString(pairId = "pair-b", treeUriString = uriB, displayName = "Docs B")

        assertEquals(AndroidFolderGrant.ACCESS_READ_ONLY, gA.access)
        assertFalse(gA.allowDelete)
        assertEquals(listOf(gA.grantId), store.grantsForPair("pair-a").map { it.grantId })
        assertNull(store.findGrantForPair("pair-b", gA.grantId))

        // allowDelete cannot be enabled while read_only
        store.setGrantAllowDelete(gA.grantId, true)
        assertFalse(store.findGrantForPair("pair-a", gA.grantId)!!.allowDelete)

        store.setGrantAccess(gA.grantId, AndroidFolderGrant.ACCESS_READ_WRITE)
        assertEquals(AndroidFolderGrant.ACCESS_READ_WRITE, store.findGrantForPair("pair-a", gA.grantId)?.access)
        store.setGrantAllowDelete(gA.grantId, true)
        assertTrue(store.findGrantForPair("pair-a", gA.grantId)!!.allowDelete)

        // Switching back to read_only automatically disables allowDelete
        store.setGrantAccess(gA.grantId, AndroidFolderGrant.ACCESS_READ_ONLY)
        assertFalse(store.findGrantForPair("pair-a", gA.grantId)!!.allowDelete)

        store.revokeAllForPair("pair-a")
        assertTrue(store.grantsForPair("pair-a").isEmpty())
        assertEquals(1, store.grantsForPair("pair-b").size)

        val reloaded = AndroidFolderGrantStore(file)
        assertTrue(reloaded.grantsForPair("pair-a").isEmpty())
        assertEquals(gB.grantId, reloaded.grantsForPair("pair-b").single().grantId)
    }

    @Test
    fun remoteFsApiClient_executesGrantsListThumbnailUploadAndRelayOverHttps() = runBlocking {
        val heldCert = HeldCertificate.Builder().addSubjectAlternativeName("127.0.0.1").build()
        val serverCerts = HandshakeCertificates.Builder().heldCertificate(heldCert).build()
        val clientCerts = HandshakeCertificates.Builder().addTrustedCertificate(heldCert.certificate).build()

        val server = MockWebServer()
        server.useHttps(serverCerts.sslSocketFactory(), false)
        server.start()
        try {
            val apiClient = DroidBridgeApiClient { _, _, timeout ->
                OkHttpClient.Builder()
                    .protocols(listOf(Protocol.HTTP_1_1))
                    .sslSocketFactory(clientCerts.sslSocketFactory(), clientCerts.trustManager)
                    .hostnameVerifier { _, _ -> true }
                    .readTimeout(timeout, TimeUnit.SECONDS)
                    .build()
            }
            val remoteFs = RemoteFsApiClient(apiClient)
            val grantId = "33333333-3333-4333-8333-333333333333"
            val reqId = "44444444-4444-4444-8444-444444444444"

            // 1. listMacGrants
            server.enqueue(
                MockResponse().setResponseCode(200).setBody(
                    """{"v":1,"grants":[{"grantId":"$grantId","name":"Work","access":"read_write","createdAtEpochMs":1000}]}""",
                ),
            )
            val grantsRes = remoteFs.listMacGrants("127.0.0.1", server.port, "0".repeat(64), "tok")
            assertTrue(grantsRes is W2ApiResult.Success)
            assertEquals("Work", (grantsRes as W2ApiResult.Success).data.grants.single().name)

            // 2. listMacDirectory
            server.enqueue(
                MockResponse().setResponseCode(200).setBody(
                    """{"v":1,"grantId":"$grantId","path":[],"entries":[{"name":"note.txt","kind":"file","sizeBytes":5,"modifiedAtEpochMs":2000}],"nextCursor":null,"truncated":false}""",
                ),
            )
            val listRes = remoteFs.listMacDirectory("127.0.0.1", server.port, "0".repeat(64), "tok", grantId, emptyList())
            assertEquals("note.txt", (listRes as W2ApiResult.Success).data.entries.single().name)

            // 3. fetchMacThumbnail rejects oversized (> 256 KiB)
            val oversized = Buffer().write(ByteArray(260 * 1024))
            server.enqueue(
                MockResponse().setResponseCode(200)
                    .setHeader("Content-Type", "image/jpeg")
                    .setBody(oversized),
            )
            val thumbRes = remoteFs.fetchMacThumbnail("127.0.0.1", server.port, "0".repeat(64), "tok", grantId, listOf("a.jpg"))
            assertTrue(thumbRes is W2ApiResult.HttpError && thumbRes.httpCode == 413)

            // 4. uploadMacFile sends SHA-256 header and exact Content-Length
            server.enqueue(MockResponse().setResponseCode(201).setBody("""{"v":1}"""))
            val payload = "hello".toByteArray()
            val sha = java.security.MessageDigest.getInstance("SHA-256")
                .digest(payload).joinToString("") { "%02x".format(it) }
            val uploadRes = remoteFs.uploadMacFile(
                host = "127.0.0.1",
                port = server.port,
                expectedSpki = "0".repeat(64),
                bearerToken = "tok",
                grantId = grantId,
                path = listOf("hello.txt"),
                expectedSizeBytes = payload.size.toLong(),
                expectedSha256 = sha,
                openStream = { ByteArrayInputStream(payload) },
                onBytesSent = {},
            )
            assertTrue(uploadRes is W2ApiResult.Success)
            server.takeRequest() // grants
            server.takeRequest() // list
            server.takeRequest() // thumb
            val putReq = server.takeRequest()
            assertEquals("PUT", putReq.method)
            assertEquals(sha, putReq.getHeader("X-DroidBridge-Sha256"))
            assertEquals("5", putReq.getHeader("Content-Length"))

            // 5. syncAndroidGrants + pollAndroidRequests + postAndroidCommandResponse
            server.enqueue(MockResponse().setResponseCode(204))
            val syncRes = remoteFs.syncAndroidGrants(
                "127.0.0.1",
                server.port,
                "0".repeat(64),
                "tok",
                listOf(RemoteGrantDto(grantId, "Shared", "read_only", allowDelete = false, createdAtEpochMs = 10L)),
            )
            assertTrue(syncRes is W2ApiResult.Success)

            server.enqueue(
                MockResponse().setResponseCode(200).setBody(
                    """{"v":1,"requests":[{"requestId":"$reqId","op":"list","grantId":"$grantId","path":[]}]}""",
                ),
            )
            val pollRes = remoteFs.pollAndroidRequests("127.0.0.1", server.port, "0".repeat(64), "tok", waitMs = 1000L)
            assertEquals(reqId, (pollRes as W2ApiResult.Success).data.requests.single().requestId)

            server.enqueue(MockResponse().setResponseCode(204))
            val ackRes = remoteFs.postAndroidCommandResponse(
                "127.0.0.1",
                server.port,
                "0".repeat(64),
                "tok",
                AndroidRemoteCommandResponseDto(v = 1, requestId = reqId, ok = true, entries = emptyList()),
            )
            assertTrue(ackRes is W2ApiResult.Success)
            assertFalse((pollRes.data.requests.single().op == "delete"))

            // 6. search query + 410 EXPIRED cursor + rename + delete
            server.enqueue(
                MockResponse().setResponseCode(410).setBody("""{"v":1,"error":{"code":"EXPIRED","message":"Cursor expired"}}"""),
            )
            val expiredRes = remoteFs.listMacDirectory(
                "127.0.0.1",
                server.port,
                "0".repeat(64),
                "tok",
                grantId,
                emptyList(),
                query = "report",
                cursor = "100:1",
            )
            assertTrue(expiredRes is W2ApiResult.HttpError && expiredRes.httpCode == 410)

            server.enqueue(
                MockResponse().setResponseCode(200).setBody("""{"v":1,"grantId":"$grantId","path":["a.txt"],"ok":true,"newName":"b.txt"}"""),
            )
            val renameRes = remoteFs.renameMacEntry(
                "127.0.0.1",
                server.port,
                "0".repeat(64),
                "tok",
                grantId,
                listOf("a.txt"),
                "b.txt",
                expectedModifiedAtEpochMs = 1000L,
                idempotencyKey = reqId,
            )
            assertTrue(renameRes is W2ApiResult.Success)

            server.enqueue(
                MockResponse().setResponseCode(409).setBody("""{"v":1,"error":{"code":"CONFLICT","message":"Directory is not empty"}}"""),
            )
            val deleteNonEmptyRes = remoteFs.deleteMacEntry(
                "127.0.0.1",
                server.port,
                "0".repeat(64),
                "tok",
                grantId,
                listOf("nonEmptyDir"),
                expectedModifiedAtEpochMs = 1000L,
                idempotencyKey = reqId,
            )
            assertTrue(deleteNonEmptyRes is W2ApiResult.HttpError && deleteNonEmptyRes.httpCode == 409)
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun sharedFixtures_remoteV11VectorsValidateCleanly() {
        val candidates = listOf(
            File("../../Shared/REMOTE_V1_1_FIXTURES.json"),
            File("../Shared/REMOTE_V1_1_FIXTURES.json"),
            File("Shared/REMOTE_V1_1_FIXTURES.json"),
        )
        val fixtureFile = candidates.firstOrNull { it.exists() }
            ?: error("Shared/REMOTE_V1_1_FIXTURES.json not found from ${File(".").absolutePath}")
        val root = kotlinx.serialization.json.Json.parseToJsonElement(fixtureFile.readText())
            as kotlinx.serialization.json.JsonObject

        val info = ProtocolJsonParser.parseInfoResponse(root["capabilitiesInfoExample"].toString())
        assertTrue("remote_fs_v1" in info.capabilities)

        val paths = root["paths"] as kotlinx.serialization.json.JsonObject
        val unicodeArr = paths["validUnicode"] as kotlinx.serialization.json.JsonArray
        val unicodeList = unicodeArr.map { (it as kotlinx.serialization.json.JsonPrimitive).content }
        assertEquals(unicodeList, RemotePathValidator.validateSegments(unicodeList))

        val invalidArr = paths["invalidSegments"] as kotlinx.serialization.json.JsonArray
        for (item in invalidArr) {
            val seg = (item as kotlinx.serialization.json.JsonPrimitive).content
            assertThrows(ProtocolValidationException::class.java) {
                RemotePathValidator.validateSegments(listOf(seg))
            }
        }

        val pagination = root["pagination"] as kotlinx.serialization.json.JsonObject
        val listResp = RemoteFsJsonParser.parseListResponse(pagination["listResponseExample"].toString())
        assertTrue(listResp.truncated)

        val relay = root["relay"] as kotlinx.serialization.json.JsonObject
        val relayArr = relay["commands"] as kotlinx.serialization.json.JsonArray
        val relayWrap = kotlinx.serialization.json.buildJsonObject {
            put("v", kotlinx.serialization.json.JsonPrimitive(1))
            put("requests", relayArr)
        }
        val parsedCmds = RemoteFsJsonParser.parseAndroidRequestsResponse(relayWrap.toString())
        assertEquals(3, parsedCmds.requests.size)
    }

    @Test
    fun securityGate_blocksRemoteMutationsByDefault() {
        assertFalse(com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.REMOTE_MUTATIONS_ENABLED)
        assertFalse(com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.isRemoteMutationsEnabled())
        try {
            com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.testOverride = true
            assertTrue(com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.isRemoteMutationsEnabled())
        } finally {
            com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.testOverride = null
        }
        assertFalse(com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.isRemoteMutationsEnabled())
    }

    @Test
    fun sharedStreamBudget_enforcesSharedLimitAcrossW2AndRemoteFs() = runBlocking {
        val budget = com.droidbridge.android.data.SharedStreamBudget(maxPerPair = 2, maxDeviceWide = 2)
        val gate1 = kotlinx.coroutines.CompletableDeferred<Unit>()
        val gate2 = kotlinx.coroutines.CompletableDeferred<Unit>()
        val thirdStarted = java.util.concurrent.atomic.AtomicBoolean(false)

        val job1 = launch(kotlinx.coroutines.Dispatchers.Default) {
            budget.withStreamPermit("pair-1") { gate1.await() }
        }
        val job2 = launch(kotlinx.coroutines.Dispatchers.Default) {
            budget.withStreamPermit("pair-2") { gate2.await() }
        }
        var attempts = 0
        while (budget.currentActiveStreams() < 2 && attempts < 50) {
            kotlinx.coroutines.delay(10)
            attempts++
        }
        assertEquals(2, budget.currentActiveStreams())

        val job3 = launch(kotlinx.coroutines.Dispatchers.Default) {
            budget.withStreamPermit("pair-1") {
                thirdStarted.set(true)
            }
        }
        kotlinx.coroutines.delay(40)
        assertFalse(thirdStarted.get())

        gate1.complete(Unit)
        job1.join()
        job3.join()
        assertTrue(thirdStarted.get())

        gate2.complete(Unit)
        job2.join()
        assertEquals(0, budget.currentActiveStreams())
    }

    @Test
    fun folderGrantStore_revokeAllForPairIsolatesPeersAndPreservesReadOnlyDefault() {
        val tempFile = java.io.File.createTempFile("grants_isolation", ".json")
        tempFile.deleteOnExit()
        val store = com.droidbridge.android.data.remotefs.AndroidFolderGrantStore(tempFile)
        val grantA = store.addGrantByUriString(
            pairId = "pair-mac-a",
            treeUriString = "content://com.android.externalstorage.documents/tree/primary%3ADocuments",
            displayName = "Documents",
        )
        val grantB = store.addGrantByUriString(
            pairId = "pair-mac-b",
            treeUriString = "content://com.android.externalstorage.documents/tree/primary%3ADownload",
            displayName = "Download",
        )
        assertEquals(
            com.droidbridge.android.data.remotefs.AndroidFolderGrant.ACCESS_READ_ONLY,
            grantA.access,
        )
        assertFalse(grantA.allowDelete)

        val revoked = store.revokeAllForPair("pair-mac-a")
        assertEquals(1, revoked.size)
        assertEquals(grantA.grantId, revoked.first().grantId)
        assertTrue(store.grantsForPair("pair-mac-a").isEmpty())
        assertEquals(listOf(grantB.grantId), store.grantsForPair("pair-mac-b").map { it.grantId })
    }

    @Test
    fun folderGrant_toDtoCapsDeletePermissionWhenReadOnly() {
        val readOnlyWithFlag = com.droidbridge.android.data.remotefs.AndroidFolderGrant(
            grantId = "g1",
            pairId = "pair-a",
            treeUri = "content://tree/1",
            name = "Docs",
            access = com.droidbridge.android.data.remotefs.AndroidFolderGrant.ACCESS_READ_ONLY,
            allowDelete = true,
            createdAtEpochMs = 1L,
        )
        assertFalse(readOnlyWithFlag.toDto().allowDelete)

        val readWriteWithFlag = readOnlyWithFlag.copy(
            access = com.droidbridge.android.data.remotefs.AndroidFolderGrant.ACCESS_READ_WRITE,
            allowDelete = true,
        )
        assertTrue(readWriteWithFlag.toDto().allowDelete)
    }

    @Test
    fun folderGrantStore_persistsGrantsAcrossStoreReload() {
        val tempFile = java.io.File.createTempFile("grants_reload", ".json")
        tempFile.deleteOnExit()
        val store1 = com.droidbridge.android.data.remotefs.AndroidFolderGrantStore(tempFile)
        val added = store1.addGrantByUriString(
            pairId = "pair-mac-air",
            treeUriString = "content://com.android.externalstorage.documents/tree/primary%3ADCIM",
            displayName = "DCIM",
        )

        val store2 = com.droidbridge.android.data.remotefs.AndroidFolderGrantStore(tempFile)
        val reloaded = store2.grantsForPair("pair-mac-air")
        assertEquals(1, reloaded.size)
        assertEquals(added.grantId, reloaded.first().grantId)
        assertEquals("DCIM", reloaded.first().name)
        assertEquals("read_only", reloaded.first().access)
    }

    @Test
    fun encodeAndroidGrantsSync_includesVersionAndAllowDeleteDefaults() {
        val dto = RemoteGrantDto(
            grantId = "0752be65-f86c-4f5f-98be-724afd4554b5",
            name = "media",
            access = "read_only",
            allowDelete = false,
            createdAtEpochMs = 1797366285145L,
        )
        val encoded = RemoteFsJsonParser.encodeAndroidGrantsSync(listOf(dto))
        assertTrue("Expected \"v\":1 in $encoded", encoded.contains("\"v\":1"))
        assertTrue("Expected \"allowDelete\":false in $encoded", encoded.contains("\"allowDelete\":false"))
    }
}
