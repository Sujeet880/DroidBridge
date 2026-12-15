package com.droidbridge.android.network.api

import android.util.Log
import com.droidbridge.android.network.LocalNetworkContext
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.W1DiagnosticLog
import com.droidbridge.android.network.protocol.InfoResponseDto
import com.droidbridge.android.network.protocol.PairRequestDto
import com.droidbridge.android.network.protocol.PairResponseDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import com.droidbridge.android.network.protocol.QrPairingPayload
import com.droidbridge.android.network.tls.PeerPinnedTls
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.security.cert.CertificateException
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException

sealed interface PairingApiResult {
    data class Success(val response: PairResponseDto) : PairingApiResult
    data class Rejected(val httpCode: Int, val errorCode: String?, val message: String) : PairingApiResult
    data class CertificateMismatch(val reason: String) : PairingApiResult
    data class TlsFailure(val message: String) : PairingApiResult
    data class EndpointFailure(val message: String) : PairingApiResult
    data class PreRequestNetworkFailure(val message: String) : PairingApiResult
    data class PostRequestNetworkFailure(val message: String) : PairingApiResult
}

sealed interface InfoApiResult {
    data class Authenticated(val info: InfoResponseDto) : InfoApiResult
    data class Unauthorized(val message: String) : InfoApiResult
    data class IdentityMismatch(val message: String) : InfoApiResult
    data class CertificateMismatch(val reason: String) : InfoApiResult
    data class Unavailable(val message: String) : InfoApiResult
}

sealed interface RevokeApiResult {
    data object RemoteRevoked : RevokeApiResult
    data object UnauthorizedOrAlreadyRevoked : RevokeApiResult
    data class OfflineOrFailed(val message: String) : RevokeApiResult
}

/**
 * Peer-scoped HTTPS client for DroidBridge Protocol v1.0 W1 endpoints:
 * - POST /v1/pair
 * - GET /v1/info
 * - DELETE /v1/pairing
 */
class DroidBridgeApiClient(
    private val networkContextProvider: () -> LocalNetworkContext = { LocalNetworkContext() },
    private val diagnosticLog: W1DiagnosticLog = W1DiagnosticLog(),
    private val clientFactory: (host: String, spki: String, readTimeoutSeconds: Long, ctx: LocalNetworkContext) -> OkHttpClient =
        { host, spki, timeout, ctx ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = spki,
                readTimeoutSeconds = timeout,
                networkContext = ctx,
            )
        },
) {
    constructor(
        clientFactory: (host: String, spki: String, readTimeoutSeconds: Long) -> OkHttpClient,
    ) : this(
        networkContextProvider = { LocalNetworkContext() },
        diagnosticLog = W1DiagnosticLog(),
        clientFactory = { host, spki, timeout, _ -> clientFactory(host, spki, timeout) },
    )

    private val jsonMediaType = "application/json; charset=utf-8".toMediaType()

    suspend fun pair(
        payload: QrPairingPayload,
        phoneId: String,
        phoneName: String,
        readTimeoutSeconds: Long = 65L,
    ): PairingApiResult = withContext(Dispatchers.IO) {
        val bodyJson = try {
            ProtocolJsonParser.encodePairRequest(
                PairRequestDto(
                    v = ProtocolJsonParser.SUPPORTED_VERSION,
                    invite = payload.invite,
                    phoneId = phoneId,
                    name = phoneName,
                ),
            )
        } catch (e: ProtocolValidationException) {
            return@withContext PairingApiResult.Rejected(400, "INVALID_REQUEST", e.message ?: "Invalid pairing request")
        }

        val requestTransmitted = AtomicBoolean(false)
        val baseClient = clientFactory(
            payload.host,
            payload.spki,
            readTimeoutSeconds.coerceIn(10L, 125L),
            networkContextProvider(),
        )
        val client = baseClient.newBuilder()
            .eventListener(
                object : EventListener() {
                    override fun requestHeadersStart(call: Call) {
                        requestTransmitted.set(true)
                    }

                    override fun requestBodyStart(call: Call) {
                        requestTransmitted.set(true)
                    }
                },
            )
            .build()

        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(payload.host)}:${payload.port}/v1/pair"

        try {
            val request = Request.Builder()
                .url(url)
                .post(bodyJson.toRequestBody(jsonMediaType))
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body?.bytes())
                if (response.code == 201) {
                    val parsed = try {
                        ProtocolJsonParser.parsePairResponse(rawBody)
                    } catch (e: ProtocolValidationException) {
                        return@withContext PairingApiResult.Rejected(502, "INVALID_RESPONSE", e.message ?: "Invalid pairing response")
                    }
                    if (!parsed.macId.equals(payload.macId, ignoreCase = true) ||
                        !parsed.phoneId.equals(phoneId, ignoreCase = true)
                    ) {
                        return@withContext PairingApiResult.Rejected(
                            409,
                            "IDENTITY_MISMATCH",
                            "Returned pairing identity does not match expected Mac or phone ID.",
                        )
                    }
                    PairingApiResult.Success(parsed)
                } else {
                    val err = ProtocolJsonParser.parseErrorEnvelope(rawBody)
                    PairingApiResult.Rejected(
                        httpCode = response.code,
                        errorCode = err?.error?.code,
                        message = err?.error?.message ?: "Pairing rejected (HTTP ${response.code}).",
                    )
                }
            }
        } catch (e: CertificateException) {
            safeLog("pair CertificateException: ${e.message}")
            PairingApiResult.CertificateMismatch(e.message ?: "Certificate verification failed")
        } catch (e: SSLPeerUnverifiedException) {
            safeLog("pair SSLPeerUnverifiedException: ${e.message}")
            PairingApiResult.CertificateMismatch("Mac certificate identity could not be verified")
        } catch (e: SSLHandshakeException) {
            safeLog("pair SSLHandshakeException: ${e::class.java.simpleName}: ${e.cause?.javaClass?.simpleName ?: e.message}")
            if (e.cause is CertificateException || e.message?.contains("pin", ignoreCase = true) == true) {
                PairingApiResult.CertificateMismatch(e.cause?.message ?: "Certificate pin mismatch")
            } else {
                PairingApiResult.TlsFailure(e.cause?.message ?: e.message ?: "TLS handshake failed")
            }
        } catch (e: IOException) {
            val stage = if (requestTransmitted.get()) "post-request" else "pre-request"
            safeLog("pair $stage IOException (${payload.host}:${payload.port}): ${e::class.java.simpleName}: ${e.message}")
            if (requestTransmitted.get()) {
                PairingApiResult.PostRequestNetworkFailure("Connection interrupted after pairing request was sent")
            } else {
                PairingApiResult.PreRequestNetworkFailure("${e::class.java.simpleName}: ${e.message ?: "Unable to reach MacBook"}")
            }
        } catch (e: IllegalArgumentException) {
            safeLog("pair IllegalArgumentException (${payload.host}:${payload.port}): ${e.message}")
            PairingApiResult.EndpointFailure(e.message ?: "Invalid MacBook endpoint")
        }
    }

    suspend fun verifyInfo(
        host: String,
        port: Int,
        expectedMacId: String,
        expectedSpki: String,
        expectedPairId: String,
        bearerToken: String,
    ): InfoApiResult = withContext(Dispatchers.IO) {
        val client = clientFactory(host, expectedSpki, 15L, networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port/v1/info"

        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .get()
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body?.bytes())
                when (response.code) {
                    200 -> {
                        val info = try {
                            ProtocolJsonParser.parseInfoResponse(rawBody)
                        } catch (e: ProtocolValidationException) {
                            return@withContext InfoApiResult.Unavailable(e.message ?: "Invalid info response")
                        }
                        if (!info.macId.equals(expectedMacId, ignoreCase = true) ||
                            !info.pairId.equals(expectedPairId, ignoreCase = true)
                        ) {
                            InfoApiResult.IdentityMismatch("MacBook returned a mismatched device or pair identity.")
                        } else {
                            InfoApiResult.Authenticated(info)
                        }
                    }
                    401 -> InfoApiResult.Unauthorized("MacBook rejected the pairing credential (revoked or unknown).")
                    else -> InfoApiResult.Unavailable("MacBook returned HTTP ${response.code}.")
                }
            }
        } catch (e: CertificateException) {
            safeLog("verifyInfo CertificateException: ${e.message}")
            InfoApiResult.CertificateMismatch(e.message ?: "Certificate verification failed")
        } catch (e: SSLPeerUnverifiedException) {
            safeLog("verifyInfo SSLPeerUnverifiedException: ${e.message}")
            InfoApiResult.CertificateMismatch("Mac certificate identity mismatch")
        } catch (e: SSLHandshakeException) {
            safeLog("verifyInfo SSLHandshakeException: ${e::class.java.simpleName}: ${e.cause?.javaClass?.simpleName ?: e.message}")
            if (e.cause is CertificateException) {
                InfoApiResult.CertificateMismatch(e.cause?.message ?: "Certificate pin mismatch")
            } else {
                InfoApiResult.Unavailable("TLS handshake failed")
            }
        } catch (e: IOException) {
            safeLog("verifyInfo IOException ($host:$port): ${e::class.java.simpleName}: ${e.message}")
            InfoApiResult.Unavailable(e.message ?: "MacBook is offline or unreachable")
        } catch (e: IllegalArgumentException) {
            safeLog("verifyInfo IllegalArgumentException ($host:$port): ${e.message}")
            InfoApiResult.Unavailable(e.message ?: "Invalid MacBook endpoint")
        }
    }

    suspend fun revokePairing(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
    ): RevokeApiResult = withContext(Dispatchers.IO) {
        val client = clientFactory(host, expectedSpki, 10L, networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port/v1/pairing"

        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .delete()
                .build()
            client.newCall(request).execute().use { response ->
                when (response.code) {
                    in 200..299 -> RevokeApiResult.RemoteRevoked
                    401, 404 -> RevokeApiResult.UnauthorizedOrAlreadyRevoked
                    else -> RevokeApiResult.OfflineOrFailed("HTTP ${response.code}")
                }
            }
        } catch (e: Exception) {
            safeLog("revokePairing failed ($host:$port): ${e::class.java.simpleName}: ${e.message}")
            RevokeApiResult.OfflineOrFailed(e.message ?: "MacBook unreachable")
        }
    }

    private fun safeLog(message: String) {
        diagnosticLog.record("API", message)
    }

    private fun readBoundedBody(bytes: ByteArray?): String {
        if (bytes == null) return ""
        if (bytes.size > ProtocolJsonParser.MAX_JSON_BYTES) {
            throw IOException("Response body exceeds 256 KiB limit")
        }
        return bytes.toString(Charsets.UTF_8)
    }
}
