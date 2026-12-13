package com.droidbridge.android.network.api

import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.protocol.InfoResponseDto
import com.droidbridge.android.network.protocol.PairRequestDto
import com.droidbridge.android.network.protocol.PairResponseDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import com.droidbridge.android.network.protocol.QrPairingPayload
import com.droidbridge.android.network.tls.PeerPinnedTls
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import java.io.IOException
import java.security.cert.CertificateException
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException

sealed interface PairingApiResult {
    data class Success(val response: PairResponseDto) : PairingApiResult
    data class Rejected(val httpCode: Int, val errorCode: String?, val message: String) : PairingApiResult
    data class CertificateMismatch(val reason: String) : PairingApiResult
    data class NetworkFailure(val message: String) : PairingApiResult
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
    private val clientFactory: (host: String, spki: String, readTimeoutSeconds: Long) -> OkHttpClient =
        { host, spki, timeout ->
            PeerPinnedTls.createPinnedClient(
                expectedHost = host,
                expectedSpkiHex = spki,
                readTimeoutSeconds = timeout,
            )
        },
) {
    private val jsonMediaType = "application/json; charset=utf-8".toMediaType()

    suspend fun pair(
        payload: QrPairingPayload,
        phoneId: String,
        phoneName: String,
        readTimeoutSeconds: Long = 65L,
    ): PairingApiResult = withContext(Dispatchers.IO) {
        val client = clientFactory(payload.host, payload.spki, readTimeoutSeconds.coerceIn(10L, 125L))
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

        val url = "https://${LocalNetworkValidator.formatUrlHost(payload.host)}:${payload.port}/v1/pair"
        val request = Request.Builder()
            .url(url)
            .post(bodyJson.toRequestBody(jsonMediaType))
            .build()

        try {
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
            PairingApiResult.CertificateMismatch(e.message ?: "Certificate verification failed")
        } catch (e: SSLPeerUnverifiedException) {
            PairingApiResult.CertificateMismatch("Mac certificate identity could not be verified")
        } catch (e: SSLHandshakeException) {
            if (e.cause is CertificateException || e.message?.contains("pin", ignoreCase = true) == true) {
                PairingApiResult.CertificateMismatch(e.cause?.message ?: "Certificate pin mismatch")
            } else {
                PairingApiResult.NetworkFailure("TLS handshake failed")
            }
        } catch (e: IOException) {
            PairingApiResult.NetworkFailure(e.message ?: "Unable to reach MacBook")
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
        val client = clientFactory(host, expectedSpki, 15L)
        val url = "https://${LocalNetworkValidator.formatUrlHost(host)}:$port/v1/info"
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $bearerToken")
            .get()
            .build()

        try {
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
            InfoApiResult.CertificateMismatch(e.message ?: "Certificate verification failed")
        } catch (e: SSLPeerUnverifiedException) {
            InfoApiResult.CertificateMismatch("Mac certificate identity mismatch")
        } catch (e: SSLHandshakeException) {
            if (e.cause is CertificateException) {
                InfoApiResult.CertificateMismatch(e.cause?.message ?: "Certificate pin mismatch")
            } else {
                InfoApiResult.Unavailable("TLS handshake failed")
            }
        } catch (e: IOException) {
            InfoApiResult.Unavailable(e.message ?: "MacBook is offline or unreachable")
        }
    }

    suspend fun revokePairing(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
    ): RevokeApiResult = withContext(Dispatchers.IO) {
        val client = clientFactory(host, expectedSpki, 10L)
        val url = "https://${LocalNetworkValidator.formatUrlHost(host)}:$port/v1/pairing"
        val request = Request.Builder()
            .url(url)
            .header("Authorization", "Bearer $bearerToken")
            .delete()
            .build()

        try {
            client.newCall(request).execute().use { response ->
                when (response.code) {
                    in 200..299 -> RevokeApiResult.RemoteRevoked
                    401, 404 -> RevokeApiResult.UnauthorizedOrAlreadyRevoked
                    else -> RevokeApiResult.OfflineOrFailed("HTTP ${response.code}")
                }
            }
        } catch (e: Exception) {
            RevokeApiResult.OfflineOrFailed(e.message ?: "MacBook unreachable")
        }
    }

    private fun readBoundedBody(bytes: ByteArray?): String {
        if (bytes == null) return ""
        if (bytes.size > ProtocolJsonParser.MAX_JSON_BYTES) {
            throw IOException("Response body exceeds 256 KiB limit")
        }
        return bytes.toString(Charsets.UTF_8)
    }
}
