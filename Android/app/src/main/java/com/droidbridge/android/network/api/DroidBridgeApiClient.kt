package com.droidbridge.android.network.api

import android.util.Log
import com.droidbridge.android.network.LocalNetworkContext
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.W1DiagnosticLog
import com.droidbridge.android.network.protocol.BackgroundHeartbeatRequestDto
import com.droidbridge.android.network.protocol.BackgroundHeartbeatResponseDto
import com.droidbridge.android.network.protocol.FileVerifiedResponseDto
import com.droidbridge.android.network.protocol.InfoResponseDto
import com.droidbridge.android.network.protocol.OffersResponseDto
import com.droidbridge.android.network.protocol.PairRequestDto
import com.droidbridge.android.network.protocol.PairResponseDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.ProtocolValidationException
import com.droidbridge.android.network.protocol.QrPairingPayload
import com.droidbridge.android.network.protocol.TransferManifestDto
import com.droidbridge.android.network.protocol.TransferStateResponseDto
import com.droidbridge.android.network.protocol.TransferStatusDto
import com.droidbridge.android.network.tls.PeerPinnedTls
import com.droidbridge.android.transfer.SourceChangedException
import com.droidbridge.android.transfer.StreamingEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.Call
import okhttp3.EventListener
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okhttp3.ResponseBody
import okio.BufferedSink
import java.io.IOException
import java.io.InputStream
import java.security.MessageDigest
import java.security.cert.CertificateException
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import javax.net.ssl.SSLHandshakeException
import javax.net.ssl.SSLPeerUnverifiedException
import kotlin.coroutines.CoroutineContext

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

sealed interface W2ApiResult<out T> {
    data class Success<T>(val data: T) : W2ApiResult<T>
    data class Unauthorized(val message: String) : W2ApiResult<Nothing>
    data class CertificateMismatch(val reason: String) : W2ApiResult<Nothing>
    data class HttpError(val httpCode: Int, val errorCode: String?, val message: String) : W2ApiResult<Nothing>
    data class NetworkError(val message: String) : W2ApiResult<Nothing>
}

/**
 * Peer-scoped HTTPS client for DroidBridge Protocol v1.0 W1 endpoints:
 * - POST /v1/pair
 * - GET /v1/info
 * - DELETE /v1/pairing
 */
class DroidBridgeApiClient(
    internal val networkContextProvider: () -> LocalNetworkContext = { LocalNetworkContext() },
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

    internal val jsonMediaType = "application/json; charset=utf-8".toMediaType()
    internal val octetStreamMediaType = "application/octet-stream".toMediaType()
    private val clientCache = ConcurrentHashMap<String, OkHttpClient>()

    internal fun getOrCreateClient(
        host: String,
        expectedSpki: String,
        readTimeoutSeconds: Long,
        networkContext: LocalNetworkContext,
    ): OkHttpClient {
        val key = "${host.lowercase()}|${expectedSpki.lowercase()}|$readTimeoutSeconds|${networkContext.interfaceName.orEmpty()}"
        return clientCache.getOrPut(key) {
            if (clientCache.size >= 16) clientCache.clear()
            clientFactory(host, expectedSpki, readTimeoutSeconds, networkContext)
        }
    }

    fun evictPeerConnections(host: String) {
        val prefix = "${host.lowercase()}|"
        clientCache.entries.removeIf { (k, client) ->
            if (k.startsWith(prefix)) {
                runCatching { client.connectionPool.evictAll() }
                true
            } else {
                false
            }
        }
    }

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

    suspend fun getOffers(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
    ): W2ApiResult<OffersResponseDto> = executeJsonGet(
        host = host,
        port = port,
        path = "/v1/offers",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        parser = ProtocolJsonParser::parseOffersResponse,
    )

    suspend fun createTransfer(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        manifest: TransferManifestDto,
    ): W2ApiResult<TransferStateResponseDto> {
        val body = try {
            ProtocolJsonParser.encodeTransferManifest(manifest)
        } catch (e: ProtocolValidationException) {
            return W2ApiResult.HttpError(400, "INVALID_REQUEST", e.message ?: "Invalid manifest")
        }
        return executeJsonPost(
            host = host,
            port = port,
            path = "/v1/transfers",
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            bodyJson = body,
            expectedCodes = setOf(200, 201),
            parser = ProtocolJsonParser::parseTransferStateResponse,
        )
    }

    suspend fun getTransferStatus(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
    ): W2ApiResult<TransferStatusDto> = executeJsonGet(
        host = host,
        port = port,
        path = "/v1/transfers/$transferId",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        parser = ProtocolJsonParser::parseTransferStatus,
    )

    suspend fun decideOffer(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
        accept: Boolean,
    ): W2ApiResult<TransferStateResponseDto> = executeJsonPost(
        host = host,
        port = port,
        path = "/v1/transfers/$transferId/decision",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = ProtocolJsonParser.encodeTransferDecision(accept),
        expectedCodes = setOf(200),
        parser = ProtocolJsonParser::parseTransferStateResponse,
    )

    suspend fun sendDownloadReceipt(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
        fileId: String,
        sizeBytes: Long,
        sha256Hex: String,
    ): W2ApiResult<FileVerifiedResponseDto> {
        val body = try {
            ProtocolJsonParser.encodeDownloadReceipt(sizeBytes, sha256Hex)
        } catch (e: ProtocolValidationException) {
            return W2ApiResult.HttpError(400, "INVALID_REQUEST", e.message ?: "Invalid receipt")
        }
        return executeJsonPost(
            host = host,
            port = port,
            path = "/v1/transfers/$transferId/files/$fileId/receipt",
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            bodyJson = body,
            expectedCodes = setOf(200),
            parser = ProtocolJsonParser::parseFileVerifiedResponse,
        )
    }

    suspend fun completeTransfer(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
    ): W2ApiResult<TransferStateResponseDto> = executeJsonPost(
        host = host,
        port = port,
        path = "/v1/transfers/$transferId/complete",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = ProtocolJsonParser.encodeTransferAction(),
        expectedCodes = setOf(200),
        parser = ProtocolJsonParser::parseTransferStateResponse,
    )

    suspend fun cancelTransfer(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
    ): W2ApiResult<TransferStateResponseDto> = executeJsonPost(
        host = host,
        port = port,
        path = "/v1/transfers/$transferId/cancel",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = ProtocolJsonParser.encodeTransferAction(),
        expectedCodes = setOf(200),
        parser = ProtocolJsonParser::parseTransferStateResponse,
    )

    suspend fun failTransfer(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
        code: String? = null,
        message: String? = null,
    ): W2ApiResult<TransferStateResponseDto> = executeJsonPost(
        host = host,
        port = port,
        path = "/v1/transfers/$transferId/fail",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = ProtocolJsonParser.encodeTransferFail(code, message),
        expectedCodes = setOf(200),
        parser = ProtocolJsonParser::parseTransferStateResponse,
    )

    suspend fun uploadFile(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
        fileId: String,
        expectedSizeBytes: Long,
        expectedSha256Hex: String,
        openStream: () -> InputStream,
        onBytesSent: (Long) -> Unit,
    ): W2ApiResult<FileVerifiedResponseDto> = withContext(Dispatchers.IO) {
        val callerContext = currentCoroutineContext()
        val client = streamingClient(host, expectedSpki)
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port/v1/transfers/$transferId/files/$fileId"

        val streamingBody = object : RequestBody() {
            override fun contentType(): MediaType = octetStreamMediaType
            override fun contentLength(): Long = expectedSizeBytes
            override fun isOneShot(): Boolean = true

            override fun writeTo(sink: BufferedSink) {
                val buffer = ByteArray(StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                val digest = MessageDigest.getInstance("SHA-256")
                var sent = 0L
                openStream().use { input ->
                    while (true) {
                        callerContext.ensureActive()
                        val read = input.read(buffer)
                        if (read == -1) break
                        if (read > 0) {
                            sent += read
                            if (sent > expectedSizeBytes) {
                                throw SourceChangedException("Source file grew beyond manifest size")
                            }
                            digest.update(buffer, 0, read)
                            sink.write(buffer, 0, read)
                            onBytesSent(sent)
                        }
                    }
                }
                if (sent != expectedSizeBytes) {
                    throw SourceChangedException("Source file size changed ($sent != $expectedSizeBytes)")
                }
                val actualHex = digest.digest().joinToString("") { "%02x".format(it) }
                if (!actualHex.equals(expectedSha256Hex, ignoreCase = true)) {
                    throw SourceChangedException("Source file content changed before upload completed")
                }
            }
        }

        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .put(streamingBody)
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body)
                parseW2Response(response.code, rawBody, setOf(200), ProtocolJsonParser::parseFileVerifiedResponse)
            }
        } catch (t: Throwable) {
            mapW2Throwable("PUT file", host, port, t)
        }
    }

    suspend fun <T> downloadFile(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        transferId: String,
        fileId: String,
        expectedSizeBytes: Long,
        consumeStream: suspend (InputStream) -> T,
    ): W2ApiResult<T> = withContext(Dispatchers.IO) {
        val client = streamingClient(host, expectedSpki)
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port/v1/transfers/$transferId/files/$fileId"

        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .get()
                .build()
            client.newCall(request).execute().use { response ->
                if (response.code == 401) {
                    return@withContext W2ApiResult.Unauthorized("MacBook rejected the pairing credential.")
                }
                if (response.code != 200) {
                    val rawErr = readBoundedBody(response.body)
                    val err = ProtocolJsonParser.parseErrorEnvelope(rawErr)
                    return@withContext W2ApiResult.HttpError(
                        httpCode = response.code,
                        errorCode = err?.error?.code,
                        message = err?.error?.message ?: "HTTP ${response.code}",
                    )
                }
                val body = response.body ?: return@withContext W2ApiResult.NetworkError("Empty response body")
                val contentLength = body.contentLength()
                if (contentLength >= 0L && contentLength != expectedSizeBytes) {
                    return@withContext W2ApiResult.HttpError(
                        422,
                        "INTEGRITY_MISMATCH",
                        "Content-Length mismatch ($contentLength != $expectedSizeBytes)",
                    )
                }
                val result = consumeStream(body.byteStream())
                W2ApiResult.Success(result)
            }
        } catch (t: Throwable) {
            mapW2Throwable("GET file", host, port, t)
        }
    }

    internal fun streamingClient(host: String, expectedSpki: String): OkHttpClient {
        return getOrCreateClient(host, expectedSpki, 60L, networkContextProvider())
            .newBuilder()
            .writeTimeout(60L, TimeUnit.SECONDS)
            .callTimeout(0L, TimeUnit.MILLISECONDS)
            .build()
    }

    internal suspend fun <T> executeJsonGet(
        host: String,
        port: Int,
        path: String,
        expectedSpki: String,
        bearerToken: String,
        readTimeoutSeconds: Long = 15L,
        parser: (String) -> T,
    ): W2ApiResult<T> = withContext(Dispatchers.IO) {
        val client = getOrCreateClient(host, expectedSpki, readTimeoutSeconds, networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$path"
        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .get()
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body)
                parseW2Response(response.code, rawBody, setOf(200), parser)
            }
        } catch (t: Throwable) {
            if (t is IOException) evictPeerConnections(host)
            mapW2Throwable("GET $path", host, port, t)
        }
    }

    internal suspend fun <T> executeJsonPost(
        host: String,
        port: Int,
        path: String,
        expectedSpki: String,
        bearerToken: String,
        bodyJson: String,
        expectedCodes: Set<Int>,
        parser: (String) -> T,
    ): W2ApiResult<T> = withContext(Dispatchers.IO) {
        val client = getOrCreateClient(host, expectedSpki, 15L, networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$path"
        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .post(bodyJson.toRequestBody(jsonMediaType))
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body)
                parseW2Response(response.code, rawBody, expectedCodes, parser)
            }
        } catch (t: Throwable) {
            if (t is IOException) evictPeerConnections(host)
            mapW2Throwable("POST $path", host, port, t)
        }
    }

    suspend fun sendBackgroundHeartbeat(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        request: BackgroundHeartbeatRequestDto,
    ): W2ApiResult<BackgroundHeartbeatResponseDto> {
        val bodyJson = ProtocolJsonParser.encodeBackgroundHeartbeatRequest(request)
        return executeJsonPost(
            host = host,
            port = port,
            path = "/v1/background/heartbeat",
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            bodyJson = bodyJson,
            expectedCodes = setOf(200),
            parser = ProtocolJsonParser::parseBackgroundHeartbeatResponse,
        )
    }

    internal suspend fun <T> executeJsonPut(
        host: String,
        port: Int,
        path: String,
        expectedSpki: String,
        bearerToken: String,
        bodyJson: String,
        expectedCodes: Set<Int>,
        parser: (String) -> T,
    ): W2ApiResult<T> = withContext(Dispatchers.IO) {
        val client = getOrCreateClient(host, expectedSpki, 15L, networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$path"
        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .put(bodyJson.toRequestBody(jsonMediaType))
                .build()
            client.newCall(request).execute().use { response ->
                val rawBody = readBoundedBody(response.body)
                parseW2Response(response.code, rawBody, expectedCodes, parser)
            }
        } catch (t: Throwable) {
            if (t is IOException) evictPeerConnections(host)
            mapW2Throwable("PUT $path", host, port, t)
        }
    }

    internal fun <T> parseW2Response(
        code: Int,
        rawBody: String,
        expectedCodes: Set<Int>,
        parser: (String) -> T,
    ): W2ApiResult<T> {
        if (code == 401) {
            return W2ApiResult.Unauthorized("MacBook rejected the pairing credential.")
        }
        if (code in expectedCodes) {
            return try {
                W2ApiResult.Success(parser(rawBody))
            } catch (e: ProtocolValidationException) {
                W2ApiResult.HttpError(502, "INVALID_RESPONSE", e.message ?: "Invalid protocol response")
            }
        }
        val err = ProtocolJsonParser.parseErrorEnvelope(rawBody)
        return W2ApiResult.HttpError(
            httpCode = code,
            errorCode = err?.error?.code,
            message = err?.error?.message ?: "HTTP $code",
        )
    }

    internal fun <T> mapW2Throwable(
        op: String,
        host: String,
        port: Int,
        t: Throwable,
    ): W2ApiResult<T> {
        if (t is kotlinx.coroutines.CancellationException) throw t
        safeLog("$op failed ($host:$port): ${t::class.java.simpleName}: ${t.message}")
        return when (t) {
            is CertificateException -> W2ApiResult.CertificateMismatch(t.message ?: "Certificate verification failed")
            is SSLPeerUnverifiedException -> W2ApiResult.CertificateMismatch("Mac certificate identity mismatch")
            is SSLHandshakeException -> {
                if (t.cause is CertificateException) {
                    W2ApiResult.CertificateMismatch(t.cause?.message ?: "Certificate pin mismatch")
                } else {
                    W2ApiResult.NetworkError("TLS handshake failed")
                }
            }
            is SourceChangedException -> W2ApiResult.HttpError(409, "SOURCE_CHANGED", t.message ?: "Source file changed")
            else -> W2ApiResult.NetworkError(t.message ?: "Network error")
        }
    }

    internal fun readBoundedBody(body: ResponseBody?): String {
        if (body == null) return ""
        val declared = body.contentLength()
        if (declared > ProtocolJsonParser.MAX_JSON_BYTES) {
            throw IOException("Response body exceeds 256 KiB limit")
        }
        val stream = body.byteStream()
        val out = java.io.ByteArrayOutputStream()
        val buf = ByteArray(8192)
        var total = 0
        while (true) {
            val read = stream.read(buf)
            if (read == -1) break
            total += read
            if (total > ProtocolJsonParser.MAX_JSON_BYTES) {
                throw IOException("Response body exceeds 256 KiB limit")
            }
            out.write(buf, 0, read)
        }
        return out.toByteArray().toString(Charsets.UTF_8)
    }

    private fun readBoundedBody(bytes: ByteArray?): String {
        if (bytes == null) return ""
        if (bytes.size > ProtocolJsonParser.MAX_JSON_BYTES) {
            throw IOException("Response body exceeds 256 KiB limit")
        }
        return bytes.toString(Charsets.UTF_8)
    }
}
