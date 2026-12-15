package com.droidbridge.android.network.api

import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.network.protocol.AndroidRemoteCommandResponseDto
import com.droidbridge.android.network.protocol.AndroidRemoteRequestsResponseDto
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.network.protocol.RemoteFsJsonParser
import com.droidbridge.android.network.protocol.RemoteGrantDto
import com.droidbridge.android.network.protocol.RemoteGrantsResponseDto
import com.droidbridge.android.network.protocol.RemoteListResponseDto
import com.droidbridge.android.network.protocol.RemoteMkdirResponseDto
import com.droidbridge.android.network.protocol.RemoteMutationResponseDto
import com.droidbridge.android.network.protocol.RemotePathValidator
import com.droidbridge.android.network.protocol.RemoteStatResponseDto
import com.droidbridge.android.transfer.SourceChangedException
import com.droidbridge.android.transfer.StreamingEngine
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.withContext
import okhttp3.MediaType
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.Request
import okhttp3.RequestBody
import okhttp3.RequestBody.Companion.toRequestBody
import okio.BufferedSink
import java.io.IOException
import java.io.InputStream
import java.net.URLEncoder
import java.security.MessageDigest
import kotlin.coroutines.CoroutineContext

data class ThumbnailPayload(
    val contentType: String,
    val bytes: ByteArray,
)

data class RemoteStreamDownloadResult<T>(
    val value: T,
    val contentLength: Long?,
    val headerSha256: String?,
)

/**
 * Phase 3 (Protocol v1.1) HTTP client extensions over [DroidBridgeApiClient].
 * Preserves peer-scoped pinned TLS, bearer auth, HTTP/1.1, and strict JSON validation.
 */
class RemoteFsApiClient(
    private val apiClient: DroidBridgeApiClient,
) {
    companion object {
        const val MAX_THUMBNAIL_BYTES = 256 * 1024
        private val SHA256_REGEX = Regex("^[0-9a-f]{64}$")
    }

    suspend fun listMacGrants(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
    ): W2ApiResult<RemoteGrantsResponseDto> = apiClient.executeJsonGet(
        host = host,
        port = port,
        path = "/v1/fs/mac/grants",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        parser = RemoteFsJsonParser::parseGrantsResponse,
    )

    suspend fun listMacDirectory(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        query: String? = null,
        cursor: String? = null,
        limit: Int = 100,
    ): W2ApiResult<RemoteListResponseDto> {
        val encodedPath = encodeParam(RemotePathValidator.encodeQueryPath(path))
        val boundedLimit = limit.coerceIn(1, 500)
        val queryPart = query?.trim()?.takeIf { it.isNotEmpty() }?.let { "&query=${encodeParam(it.take(128))}" }.orEmpty()
        val cursorPart = cursor?.let { "&cursor=${encodeParam(it)}" }.orEmpty()
        val route = "/v1/fs/mac/list?grantId=${encodeParam(grantId)}&path=$encodedPath&limit=$boundedLimit$queryPart$cursorPart"
        return apiClient.executeJsonGet(
            host = host,
            port = port,
            path = route,
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            parser = RemoteFsJsonParser::parseListResponse,
        )
    }

    suspend fun statMacEntry(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
    ): W2ApiResult<RemoteStatResponseDto> {
        val encodedPath = encodeParam(RemotePathValidator.encodeQueryPath(path))
        val route = "/v1/fs/mac/stat?grantId=${encodeParam(grantId)}&path=$encodedPath"
        return apiClient.executeJsonGet(
            host = host,
            port = port,
            path = route,
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            parser = RemoteFsJsonParser::parseStatResponse,
        )
    }

    suspend fun fetchMacThumbnail(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        maxSize: Int = 256,
    ): W2ApiResult<ThumbnailPayload> = withContext(Dispatchers.IO) {
        val encodedPath = encodeParam(RemotePathValidator.encodeQueryPath(path))
        val boundedSize = maxSize.coerceIn(64, 512)
        val route = "/v1/fs/mac/thumbnail?grantId=${encodeParam(grantId)}&path=$encodedPath&maxSize=$boundedSize"
        val client = apiClient.getOrCreateClient(host, expectedSpki, 15L, apiClient.networkContextProvider())
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$route"
        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .get()
                .build()
            client.newCall(request).execute().use { response ->
                val contentType = response.header("Content-Type")?.lowercase().orEmpty()
                if (response.code != 200) {
                    val rawBody = apiClient.readBoundedBody(response.body)
                    return@withContext apiClient.parseW2Response(response.code, rawBody, setOf(200)) {
                        throw IllegalStateException("Unexpected non-200")
                    }
                }
                if (!contentType.startsWith("image/jpeg") && !contentType.startsWith("image/png")) {
                    return@withContext W2ApiResult.HttpError(415, "UNSUPPORTED_MEDIA", "Unsupported thumbnail type")
                }
                val bytes = response.body?.source()?.use { source ->
                    val buffer = okio.Buffer()
                    var total = 0L
                    while (true) {
                        val read = source.read(buffer, 8192L)
                        if (read == -1L) break
                        total += read
                        if (total > MAX_THUMBNAIL_BYTES) {
                            return@withContext W2ApiResult.HttpError(413, "LIMIT_EXCEEDED", "Thumbnail exceeds 256 KiB limit")
                        }
                    }
                    buffer.readByteArray()
                } ?: ByteArray(0)
                W2ApiResult.Success(ThumbnailPayload(contentType, bytes))
            }
        } catch (t: Throwable) {
            if (t is IOException) apiClient.evictPeerConnections(host)
            apiClient.mapW2Throwable("GET $route", host, port, t)
        }
    }

    suspend fun createMacDirectory(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        idempotencyKey: String? = null,
    ): W2ApiResult<RemoteMkdirResponseDto> = apiClient.executeJsonPost(
        host = host,
        port = port,
        path = "/v1/fs/mac/mkdir",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = RemoteFsJsonParser.encodeMkdirRequest(grantId, path, idempotencyKey),
        expectedCodes = setOf(200, 201),
        parser = RemoteFsJsonParser::parseMkdirResponse,
    )

    suspend fun renameMacEntry(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        newName: String,
        expectedModifiedAtEpochMs: Long? = null,
        idempotencyKey: String? = null,
    ): W2ApiResult<RemoteMutationResponseDto> = apiClient.executeJsonPost(
        host = host,
        port = port,
        path = "/v1/fs/mac/rename",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = RemoteFsJsonParser.encodeRenameRequest(
            grantId = grantId,
            path = path,
            newName = newName,
            expectedModifiedAtEpochMs = expectedModifiedAtEpochMs,
            idempotencyKey = idempotencyKey,
        ),
        expectedCodes = setOf(200),
        parser = RemoteFsJsonParser::parseMutationResponse,
    )

    suspend fun deleteMacEntry(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        expectedModifiedAtEpochMs: Long? = null,
        idempotencyKey: String? = null,
    ): W2ApiResult<RemoteMutationResponseDto> = apiClient.executeJsonPost(
        host = host,
        port = port,
        path = "/v1/fs/mac/delete",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = RemoteFsJsonParser.encodeDeleteRequest(
            grantId = grantId,
            path = path,
            expectedModifiedAtEpochMs = expectedModifiedAtEpochMs,
            idempotencyKey = idempotencyKey,
        ),
        expectedCodes = setOf(200),
        parser = RemoteFsJsonParser::parseMutationResponse,
    )

    suspend fun <T> downloadMacFile(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        handler: suspend (stream: InputStream, contentLength: Long?, headerSha256: String?) -> T,
    ): W2ApiResult<T> {
        val encodedPath = encodeParam(RemotePathValidator.encodeQueryPath(path))
        val route = "/v1/fs/mac/download?grantId=${encodeParam(grantId)}&path=$encodedPath"
        return downloadStream(host, port, route, expectedSpki, bearerToken, handler)
    }

    suspend fun uploadMacFile(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grantId: String,
        path: List<String>,
        expectedSizeBytes: Long,
        expectedSha256: String,
        overwrite: String = "fail",
        openStream: () -> InputStream,
        onBytesSent: (Long) -> Unit,
    ): W2ApiResult<Unit> {
        val encodedPath = encodeParam(RemotePathValidator.encodeQueryPath(path))
        val safeOverwrite = if (overwrite == "rename") "rename" else "fail"
        val route = "/v1/fs/mac/upload?grantId=${encodeParam(grantId)}&path=$encodedPath&overwrite=$safeOverwrite"
        return uploadStream(
            host = host,
            port = port,
            route = route,
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            contentType = apiClient.octetStreamMediaType,
            expectedSizeBytes = expectedSizeBytes,
            expectedSha256 = expectedSha256,
            openStream = openStream,
            onBytesSent = onBytesSent,
        )
    }

    // --- Mac -> Android Remote Browse Relay ---

    suspend fun syncAndroidGrants(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        grants: List<RemoteGrantDto>,
    ): W2ApiResult<Unit> = apiClient.executeJsonPut(
        host = host,
        port = port,
        path = "/v1/fs/android/grants",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = RemoteFsJsonParser.encodeAndroidGrantsSync(grants),
        expectedCodes = setOf(200, 204),
        parser = { Unit },
    )

    suspend fun pollAndroidRequests(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        waitMs: Long = 15_000L,
    ): W2ApiResult<AndroidRemoteRequestsResponseDto> {
        val boundedWait = waitMs.coerceIn(0L, 15_000L)
        return apiClient.executeJsonGet(
            host = host,
            port = port,
            path = "/v1/fs/android/requests?waitMs=$boundedWait",
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            readTimeoutSeconds = (boundedWait / 1000L) + 10L,
            parser = RemoteFsJsonParser::parseAndroidRequestsResponse,
        )
    }

    suspend fun postAndroidCommandResponse(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        response: AndroidRemoteCommandResponseDto,
    ): W2ApiResult<Unit> = apiClient.executeJsonPost(
        host = host,
        port = port,
        path = "/v1/fs/android/requests/${encodeParam(response.requestId)}/response",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = RemoteFsJsonParser.encodeAndroidCommandResponse(response),
        expectedCodes = setOf(200, 202, 204),
        parser = { Unit },
    )

    suspend fun uploadAndroidRelayStream(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        requestId: String,
        contentType: String,
        expectedSizeBytes: Long,
        expectedSha256: String?,
        openStream: () -> InputStream,
        onBytesSent: (Long) -> Unit = {},
    ): W2ApiResult<Unit> = uploadStream(
        host = host,
        port = port,
        route = "/v1/fs/android/requests/${encodeParam(requestId)}/stream",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        contentType = contentType.toMediaType(),
        expectedSizeBytes = expectedSizeBytes,
        expectedSha256 = expectedSha256,
        openStream = openStream,
        onBytesSent = onBytesSent,
    )

    suspend fun <T> downloadAndroidRelayStream(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        requestId: String,
        handler: suspend (stream: InputStream, contentLength: Long?, headerSha256: String?) -> T,
    ): W2ApiResult<T> = downloadStream(
        host = host,
        port = port,
        route = "/v1/fs/android/requests/${encodeParam(requestId)}/stream",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        handler = handler,
    )

    private suspend fun <T> downloadStream(
        host: String,
        port: Int,
        route: String,
        expectedSpki: String,
        bearerToken: String,
        handler: suspend (stream: InputStream, contentLength: Long?, headerSha256: String?) -> T,
    ): W2ApiResult<T> = withContext(Dispatchers.IO) {
        val client = apiClient.streamingClient(host, expectedSpki)
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$route"
        try {
            val request = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .get()
                .build()
            client.newCall(request).execute().use { response ->
                if (response.code != 200) {
                    val rawBody = apiClient.readBoundedBody(response.body)
                    return@withContext apiClient.parseW2Response(response.code, rawBody, setOf(200)) {
                        throw IllegalStateException("Unexpected non-200")
                    }
                }
                val contentLength = response.header("Content-Length")?.toLongOrNull()
                val headerSha = response.header("X-DroidBridge-Sha256")
                    ?.trim()?.lowercase()?.takeIf { SHA256_REGEX.matches(it) }
                val body = response.body ?: return@withContext W2ApiResult.HttpError(
                    httpCode = 500,
                    errorCode = "INTERNAL",
                    message = "Empty response body",
                )
                val result = body.byteStream().use { stream ->
                    handler(stream, contentLength, headerSha)
                }
                W2ApiResult.Success(result)
            }
        } catch (t: Throwable) {
            if (t is IOException) apiClient.evictPeerConnections(host)
            apiClient.mapW2Throwable("GET $route", host, port, t)
        }
    }

    private suspend fun uploadStream(
        host: String,
        port: Int,
        route: String,
        expectedSpki: String,
        bearerToken: String,
        contentType: MediaType,
        expectedSizeBytes: Long,
        expectedSha256: String?,
        openStream: () -> InputStream,
        onBytesSent: (Long) -> Unit,
    ): W2ApiResult<Unit> = withContext(Dispatchers.IO) {
        val client = apiClient.streamingClient(host, expectedSpki)
        val url = "https://${LocalNetworkValidator.formatUrlHostWithoutScope(host)}:$port$route"
        val callerContext: CoroutineContext = currentCoroutineContext()
        val body = object : RequestBody() {
            override fun contentType(): MediaType = contentType
            override fun contentLength(): Long = expectedSizeBytes
            override fun isOneShot(): Boolean = true
            override fun writeTo(sink: BufferedSink) {
                val digest = MessageDigest.getInstance("SHA-256")
                val buffer = ByteArray(StreamingEngine.DEFAULT_BUFFER_SIZE_BYTES)
                var sent = 0L
                openStream().use { input ->
                    while (true) {
                        callerContext.ensureActive()
                        val read = input.read(buffer)
                        if (read == -1) break
                        if (read == 0) continue
                        sent += read.toLong()
                        if (sent > expectedSizeBytes) {
                            throw SourceChangedException("Source grew beyond expected size")
                        }
                        digest.update(buffer, 0, read)
                        sink.write(buffer, 0, read)
                        onBytesSent(sent)
                    }
                }
                if (sent != expectedSizeBytes) {
                    throw SourceChangedException("Source size changed during upload")
                }
                if (expectedSha256 != null) {
                    val actualSha = digest.digest().joinToString("") { "%02x".format(it) }
                    if (!actualSha.equals(expectedSha256, ignoreCase = true)) {
                        throw SourceChangedException("Source content changed during upload")
                    }
                }
                sink.flush()
            }
        }
        try {
            val builder = Request.Builder()
                .url(url)
                .header("Authorization", "Bearer $bearerToken")
                .put(body)
            if (expectedSha256 != null) {
                builder.header("X-DroidBridge-Sha256", expectedSha256)
            }
            client.newCall(builder.build()).execute().use { response ->
                val rawBody = apiClient.readBoundedBody(response.body)
                apiClient.parseW2Response(response.code, rawBody, setOf(200, 201, 204)) { Unit }
            }
        } catch (t: Throwable) {
            if (t is IOException) apiClient.evictPeerConnections(host)
            apiClient.mapW2Throwable("PUT $route", host, port, t)
        }
    }

    private fun encodeParam(value: String): String =
        URLEncoder.encode(value, Charsets.UTF_8.name()).replace("+", "%20")
}
