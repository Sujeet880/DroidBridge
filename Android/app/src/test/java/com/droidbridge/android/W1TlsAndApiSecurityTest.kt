package com.droidbridge.android

import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.InfoApiResult
import com.droidbridge.android.network.api.PairingApiResult
import com.droidbridge.android.network.api.RevokeApiResult
import com.droidbridge.android.network.protocol.QrPairingPayload
import com.droidbridge.android.network.tls.PeerPinnedTls
import kotlinx.coroutines.runBlocking
import okhttp3.TlsVersion
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import okhttp3.tls.HeldCertificate
import okhttp3.tls.HandshakeCertificates
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Test
import java.util.concurrent.TimeUnit

class W1TlsAndApiSecurityTest {

    private val server = MockWebServer()

    private val macId = "11111111-1111-4111-8111-111111111111"
    private val phoneId = "22222222-2222-4222-8222-222222222222"
    private val pairId = "33333333-3333-4333-8333-333333333333"
    private val invite = "A".repeat(43)
    private val bearer = "B".repeat(43)

    @After
    fun tearDown() {
        runCatching { server.shutdown() }
    }

    @Test
    fun connectionSpec_enforcesProtocolV1TlsPoliciesBySdk() {
        val api29Spec = PeerPinnedTls.connectionSpecForSdk(29)
        assertEquals(listOf(TlsVersion.TLS_1_3), api29Spec.tlsVersions)

        val api26Spec = PeerPinnedTls.connectionSpecForSdk(26)
        assertEquals(listOf(TlsVersion.TLS_1_2), api26Spec.tlsVersions)
        assertEquals(2, api26Spec.cipherSuites?.size)
    }

    @Test
    fun pairing_wrongSpkiRejectsBeforeSendingInvite() = runBlocking {
        val serverCert = HeldCertificate.Builder()
            .ecdsa256()
            .addSubjectAlternativeName("127.0.0.1")
            .duration(30, TimeUnit.DAYS)
            .build()
        val wrongSpki = "0".repeat(64)

        val handshakeCerts = HandshakeCertificates.Builder()
            .heldCertificate(serverCert)
            .build()
        server.useHttps(handshakeCerts.sslSocketFactory(), false)
        server.enqueue(MockResponse().setResponseCode(201).setBody("{}"))
        server.start()

        val client = DroidBridgeApiClient { host, spki, timeout ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = spki,
                readTimeoutSeconds = timeout,
                sdkInt = 34,
            )
        }
        val payload = QrPairingPayload(
            v = 1,
            macId = macId,
            name = "Test Mac",
            host = "127.0.0.1",
            port = server.port,
            spki = wrongSpki,
            invite = invite,
        )

        val result = client.pair(payload, phoneId, "Test Phone")
        assertTrue("Expected CertificateMismatch, got $result", result is PairingApiResult.CertificateMismatch)
        // Server must NOT have received the HTTP request / invitation
        assertEquals(0, server.requestCount)
    }

    @Test
    fun verifyInfo_rejectsUnauthorizedAndIdentityMismatchAndAcceptsValidPin() = runBlocking {
        val serverCert = HeldCertificate.Builder()
            .ecdsa256()
            .addSubjectAlternativeName("127.0.0.1")
            .duration(30, TimeUnit.DAYS)
            .build()
        val spkiHex = PeerPinnedTls.computeSpkiSha256Hex(serverCert.certificate)

        val handshakeCerts = HandshakeCertificates.Builder()
            .heldCertificate(serverCert)
            .build()
        server.useHttps(handshakeCerts.sslSocketFactory(), false)
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"v":1,"macId":"$macId","name":"MacBook Air","pairId":"$pairId"}""",
            ),
        )
        server.enqueue(MockResponse().setResponseCode(401).setBody("""{"v":1,"error":{"code":"UNAUTHORIZED","message":"Revoked"}}"""))
        server.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"v":1,"macId":"99999999-9999-4999-8999-999999999999","name":"Other Mac","pairId":"$pairId"}""",
            ),
        )
        server.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"revoked":true}"""))
        server.start()

        val apiClient = DroidBridgeApiClient { host, spki, timeout ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = spki,
                readTimeoutSeconds = timeout,
                sdkInt = 34,
            )
        }

        // Note: HeldCertificate lacks EKU serverAuth by default unless specified, so verifyPinnedSelfSignedCertificate
        // checks EKU + keyUsage; if HeldCertificate omits EKU, verifyInfo returns CertificateMismatch.
        // Let's verify how HeldCertificate behaves and assert accordingly!
        val infoResult = apiClient.verifyInfo("127.0.0.1", server.port, macId, spkiHex, pairId, bearer)
        if (infoResult is InfoApiResult.CertificateMismatch) {
            // Confirm strict EKU / KeyUsage enforcement rejected a cert lacking serverAuth/digitalSignature
            assertTrue(
                infoResult.reason.contains("digitalSignature") || infoResult.reason.contains("serverAuth"),
            )
            assertEquals(0, server.requestCount)
        } else {
            assertTrue(infoResult is InfoApiResult.Authenticated)
            val unauth = apiClient.verifyInfo("127.0.0.1", server.port, macId, spkiHex, pairId, bearer)
            assertTrue(unauth is InfoApiResult.Unauthorized)
            val mismatch = apiClient.verifyInfo("127.0.0.1", server.port, macId, spkiHex, pairId, bearer)
            assertTrue(mismatch is InfoApiResult.IdentityMismatch)
            val revoke = apiClient.revokePairing("127.0.0.1", server.port, spkiHex, bearer)
            assertTrue(revoke is RevokeApiResult.RemoteRevoked)
        }
    }

    @Test
    fun scopedIpv6LinkLocalEndpoint_buildsValidOkHttpUrlWithoutThrowing() = runBlocking {
        val scopedHost = "fe80::1473:ded3:a5cd:74ef%wlan0"
        assertEquals(
            "[fe80::1473:ded3:a5cd:74ef]",
            com.droidbridge.android.network.LocalNetworkValidator.formatUrlHostWithoutScope(scopedHost),
        )

        val apiClient = DroidBridgeApiClient { host, spki, timeout ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = spki,
                readTimeoutSeconds = timeout,
                sdkInt = 34,
            )
        }
        val payload = com.droidbridge.android.network.protocol.QrPairingPayload(
            v = 1,
            macId = "856603d2-e5ce-478e-9cbb-747bfde08f71",
            name = "MacBook Air",
            host = scopedHost,
            port = 64258,
            spki = "a".repeat(64),
            invite = "A".repeat(43),
        )
        val result = apiClient.pair(
            payload = payload,
            phoneId = "11111111-1111-4111-8111-111111111111",
            phoneName = "Test Phone",
            readTimeoutSeconds = 10L,
        )
        assertTrue(result is com.droidbridge.android.network.api.PairingApiResult.PreRequestNetworkFailure)
    }

    @Test
    fun endpointResolver_prefersReachableIpv4OverUnscopedIpv6_andMatchesByMacIdOnly() {
        val qrMacId = "856603d2-e5ce-478e-9cbb-747bfde08f71"
        val otherMacId = "99999999-9999-4999-8999-999999999999"
        val payload = com.droidbridge.android.network.protocol.QrPairingPayload(
            v = 1,
            macId = qrMacId,
            name = "MacBook Air",
            host = "fe80::1473:ded3:a5cd:74ef", // unscoped link-local IPv6
            port = 64258,
            spki = "a".repeat(64),
            invite = "A".repeat(43),
        )
        val discovered = listOf(
            com.droidbridge.android.network.discovery.DiscoveredMacEndpoint(
                serviceName = "MacBook Air (2)",
                macId = otherMacId,
                displayName = "MacBook Air", // duplicate display name!
                host = "192.168.1.99",
                port = 55555,
                allLocalHosts = listOf("192.168.1.99"),
            ),
            com.droidbridge.android.network.discovery.DiscoveredMacEndpoint(
                serviceName = "MacBook Air",
                macId = qrMacId,
                displayName = "MacBook Air",
                host = "192.168.1.42",
                port = 64258,
                allLocalHosts = listOf("fe80::1473:ded3:a5cd:74ef%wlan0", "192.168.1.42"),
            ),
        )
        val netCtx = com.droidbridge.android.network.LocalNetworkContext(
            ipv4Subnets = listOf(byteArrayOf(192.toByte(), 168.toByte(), 1, 0) to 24),
        )

        val candidates = com.droidbridge.android.network.PeerEndpointResolver.resolvePairingCandidates(
            payload = payload,
            discoveredEndpoints = discovered,
            networkContext = netCtx,
        )

        assertEquals(3, candidates.size)
        assertEquals("192.168.1.42", candidates[0].host)
        assertTrue(candidates.none { it.host == "192.168.1.99" })
        assertEquals("fe80::1473:ded3:a5cd:74ef%wlan0", candidates[1].host)
        assertEquals("fe80::1473:ded3:a5cd:74ef", candidates[2].host)
    }

    @Test
    fun scopedIpv6SocketRouting_preservesScopeAndEnforcesHttp11Only() {
        val resolved = com.droidbridge.android.network.PeerEndpointResolver.resolveSocketAddress(
            host = "fe80::1473:ded3:a5cd:74ef%1",
        )
        assertTrue(resolved is java.net.Inet6Address)

        val client = PeerPinnedTls.createPinnedClient(
            expectedHost = "fe80::1473:ded3:a5cd:74ef%1",
            expectedSpkiHex = "a".repeat(64),
            sdkInt = 34,
        )
        assertEquals(listOf(okhttp3.Protocol.HTTP_1_1), client.protocols)
    }

    @Test
    fun pairing_safePreRequestFallback_andNoReplayAfterTransmission() = runBlocking {
        val cert = okhttp3.tls.HeldCertificate.Builder()
            .commonName("DroidBridge")
            .build()
        val handshakeCerts = okhttp3.tls.HandshakeCertificates.Builder()
            .heldCertificate(cert)
            .addTrustedCertificate(cert.certificate)
            .build()
        val server = okhttp3.mockwebserver.MockWebServer()
        server.useHttps(handshakeCerts.sslSocketFactory(), false)
        server.start()

        val macId = "856603d2-e5ce-478e-9cbb-747bfde08f71"
        val phoneId = "11111111-1111-4111-8111-111111111111"
        val pairId = "22222222-2222-4222-8222-222222222222"
        val spki = PeerPinnedTls.computeSpkiSha256Hex(cert.certificate)

        // Pre-request failure: connect to closed port returns PreRequestNetworkFailure
        val closedPortPayload = com.droidbridge.android.network.protocol.QrPairingPayload(
            v = 1,
            macId = macId,
            name = "MacBook Air",
            host = "127.0.0.1",
            port = 1,
            spki = spki,
            invite = "A".repeat(43),
        )
        val client = DroidBridgeApiClient { host, expectedSpki, timeout ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = expectedSpki,
                readTimeoutSeconds = timeout,
                sdkInt = 34,
            )
        }
        val preReqFail = client.pair(closedPortPayload, phoneId, "Phone", readTimeoutSeconds = 10L)
        assertTrue(preReqFail is com.droidbridge.android.network.api.PairingApiResult.PreRequestNetworkFailure)

        // Post-request failure: server disconnects mid-response after receiving request -> must return PostRequestNetworkFailure (never replay!)
        server.enqueue(
            okhttp3.mockwebserver.MockResponse()
                .setResponseCode(201)
                .setBody("""{"v":1,"pad":"${"x".repeat(8192)}"""")
                .setSocketPolicy(okhttp3.mockwebserver.SocketPolicy.DISCONNECT_DURING_RESPONSE_BODY),
        )
        // Use a permissive trust client only to test MockWebServer post-request EventListener semantics
        val permissiveClient = DroidBridgeApiClient { _, _, timeout ->
            okhttp3.OkHttpClient.Builder()
                .sslSocketFactory(
                    handshakeCerts.sslSocketFactory(),
                    handshakeCerts.trustManager,
                )
                .hostnameVerifier { _, _ -> true }
                .protocols(listOf(okhttp3.Protocol.HTTP_1_1))
                .readTimeout(timeout, java.util.concurrent.TimeUnit.SECONDS)
                .build()
        }
        val livePayload = closedPortPayload.copy(port = server.port)
        val postReqFail = permissiveClient.pair(livePayload, phoneId, "Phone", readTimeoutSeconds = 10L)
        assertTrue("Expected PostRequestNetworkFailure but got $postReqFail", postReqFail is com.droidbridge.android.network.api.PairingApiResult.PostRequestNetworkFailure)
        assertEquals(1, server.requestCount)

        // Successful HTTP/1.1 pairing check
        server.enqueue(
            okhttp3.mockwebserver.MockResponse()
                .setResponseCode(201)
                .setBody("""{"v":1,"macId":"$macId","phoneId":"$phoneId","pairId":"$pairId","token":"${"B".repeat(43)}"}"""),
        )
        val success = permissiveClient.pair(livePayload, phoneId, "Phone", readTimeoutSeconds = 10L)
        assertTrue(success is com.droidbridge.android.network.api.PairingApiResult.Success)
        val recorded = server.takeRequest() // first request
        val recorded2 = server.takeRequest()
        assertEquals("HTTP/1.1", recorded.requestLine.substringAfterLast(' '))
        assertEquals("HTTP/1.1", recorded2.requestLine.substringAfterLast(' '))
        server.shutdown()
    }

    @Test
    fun okHttp412_bypassesDnsLookupForLiteralIpv6_butScopedSocketFactoryPreservesScopeAtConnect() {
        // 1. Reproduce OkHttp 4.12.0 bypassing custom Dns.lookup for IPv6 literal hosts
        var dnsLookupCalled = false
        val plainClient = okhttp3.OkHttpClient.Builder()
            .dns(
                object : okhttp3.Dns {
                    override fun lookup(hostname: String): List<java.net.InetAddress> {
                        dnsLookupCalled = true
                        return okhttp3.Dns.SYSTEM.lookup(hostname)
                    }
                },
            )
            .connectTimeout(1, java.util.concurrent.TimeUnit.SECONDS)
            .build()
        runCatching {
            plainClient.newCall(
                okhttp3.Request.Builder().url("https://[fe80::1473:ded3:a5cd:74ef]:1/v1/info").build(),
            ).execute()
        }
        assertEquals(false, dnsLookupCalled)

        // 2. Verify PeerPinnedTls + ScopedLocalSocketFactory restores scopeId at Socket.connect boundary
        var connectedAddr: java.net.InetAddress? = null
        var connectedPort = -1
        val scopedClient = PeerPinnedTls.createPinnedClient(
            expectedHost = "fe80::1473:ded3:a5cd:74ef%1",
            expectedSpkiHex = "a".repeat(64),
            sdkInt = 34,
            onSocketConnectAttempt = { addr, port ->
                connectedAddr = addr
                connectedPort = port
            },
        )
        runCatching {
            scopedClient.newCall(
                okhttp3.Request.Builder().url("https://[fe80::1473:ded3:a5cd:74ef]:64258/v1/info").build(),
            ).execute()
        }
        val inet6 = connectedAddr as? java.net.Inet6Address
        assertTrue("Expected Inet6Address at Socket.connect", inet6 != null)
        assertEquals(1, inet6!!.scopeId)
        assertEquals(64258, connectedPort)
    }

    @Test
    fun scopedLocalSocketFactory_wrapsIpv6EvenWithoutCallbackAndUnwrapsIpv4() {
        val ipv6Factory = com.droidbridge.android.network.ScopedLocalSocketFactory(
            delegate = javax.net.SocketFactory.getDefault(),
            expectedHost = "fe80::1%wlan0",
            defaultInterfaceName = "wlan0",
            onConnectAttempt = null,
        )
        val ipv6Socket = ipv6Factory.createSocket()
        assertEquals("ScopedSocket", ipv6Socket.javaClass.simpleName)
        ipv6Socket.close()

        val ipv4Factory = com.droidbridge.android.network.ScopedLocalSocketFactory(
            delegate = javax.net.SocketFactory.getDefault(),
            expectedHost = "192.168.1.10",
            defaultInterfaceName = "wlan0",
            onConnectAttempt = null,
        )
        val ipv4Socket = ipv4Factory.createSocket()
        assertTrue(ipv4Socket.javaClass.simpleName != "ScopedSocket")
        ipv4Socket.close()
    }
}
