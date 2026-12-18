package com.droidbridge.android

import com.droidbridge.android.data.AuthenticatedPeerConnection
import com.droidbridge.android.data.textbridge.SentTextStatus
import com.droidbridge.android.data.textbridge.TextBridgeJsonParser
import com.droidbridge.android.data.textbridge.TextBridgeMessageDto
import com.droidbridge.android.data.textbridge.TextBridgeRepository
import com.droidbridge.android.data.textbridge.TextBridgeValidation
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.TextBridgeApiClient
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import kotlinx.coroutines.runBlocking
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertFalse
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertNull
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.File
import java.util.UUID

class TextBridgeTest {

    @Test
    fun fixturesFile_parsesAndValidatesDeterministicSchemas() {
        val candidates = listOf(
            File("../../Shared/TEXT_BRIDGE_FIXTURES.json"),
            File("../Shared/TEXT_BRIDGE_FIXTURES.json"),
            File("Shared/TEXT_BRIDGE_FIXTURES.json"),
        )
        val fixtureFile = candidates.firstOrNull { it.exists() }
        requireNotNull(fixtureFile) { "Shared/TEXT_BRIDGE_FIXTURES.json not found" }
        val root = Json.parseToJsonElement(fixtureFile.readText()) as JsonObject

        val info = ProtocolJsonParser.parseInfoResponse(root["capabilitiesInfoExample"].toString())
        assertTrue(TextBridgeValidation.CAPABILITY_TEXT_BRIDGE_V1 in info.capabilities)

        val validArr = root["validMessages"] as JsonArray
        for (item in validArr) {
            val obj = item as JsonObject
            val msg = TextBridgeMessageDto(
                v = (obj["v"] as JsonPrimitive).content.toInt(),
                messageId = (obj["messageId"] as JsonPrimitive).content,
                text = (obj["text"] as JsonPrimitive).content,
                createdAtEpochMs = (obj["createdAtEpochMs"] as JsonPrimitive).content.toLong(),
            )
            assertTrue("Expected valid fixture message", TextBridgeValidation.isValidIncomingMessage(msg))
        }

        val invalidArr = root["invalidTexts"] as JsonArray
        for (item in invalidArr) {
            val text = ((item as JsonObject)["text"] as JsonPrimitive).content
            assertNotNull(TextBridgeValidation.validateOutgoingText(text))
        }

        val inbox = TextBridgeJsonParser.parseInboxResponse(root["inboxResponseExample"].toString())
        assertEquals(1, inbox.messages.size)
        assertTrue(TextBridgeValidation.isValidIncomingMessage(inbox.messages.first()))

        val ackObj = (root["ackResponse"] as JsonObject)["body"].toString()
        val ack = TextBridgeJsonParser.parseAckResponse(ackObj)
        assertEquals("delivered", ack.state)
    }

    @Test
    fun validation_enforcesExact64KiBUtf8BoundaryAndPreservesWhitespace() {
        val exact64KiB = "a".repeat(TextBridgeValidation.MAX_UTF8_BYTES)
        assertNull(TextBridgeValidation.validateOutgoingText(exact64KiB))

        val over64KiB = "a".repeat(TextBridgeValidation.MAX_UTF8_BYTES + 1)
        assertNotNull(TextBridgeValidation.validateOutgoingText(over64KiB))

        // Multi-byte UTF-8 (Hindi + emoji) should be measured in UTF-8 bytes, not char length
        val multiByte = "नमस्ते 🙏".repeat(4000)
        assertTrue(multiByte.length < TextBridgeValidation.MAX_UTF8_BYTES)
        assertTrue(TextBridgeValidation.utf8ByteCount(multiByte) > TextBridgeValidation.MAX_UTF8_BYTES)
        assertNotNull(TextBridgeValidation.validateOutgoingText(multiByte))

        // Leading/trailing whitespace & formatting preserved when non-whitespace content exists
        val formatted = "  line1\n\tline2  "
        assertNull(TextBridgeValidation.validateOutgoingText(formatted))
        assertNotNull(TextBridgeValidation.validateOutgoingText("   \n\t  "))
    }

    @Test
    fun repository_sendReceiveAckConflictCapAndRevocation() = runBlocking {
        val cert = HeldCertificate.Builder().addSubjectAlternativeName("127.0.0.1").build()
        val serverCerts = HandshakeCertificates.Builder().heldCertificate(cert).build()
        val clientCerts = HandshakeCertificates.Builder().addTrustedCertificate(cert.certificate).build()

        val server = MockWebServer()
        server.useHttps(serverCerts.sslSocketFactory(), false)
        server.start()
        try {
            val apiClient = DroidBridgeApiClient { _, _, _ ->
                OkHttpClient.Builder()
                    .protocols(listOf(Protocol.HTTP_1_1))
                    .sslSocketFactory(clientCerts.sslSocketFactory(), clientCerts.trustManager)
                    .hostnameVerifier { _, _ -> true }
                    .build()
            }
            val textApi = TextBridgeApiClient(apiClient)
            val repo = TextBridgeRepository(textApi)
            val peerA = AuthenticatedPeerConnection(
                macId = "mac-a",
                displayName = "MacBook Air",
                host = "127.0.0.1",
                port = server.port,
                spkiSha256 = "unused-in-mock",
                pairId = "pair-a",
                bearerToken = "token-a",
                supportsRemoteFs = true,
                supportsTextBridge = true,
            )
            val peerB = peerA.copy(
                macId = "mac-b",
                displayName = "MacBook Pro",
                pairId = "pair-b",
                bearerToken = "token-b",
            )

            // 1) Send Unicode + multiline text -> HTTP 201 accepted
            val msgId = UUID.randomUUID().toString()
            val sampleText = "  नमस्ते 🚀\nLine 2  "
            server.enqueue(
                MockResponse()
                    .setResponseCode(201)
                    .setBody("""{"v":1,"messageId":"$msgId","state":"accepted"}"""),
            )
            val sendOk = repo.sendText(peerA, sampleText, messageId = msgId)
            assertTrue(sendOk.isSuccess)
            val req1 = server.takeRequest()
            assertEquals("POST", req1.method)
            assertEquals("/v1/text/messages", req1.path)
            assertEquals("Bearer token-a", req1.getHeader("Authorization"))
            assertEquals(SentTextStatus.DELIVERED, repo.sentMessages.value.first().status)
            assertEquals(sampleText, repo.sentMessages.value.first().text)

            // 2) Conflicting duplicate -> HTTP 409 Failed
            server.enqueue(
                MockResponse()
                    .setResponseCode(409)
                    .setBody("""{"v":1,"error":{"code":"conflict","message":"Conflict"}}"""),
            )
            val conflictRes = repo.sendText(peerA, "different", messageId = msgId)
            assertTrue(conflictRes.isFailure)
            assertEquals(SentTextStatus.FAILED, repo.sentMessages.value.first().status)

            // 3) Legacy peer without text_bridge_v1 -> rejected cleanly without network call
            val legacyPeer = peerA.copy(supportsTextBridge = false)
            assertTrue(repo.sendText(legacyPeer, "hello").isFailure)

            // 4) Poll inbox -> 25 messages received & acked, capped at 20 in memory, pair isolation
            val bulkMsgs = (1..25).joinToString(",") { idx ->
                val id = UUID(0L, idx.toLong()).toString()
                """{"v":1,"messageId":"$id","text":"Msg $idx","createdAtEpochMs":${1765800000000L + idx}}"""
            }
            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"messages":[$bulkMsgs]}"""))
            repeat(25) { idx ->
                val id = UUID(0L, (idx + 1).toLong()).toString()
                server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"messageId":"$id","state":"delivered"}"""))
            }
            repo.pollInboxForPeer(peerA)
            assertEquals(20, repo.receivedMessages.value.size)

            // Peer B receives one message; revoking Peer A clears only Peer A's messages
            val idB = UUID.randomUUID().toString()
            server.enqueue(
                MockResponse()
                    .setResponseCode(200)
                    .setBody("""{"v":1,"messages":[{"v":1,"messageId":"$idB","text":"From Pro","createdAtEpochMs":1765800009999}]}"""),
            )
            server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"messageId":"$idB","state":"delivered"}"""))
            repo.pollInboxForPeer(peerB)
            assertEquals(21, repo.receivedMessages.value.size)
            assertEquals(20, repo.receivedMessages.value.count { it.pairId == "pair-a" })
            assertEquals(1, repo.receivedMessages.value.count { it.pairId == "pair-b" })
            assertTrue(repo.receivedMessages.value.any { it.pairId == "pair-b" })

            // Conversation filtering isolates pair-a vs pair-b
            val convA = com.droidbridge.android.ui.TextBridgeViewModel.filterByPair(
                repo.receivedMessages.value,
                "pair-a",
            ) { it.pairId }
            val convB = com.droidbridge.android.ui.TextBridgeViewModel.filterByPair(
                repo.receivedMessages.value,
                "pair-b",
            ) { it.pairId }
            assertEquals(20, convA.size)
            assertEquals(1, convB.size)
            assertTrue(convA.all { it.pairId == "pair-a" })
            assertTrue(convB.all { it.pairId == "pair-b" })

            // Notification suppression applies only to the currently visible pairId
            assertTrue(
                com.droidbridge.android.notifications.TransferNotificationManager
                    .shouldSuppressNotificationForPair("pair-a", "pair-a"),
            )
            assertFalse(
                com.droidbridge.android.notifications.TransferNotificationManager
                    .shouldSuppressNotificationForPair("pair-b", "pair-a"),
            )
            assertFalse(
                com.droidbridge.android.notifications.TransferNotificationManager
                    .shouldSuppressNotificationForPair("pair-a", null),
            )

            repo.clearForPair("pair-a")
            assertEquals(1, repo.receivedMessages.value.size)
            assertEquals("pair-b", repo.receivedMessages.value.first().pairId)
            assertFalse(repo.sentMessages.value.any { it.pairId == "pair-a" })

            repo.clearAllReceived()
            assertTrue(repo.receivedMessages.value.isEmpty())
        } finally {
            server.shutdown()
        }
    }

    @Test
    fun deviceSelectionNavigationPolicy_returnsHomeOnlyWhenInitiatedFromHome() {
        assertTrue(
            com.droidbridge.android.ui.navigation.DeviceSelectionNavigationPolicy
                .shouldReturnHomeAfterSelection(initiatedFromHome = true),
        )
        assertFalse(
            com.droidbridge.android.ui.navigation.DeviceSelectionNavigationPolicy
                .shouldReturnHomeAfterSelection(initiatedFromHome = false),
        )
    }
}
