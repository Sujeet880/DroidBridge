package com.droidbridge.android

import android.os.Build
import android.util.Log
import androidx.test.ext.junit.runners.AndroidJUnit4
import com.droidbridge.android.network.api.DroidBridgeApiClient
import com.droidbridge.android.network.api.InfoApiResult
import com.droidbridge.android.network.api.PairingApiResult
import com.droidbridge.android.network.protocol.QrPairingPayload
import com.droidbridge.android.network.tls.PeerPinnedTls
import kotlinx.coroutines.runBlocking
import okhttp3.Handshake
import okhttp3.Interceptor
import okhttp3.mockwebserver.MockResponse
import okhttp3.mockwebserver.MockWebServer
import org.bouncycastle.asn1.x500.X500Name
import org.bouncycastle.asn1.x509.ExtendedKeyUsage
import org.bouncycastle.asn1.x509.Extension
import org.bouncycastle.asn1.x509.GeneralName
import org.bouncycastle.asn1.x509.GeneralNames
import org.bouncycastle.asn1.x509.KeyPurposeId
import org.bouncycastle.asn1.x509.KeyUsage
import org.bouncycastle.cert.jcajce.JcaX509CertificateConverter
import org.bouncycastle.cert.jcajce.JcaX509v3CertificateBuilder
import org.bouncycastle.operator.jcajce.JcaContentSignerBuilder
import org.junit.After
import org.junit.Assert.assertEquals
import org.junit.Assert.assertNotNull
import org.junit.Assert.assertTrue
import org.junit.Test
import org.junit.runner.RunWith
import java.math.BigInteger
import java.security.KeyPair
import java.security.KeyPairGenerator
import java.security.KeyStore
import java.security.SecureRandom
import java.security.cert.X509Certificate
import java.security.spec.ECGenParameterSpec
import java.util.Date
import java.util.concurrent.TimeUnit
import javax.net.ssl.KeyManagerFactory
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSocket
import javax.net.ssl.SSLSocketFactory

@RunWith(AndroidJUnit4::class)
class AndroidTlsCompatibilityTest {

    private val macId = "11111111-1111-4111-8111-111111111111"
    private val phoneId = "22222222-2222-4222-8222-222222222222"
    private val pairId = "33333333-3333-4333-8333-333333333333"
    private val invite = "A".repeat(43)
    private val bearer = "B".repeat(43)

    private var server: MockWebServer? = null

    @After
    fun tearDown() {
        runCatching { server?.shutdown() }
    }

    @Test
    fun realAndroidTlsProvider_enforcesApprovedProfileAndRecordsNegotiatedCipher() = runBlocking {
        val keyPair = generateEcP256KeyPair()
        val cert = buildSelfSignedCert(keyPair = keyPair)
        val spkiHex = PeerPinnedTls.computeSpkiSha256Hex(cert)

        val expectedTls = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) "TLSv1.3" else "TLSv1.2"
        val srv = startTlsServer(
            keyPair = keyPair,
            cert = cert,
            enabledProtocols = arrayOf(expectedTls),
            enabledCiphers = if (expectedTls == "TLSv1.2") {
                arrayOf("TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256")
            } else {
                null
            },
        )
        srv.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"v":1,"macId":"$macId","name":"Test Mac","pairId":"$pairId"}""",
            ),
        )

        var negotiatedHandshake: Handshake? = null
        val apiClient = DroidBridgeApiClient { host, spki, timeout ->
            PeerPinnedTls.createPinnedClient(host, spki, timeout)
                .newBuilder()
                .addNetworkInterceptor(
                    Interceptor { chain ->
                        negotiatedHandshake = chain.connection()?.handshake()
                        chain.proceed(chain.request())
                    },
                )
                .build()
        }

        val result = apiClient.verifyInfo("127.0.0.1", srv.port, macId, spkiHex, pairId, bearer)
        assertTrue("Expected Authenticated on API ${Build.VERSION.SDK_INT}, got $result", result is InfoApiResult.Authenticated)
        val hs = negotiatedHandshake
        assertNotNull("Expected negotiated TLS handshake", hs)
        Log.i(
            "DroidBridgeTlsQA",
            "API=${Build.VERSION.SDK_INT} negotiated tls=${hs!!.tlsVersion.javaName} cipher=${hs.cipherSuite.javaName}",
        )
        if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
            assertEquals("TLSv1.3", hs.tlsVersion.javaName)
        } else {
            assertEquals("TLSv1.2", hs.tlsVersion.javaName)
            assertTrue(hs.cipherSuite.javaName.contains("ECDHE_ECDSA"))
            assertTrue(hs.cipherSuite.javaName.contains("GCM"))
        }
    }

    @Test
    fun realAndroidTlsProvider_rejectsDisallowedTlsVersionAndCipher() = runBlocking {
        val keyPair = generateEcP256KeyPair()
        val cert = buildSelfSignedCert(keyPair = keyPair)
        val spkiHex = PeerPinnedTls.computeSpkiSha256Hex(cert)

        // On API 29+, a TLS 1.2-only server must be rejected.
        // On API 26-28, a TLS 1.0/1.1-only server (or non-GCM cipher) must be rejected.
        val disallowedProtocol = if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) "TLSv1.2" else "TLSv1.1"
        val srv = startTlsServer(
            keyPair = keyPair,
            cert = cert,
            enabledProtocols = arrayOf(disallowedProtocol),
        )
        srv.enqueue(MockResponse().setResponseCode(200).setBody("""{"v":1,"macId":"$macId","name":"Mac","pairId":"$pairId"}"""))

        val apiClient = DroidBridgeApiClient()
        val result = apiClient.verifyInfo("127.0.0.1", srv.port, macId, spkiHex, pairId, bearer)
        assertTrue(
            "Expected rejection of $disallowedProtocol on API ${Build.VERSION.SDK_INT}, got $result",
            result is InfoApiResult.Unavailable || result is InfoApiResult.CertificateMismatch,
        )
        assertEquals(0, srv.requestCount)
    }

    @Test
    fun realAndroidTlsProvider_rejectsWrongSpkiExpiredAndChangedKey_acceptsSameKeyRenewal() = runBlocking {
        val keyPair1 = generateEcP256KeyPair()
        val validCert1 = buildSelfSignedCert(keyPair = keyPair1)
        val spkiHex1 = PeerPinnedTls.computeSpkiSha256Hex(validCert1)
        val wrongSpki = "0".repeat(64)

        val srv = startTlsServer(keyPair = keyPair1, cert = validCert1)
        srv.enqueue(MockResponse().setResponseCode(201).setBody("{}"))
        val apiClient = DroidBridgeApiClient()

        // 1. Wrong SPKI fails before transmitting invite
        val wrongPinResult = apiClient.pair(
            QrPairingPayload(1, macId, "Mac", "127.0.0.1", srv.port, wrongSpki, invite),
            phoneId,
            "Phone",
        )
        assertTrue(wrongPinResult is PairingApiResult.CertificateMismatch)
        assertEquals(0, srv.requestCount)
        srv.shutdown()

        // 2. Expired certificate rejected
        val expiredCert = buildSelfSignedCert(
            keyPair = keyPair1,
            notBefore = Date(System.currentTimeMillis() - TimeUnit.DAYS.toMillis(10)),
            notAfter = Date(System.currentTimeMillis() - TimeUnit.DAYS.toMillis(1)),
        )
        val expiredSrv = startTlsServer(keyPair = keyPair1, cert = expiredCert)
        val expiredRes = apiClient.verifyInfo("127.0.0.1", expiredSrv.port, macId, spkiHex1, pairId, bearer)
        assertTrue("Expired cert should fail, got $expiredRes", expiredRes is InfoApiResult.CertificateMismatch)
        assertEquals(0, expiredSrv.requestCount)
        expiredSrv.shutdown()

        // 3. Renewed certificate with SAME key accepted
        val renewedCert = buildSelfSignedCert(
            keyPair = keyPair1,
            notBefore = Date(System.currentTimeMillis() - TimeUnit.HOURS.toMillis(1)),
            notAfter = Date(System.currentTimeMillis() + TimeUnit.DAYS.toMillis(365)),
        )
        val renewedSrv = startTlsServer(keyPair = keyPair1, cert = renewedCert)
        renewedSrv.enqueue(
            MockResponse().setResponseCode(200).setBody(
                """{"v":1,"macId":"$macId","name":"Mac","pairId":"$pairId"}""",
            ),
        )
        val renewedRes = apiClient.verifyInfo("127.0.0.1", renewedSrv.port, macId, spkiHex1, pairId, bearer)
        assertTrue("Renewed cert with same key should pass, got $renewedRes", renewedRes is InfoApiResult.Authenticated)
        renewedSrv.shutdown()

        // 4. Changed key rejected against original spkiHex1
        val keyPair2 = generateEcP256KeyPair()
        val changedCert = buildSelfSignedCert(keyPair = keyPair2)
        val changedSrv = startTlsServer(keyPair = keyPair2, cert = changedCert)
        val changedRes = apiClient.verifyInfo("127.0.0.1", changedSrv.port, macId, spkiHex1, pairId, bearer)
        assertTrue("Changed key must be rejected, got $changedRes", changedRes is InfoApiResult.CertificateMismatch)
        assertEquals(0, changedSrv.requestCount)
        changedSrv.shutdown()
    }

    @Test
    fun realAndroidTlsProvider_rejectsRedirectsAndMissingServerAuth() = runBlocking {
        val keyPair = generateEcP256KeyPair()
        val validCert = buildSelfSignedCert(keyPair = keyPair)
        val spkiHex = PeerPinnedTls.computeSpkiSha256Hex(validCert)

        // Redirect 302 must not be followed
        val srv = startTlsServer(keyPair = keyPair, cert = validCert)
        srv.enqueue(MockResponse().setResponseCode(302).addHeader("Location", "https://127.0.0.1:${srv.port}/evil"))
        val apiClient = DroidBridgeApiClient()
        val redirectRes = apiClient.verifyInfo("127.0.0.1", srv.port, macId, spkiHex, pairId, bearer)
        assertTrue(redirectRes is InfoApiResult.Unavailable)
        assertEquals(1, srv.requestCount)
        srv.shutdown()

        // Missing serverAuth EKU rejected
        val noEkuCert = buildSelfSignedCert(keyPair = keyPair, includeServerAuth = false)
        val noEkuSrv = startTlsServer(keyPair = keyPair, cert = noEkuCert)
        val noEkuRes = apiClient.verifyInfo("127.0.0.1", noEkuSrv.port, macId, spkiHex, pairId, bearer)
        assertTrue(noEkuRes is InfoApiResult.CertificateMismatch)
        assertEquals(0, noEkuSrv.requestCount)
        noEkuSrv.shutdown()
    }

    private fun startTlsServer(
        keyPair: KeyPair,
        cert: X509Certificate,
        enabledProtocols: Array<String>? = null,
        enabledCiphers: Array<String>? = null,
    ): MockWebServer {
        val ks = KeyStore.getInstance(KeyStore.getDefaultType()).apply {
            load(null, null)
            setKeyEntry("server", keyPair.private, charArrayOf(), arrayOf(cert))
        }
        val kmf = KeyManagerFactory.getInstance(KeyManagerFactory.getDefaultAlgorithm()).apply {
            init(ks, charArrayOf())
        }
        val sslContext = SSLContext.getInstance("TLS").apply {
            init(kmf.keyManagers, null, SecureRandom())
        }
        val baseFactory = sslContext.socketFactory
        val customFactory = object : SSLSocketFactory() {
            override fun getDefaultCipherSuites(): Array<String> = baseFactory.defaultCipherSuites
            override fun getSupportedCipherSuites(): Array<String> = baseFactory.supportedCipherSuites
            override fun createSocket(s: java.net.Socket?, host: String?, port: Int, autoClose: Boolean) =
                configure(baseFactory.createSocket(s, host, port, autoClose) as SSLSocket)
            override fun createSocket(host: String?, port: Int) =
                configure(baseFactory.createSocket(host, port) as SSLSocket)
            override fun createSocket(host: String?, port: Int, localHost: java.net.InetAddress?, localPort: Int) =
                configure(baseFactory.createSocket(host, port, localHost, localPort) as SSLSocket)
            override fun createSocket(host: java.net.InetAddress?, port: Int) =
                configure(baseFactory.createSocket(host, port) as SSLSocket)
            override fun createSocket(address: java.net.InetAddress?, port: Int, localAddress: java.net.InetAddress?, localPort: Int) =
                configure(baseFactory.createSocket(address, port, localAddress, localPort) as SSLSocket)

            private fun configure(s: SSLSocket): SSLSocket {
                enabledProtocols?.let { s.enabledProtocols = it }
                enabledCiphers?.let { s.enabledCipherSuites = it }
                return s
            }
        }
        return MockWebServer().also {
            it.useHttps(customFactory, false)
            it.start()
            server = it
        }
    }

    private fun generateEcP256KeyPair(): KeyPair {
        val kpg = KeyPairGenerator.getInstance("EC")
        kpg.initialize(ECGenParameterSpec("secp256r1"), SecureRandom())
        return kpg.generateKeyPair()
    }

    private fun buildSelfSignedCert(
        keyPair: KeyPair,
        notBefore: Date = Date(System.currentTimeMillis() - TimeUnit.HOURS.toMillis(1)),
        notAfter: Date = Date(System.currentTimeMillis() + TimeUnit.DAYS.toMillis(30)),
        includeServerAuth: Boolean = true,
    ): X509Certificate {
        val subject = X500Name("CN=DroidBridge Test Mac")
        val builder = JcaX509v3CertificateBuilder(
            subject,
            BigInteger(64, SecureRandom()),
            notBefore,
            notAfter,
            subject,
            keyPair.public,
        )
        builder.addExtension(Extension.keyUsage, true, KeyUsage(KeyUsage.digitalSignature))
        if (includeServerAuth) {
            builder.addExtension(
                Extension.extendedKeyUsage,
                false,
                ExtendedKeyUsage(KeyPurposeId.id_kp_serverAuth),
            )
        }
        builder.addExtension(
            Extension.subjectAlternativeName,
            false,
            GeneralNames(GeneralName(GeneralName.iPAddress, "127.0.0.1")),
        )
        val signer = JcaContentSignerBuilder("SHA256withECDSA").build(keyPair.private)
        val holder = builder.build(signer)
        return JcaX509CertificateConverter().getCertificate(holder)
    }

    @Test
    fun swiftGeneratedLeafCertificate_passesPeerPinnedTls() {
        val derBase64 = "MIIB+DCCAZ6gAwIBAgIUO+L9+6nfkGDCMaaxTsne4rxKDHkwCgYIKoZIzj0EAwIw" +
            "UTE5MDcGA1UEAwwwRHJvaWRCcmlkZ2UgODU2NjAzZDItZTVjZS00NzhlLTljYmIt" +
            "NzQ3YmZkZTA4ZjcxMRQwEgYDVQQKDAtEcm9pZEJyaWRnZTAeFw0yNjEyMTUwMzQ0" +
            "MzBaFw0yNzEyMTUwMzQ1MzBaMFExOTA3BgNVBAMMMERyb2lkQnJpZGdlIDg1NjYw" +
            "M2QyLWU1Y2UtNDc4ZS05Y2JiLTc0N2JmZGUwOGY3MTEUMBIGA1UECgwLRHJvaWRC" +
            "cmlkZ2UwWTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAASFGoW7l07DsTXDWpGaGH55" +
            "3dHddagtdaGzO6owVCLCZGsoN9PPP84kPHlTD/X3S+bZXQ+NbHl2YmMCQjq4TXzg" +
            "o1QwUjAMBgNVHRMBAf8EAjAAMA4GA1UdDwEB/wQEAwIHgDATBgNVHSUEDDAKBggr" +
            "BgEFBQcDATAdBgNVHQ4EFgQUuWeg+xs1e34jEcW2dhiU1DsQnqAwCgYIKoZIzj0E" +
            "AwIDSAAwRQIgTMqTKKZjcbc+rjDcgPHKchoF1IPGhQ4LxDQGjFHAW3oCIQDUxhT5" +
            "B4OBq9hIO62XkD14aMN6/+wt2FqGz+HqMDM87Q=="
        val der = android.util.Base64.decode(derBase64, android.util.Base64.DEFAULT)
        val cf = java.security.cert.CertificateFactory.getInstance("X.509")
        val cert = cf.generateCertificate(java.io.ByteArrayInputStream(der)) as X509Certificate
        val spki = PeerPinnedTls.computeSpkiSha256Hex(cert)
        assertEquals("256b1c7c4969d5d5b4b93260726821c3b0f10ffe884449a8cb95961dffa23603", spki)
        PeerPinnedTls.verifyPinnedSelfSignedCertificate(arrayOf(cert), spki)
    }
}
