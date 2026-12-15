package com.droidbridge.android.network.tls

import android.os.Build
import com.droidbridge.android.network.LocalNetworkContext
import com.droidbridge.android.network.PeerEndpointResolver
import com.droidbridge.android.network.ScopedLocalSocketFactory
import okhttp3.CipherSuite
import okhttp3.ConnectionPool
import okhttp3.ConnectionSpec
import okhttp3.Dns
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.TlsVersion
import java.net.InetAddress
import java.net.Proxy
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.security.cert.X509Certificate
import java.security.interfaces.ECPublicKey
import java.util.concurrent.TimeUnit
import javax.net.SocketFactory
import javax.net.ssl.HostnameVerifier
import javax.net.ssl.SSLContext
import javax.net.ssl.SSLSession
import javax.net.ssl.X509TrustManager

/**
 * Peer-specific TLS verification policy implementing DroidBridge Protocol v1.0:
 * - Android API 29+: TLS 1.3 only
 * - Android API 26-28: TLS 1.2 with ECDHE_ECDSA + AES-GCM cipher suites only
 * - Leaf certificate must be ECDSA P-256, valid dates, digitalSignature + serverAuth, valid self-signature,
 *   and exact DER SubjectPublicKeyInfo SHA-256 match.
 */
object PeerPinnedTls {

    private const val OID_SERVER_AUTH = "1.3.6.1.5.5.7.3.1"

    fun computeSpkiSha256Hex(certificate: X509Certificate): String {
        val digest = MessageDigest.getInstance("SHA-256").digest(certificate.publicKey.encoded)
        return digest.joinToString(separator = "") { byte -> "%02x".format(byte) }
    }

    fun verifyPinnedSelfSignedCertificate(
        chain: Array<out X509Certificate>?,
        expectedSpkiHex: String,
    ) {
        if (chain.isNullOrEmpty() || chain.size != 1) {
            throw CertificateException("Expected a single self-signed leaf certificate")
        }
        val leaf = chain[0]
        if (leaf.issuerX500Principal != leaf.subjectX500Principal) {
            throw CertificateException("Certificate must be self-signed")
        }

        // 1. Validity dates
        leaf.checkValidity()

        // 2. ECDSA P-256 public key
        val ecKey = leaf.publicKey as? ECPublicKey
            ?: throw CertificateException("Server key must be ECDSA")
        val fieldSize = ecKey.params.curve.field.fieldSize
        if (fieldSize != 256) {
            throw CertificateException("Server EC key must be P-256 (got $fieldSize bits)")
        }

        // 3. KeyUsage digitalSignature (index 0) and ExtendedKeyUsage serverAuth
        val keyUsage = leaf.keyUsage
        if (keyUsage == null || keyUsage.isEmpty() || !keyUsage[0]) {
            throw CertificateException("Certificate missing digitalSignature keyUsage")
        }
        val eku = leaf.extendedKeyUsage
        if (eku == null || !eku.contains(OID_SERVER_AUTH)) {
            throw CertificateException("Certificate missing serverAuth extendedKeyUsage")
        }

        // 4. SHA-256 signature algorithm & self-signature verification
        val sigAlg = leaf.sigAlgName.uppercase()
        if (!sigAlg.contains("SHA256") || !sigAlg.contains("ECDSA")) {
            throw CertificateException("Certificate signature must be SHA-256 with ECDSA (got $sigAlg)")
        }
        try {
            leaf.verify(leaf.publicKey)
        } catch (e: Exception) {
            throw CertificateException("Invalid certificate self-signature", e)
        }

        // 5. Constant-time exact SPKI SHA-256 pin comparison
        val actualPinBytes = computeSpkiSha256Hex(leaf).toByteArray(Charsets.US_ASCII)
        val expectedPinBytes = expectedSpkiHex.lowercase().toByteArray(Charsets.US_ASCII)
        if (!MessageDigest.isEqual(actualPinBytes, expectedPinBytes)) {
            throw CertificateException("Server SPKI pin mismatch")
        }
    }

    fun connectionSpecForSdk(sdkInt: Int = Build.VERSION.SDK_INT): ConnectionSpec {
        return if (sdkInt >= Build.VERSION_CODES.Q) {
            // API 29+: TLS 1.3 only
            ConnectionSpec.Builder(ConnectionSpec.MODERN_TLS)
                .tlsVersions(TlsVersion.TLS_1_3)
                .build()
        } else {
            // API 26-28: TLS 1.2 with ECDHE_ECDSA + AES-GCM only
            ConnectionSpec.Builder(ConnectionSpec.MODERN_TLS)
                .tlsVersions(TlsVersion.TLS_1_2)
                .cipherSuites(
                    CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_128_GCM_SHA256,
                    CipherSuite.TLS_ECDHE_ECDSA_WITH_AES_256_GCM_SHA384,
                )
                .build()
        }
    }

    fun createPinnedClient(
        expectedHost: String,
        expectedSpkiHex: String,
        readTimeoutSeconds: Long = 15L,
        sdkInt: Int = Build.VERSION.SDK_INT,
        networkContext: LocalNetworkContext = LocalNetworkContext(),
        onSocketConnectAttempt: ((InetAddress, Int) -> Unit)? = null,
    ): OkHttpClient {
        val trustManager = object : X509TrustManager {
            override fun checkClientTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                throw CertificateException("Client certificates are not supported")
            }

            override fun checkServerTrusted(chain: Array<out X509Certificate>?, authType: String?) {
                verifyPinnedSelfSignedCertificate(chain, expectedSpkiHex)
            }

            override fun getAcceptedIssuers(): Array<X509Certificate> = emptyArray()
        }

        val sslContext = SSLContext.getInstance("TLS")
        sslContext.init(null, arrayOf(trustManager), null)

        val hostnameVerifier = HostnameVerifier { hostname, session ->
            verifyPeerSession(hostname, session, expectedHost, expectedSpkiHex)
        }

        val baseSocketFactory = networkContext.socketFactory ?: SocketFactory.getDefault()
        val scopedSocketFactory = ScopedLocalSocketFactory(
            delegate = baseSocketFactory,
            expectedHost = expectedHost.trim(),
            defaultInterfaceName = networkContext.interfaceName,
            onConnectAttempt = onSocketConnectAttempt,
        )

        val builder = OkHttpClient.Builder()
            .socketFactory(scopedSocketFactory)
            .sslSocketFactory(sslContext.socketFactory, trustManager)
            .hostnameVerifier(hostnameVerifier)
            .protocols(listOf(Protocol.HTTP_1_1))
            .connectionSpecs(listOf(connectionSpecForSdk(sdkInt)))
            .connectionPool(ConnectionPool(2, 30, TimeUnit.SECONDS))
            .proxy(Proxy.NO_PROXY)
            .followRedirects(false)
            .followSslRedirects(false)
            .retryOnConnectionFailure(false)
            .connectTimeout(4, TimeUnit.SECONDS)
            .readTimeout(readTimeoutSeconds, TimeUnit.SECONDS)
            .writeTimeout(15, TimeUnit.SECONDS)

        val cleanExpected = expectedHost.trim()
        if (cleanExpected.contains(':')) {
            val bareExpected = normalizeHost(cleanExpected)
            builder.dns(
                object : Dns {
                    override fun lookup(hostname: String): List<InetAddress> {
                        return if (normalizeHost(hostname).equals(bareExpected, ignoreCase = true)) {
                            listOf(PeerEndpointResolver.resolveSocketAddress(cleanExpected, networkContext.interfaceName))
                        } else {
                            Dns.SYSTEM.lookup(hostname)
                        }
                    }
                },
            )
        }

        return builder.build()
    }

    internal fun verifyPeerSession(
        requestedHost: String,
        session: SSLSession,
        expectedHost: String,
        expectedSpkiHex: String,
    ): Boolean {
        if (!normalizeHost(requestedHost).equals(normalizeHost(expectedHost), ignoreCase = true)) {
            return false
        }
        val peerCert = runCatching {
            session.peerCertificates.firstOrNull() as? X509Certificate
        }.getOrNull() ?: return false

        return runCatching {
            verifyPinnedSelfSignedCertificate(arrayOf(peerCert), expectedSpkiHex)
            true
        }.getOrDefault(false)
    }

    private fun normalizeHost(host: String): String =
        host.trim().removePrefix("[").removeSuffix("]").substringBefore('%')
}
