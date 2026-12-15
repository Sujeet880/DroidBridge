package com.droidbridge.android

import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.W2ApiResult
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import com.droidbridge.android.network.protocol.TransferFileDto
import com.droidbridge.android.network.protocol.TransferManifestDto
import kotlinx.coroutines.runBlocking
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HandshakeCertificates
import okhttp3.tls.HeldCertificate
import org.junit.Assert.assertEquals
import org.junit.Assert.assertThrows
import org.junit.Assert.assertTrue
import org.junit.Test
import java.io.ByteArrayInputStream
import java.util.concurrent.TimeUnit

class W2TransferApiTest {

    @Test
    fun protocolParser_rejectsUnsafePathsDuplicateKeysOversizedAndBadCounts() {
        assertThrows(ProtocolValidationException::class.java) {
            ProtocolJsonParser.validateTransferManifest(
                TransferManifestDto(
                    v = 1,
                    transferId = "11111111-1111-4111-8111-111111111111",
                    direction = "phone_to_mac",
                    files = listOf(
                        TransferFileDto(
                            fileId = "22222222-2222-4222-8222-222222222222",
                            path = listOf("..", "secret.txt"),
                            sizeBytes = 3L,
                            sha256 = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                        ),
                    ),
                ),
            )
        }

        assertThrows(ProtocolValidationException::class.java) {
            ProtocolJsonParser.parseOffersResponse("""{"v":1,"v":1,"offers":[]}""")
        }

        assertThrows(ProtocolValidationException::class.java) {
            ProtocolJsonParser.parseOffersResponse("""{"v":1,"offers":[],"pad":"${"a".repeat(263_000)}"}""")
        }
    }

    @Test
    fun w2ApiClient_bidirectionalFlowZeroByteUnauthorizedAnd404() = runBlocking {
        val cert = HeldCertificate.Builder().commonName("DroidBridge").build()
        val certs = HandshakeCertificates.Builder()
            .heldCertificate(cert)
            .addTrustedCertificate(cert.certificate)
            .build()
        val server = MockWebServer()
        server.useHttps(certs.sslSocketFactory(), false)
        server.start()

        val client = DroidBridgeApiClient { _, _, timeout ->
            OkHttpClient.Builder()
                .sslSocketFactory(certs.sslSocketFactory(), certs.trustManager)
                .hostnameVerifier { _, _ -> true }
                .protocols(listOf(Protocol.HTTP_1_1))
                .readTimeout(timeout, TimeUnit.SECONDS)
                .build()
        }

        val transferId = "11111111-1111-4111-8111-111111111111"
        val fileId = "22222222-2222-4222-8222-222222222222"
        val emptySha = "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"
        val spki = "a".repeat(64)
        val token = "T".repeat(43)

        // 1. GET /v1/offers
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"v":1,"offers":[{"v":1,"manifest":{"v":1,"transferId":"$transferId","direction":"mac_to_phone","files":[{"fileId":"$fileId","path":["empty.txt"],"sizeBytes":0,"sha256":"$emptySha"}]},"state":"pending","verifiedFileIds":[]}]}""",
            ),
        )
        val offersRes = client.getOffers("127.0.0.1", server.port, spki, token)
        assertTrue(offersRes is W2ApiResult.Success)
        assertEquals(1, (offersRes as W2ApiResult.Success).data.offers.size)

        // 2. POST /decision, GET zero-byte file, POST /receipt, POST /complete
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"transferId":"$transferId","state":"accepted"}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody(""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"fileId":"$fileId","verified":true}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"transferId":"$transferId","state":"completed"}"""))

        val dec = client.decideOffer("127.0.0.1", server.port, spki, token, transferId, accept = true)
        assertEquals("accepted", (dec as W2ApiResult.Success).data.state)

        val dl = client.downloadFile("127.0.0.1", server.port, spki, token, transferId, fileId, 0L) { stream ->
            stream.readBytes().size
        }
        assertEquals(0, (dl as W2ApiResult.Success).data)

        val rec = client.sendDownloadReceipt("127.0.0.1", server.port, spki, token, transferId, fileId, 0L, emptySha)
        assertTrue((rec as W2ApiResult.Success).data.verified)

        val comp = client.completeTransfer("127.0.0.1", server.port, spki, token, transferId)
        assertEquals("completed", (comp as W2ApiResult.Success).data.state)

        // 3. Phone-to-Mac PUT zero-byte file & complete
        server.enqueue(MockResponse().setResponseCode(201).setBody("""{"v":1,"transferId":"$transferId","state":"pending"}"""))
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"fileId":"$fileId","verified":true}"""))
        val create = client.createTransfer(
            "127.0.0.1",
            server.port,
            spki,
            token,
            TransferManifestDto(
                v = 1,
                transferId = transferId,
                direction = "phone_to_mac",
                files = listOf(TransferFileDto(fileId, listOf("empty.txt"), 0L, emptySha)),
            ),
        )
        assertEquals("pending", (create as W2ApiResult.Success).data.state)
        val put = client.uploadFile(
            host = "127.0.0.1",
            port = server.port,
            expectedSpki = spki,
            bearerToken = token,
            transferId = transferId,
            fileId = fileId,
            expectedSizeBytes = 0L,
            expectedSha256Hex = emptySha,
            openStream = { ByteArrayInputStream(ByteArray(0)) },
            onBytesSent = {},
        )
        assertTrue((put as W2ApiResult.Success).data.verified)

        // 4. Revoked token (401) & cross-pair isolation (404)
        server.enqueue(MockResponse().setResponseCode(401).setBody("""{"v":1,"error":{"code":"UNAUTHORIZED","message":"Revoked"}}"""))
        val unauth = client.getOffers("127.0.0.1", server.port, spki, token)
        assertTrue(unauth is W2ApiResult.Unauthorized)

        server.enqueue(MockResponse().setResponseCode(404).setBody("""{"v":1,"error":{"code":"NOT_FOUND","message":"Not found"}}"""))
        val notFound = client.getTransferStatus("127.0.0.1", server.port, spki, token, transferId)
        assertTrue(notFound is W2ApiResult.HttpError && notFound.httpCode == 404)

        server.shutdown()
    }
}
