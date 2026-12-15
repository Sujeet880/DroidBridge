package com.droidbridge.android.network.api

import com.droidbridge.android.data.textbridge.TextBridgeAckResponseDto
import com.droidbridge.android.data.textbridge.TextBridgeInboxResponseDto
import com.droidbridge.android.data.textbridge.TextBridgeJsonParser
import com.droidbridge.android.data.textbridge.TextBridgeMessageDto
import java.net.URLEncoder

/**
 * Protocol v1.0 Text Bridge (`text_bridge_v1`) HTTP client over [DroidBridgeApiClient].
 * Reuses peer-pinned TLS, bearer authentication, and bounded JSON response parsing.
 * Never logs message text or clipboard data.
 */
class TextBridgeApiClient(
    private val apiClient: DroidBridgeApiClient,
) {
    suspend fun submitMessage(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        message: TextBridgeMessageDto,
    ): W2ApiResult<TextBridgeAckResponseDto> = apiClient.executeJsonPost(
        host = host,
        port = port,
        path = "/v1/text/messages",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        bodyJson = TextBridgeJsonParser.encodeSubmitRequest(message),
        expectedCodes = setOf(200, 201),
        parser = TextBridgeJsonParser::parseAckResponse,
    )

    suspend fun fetchInbox(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
    ): W2ApiResult<TextBridgeInboxResponseDto> = apiClient.executeJsonGet(
        host = host,
        port = port,
        path = "/v1/text/inbox",
        expectedSpki = expectedSpki,
        bearerToken = bearerToken,
        parser = TextBridgeJsonParser::parseInboxResponse,
    )

    suspend fun acknowledgeMessage(
        host: String,
        port: Int,
        expectedSpki: String,
        bearerToken: String,
        messageId: String,
    ): W2ApiResult<TextBridgeAckResponseDto> {
        val encodedId = URLEncoder.encode(messageId, "UTF-8").replace("+", "%20")
        return apiClient.executeJsonPost(
            host = host,
            port = port,
            path = "/v1/text/messages/$encodedId/ack",
            expectedSpki = expectedSpki,
            bearerToken = bearerToken,
            bodyJson = "{}",
            expectedCodes = setOf(200),
            parser = TextBridgeJsonParser::parseAckResponse,
        )
    }
}
