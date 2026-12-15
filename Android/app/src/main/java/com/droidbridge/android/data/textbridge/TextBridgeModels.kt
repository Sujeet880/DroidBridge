package com.droidbridge.android.data.textbridge

import com.droidbridge.android.network.protocol.ProtocolValidationException
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json

@Serializable
data class TextBridgeMessageDto(
    val v: Int = 1,
    val messageId: String,
    val text: String,
    val createdAtEpochMs: Long,
)

@Serializable
data class TextBridgeInboxResponseDto(
    val v: Int = 1,
    val messages: List<TextBridgeMessageDto> = emptyList(),
)

@Serializable
data class TextBridgeAckResponseDto(
    val v: Int = 1,
    val messageId: String,
    val state: String,
)

object TextBridgeValidation {
    const val CAPABILITY_TEXT_BRIDGE_V1 = "text_bridge_v1"
    const val MAX_UTF8_BYTES = 65_536
    const val MAX_IN_MEMORY_HISTORY = 20

    private val uuidRegex = Regex(
        "^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$",
    )

    fun utf8ByteCount(text: String): Int = text.toByteArray(Charsets.UTF_8).size

    fun validateOutgoingText(text: String): String? {
        if (text.trim().isEmpty()) {
            return "Enter or paste non-empty text to send."
        }
        val bytes = utf8ByteCount(text)
        if (bytes > MAX_UTF8_BYTES) {
            return "Message exceeds 64 KiB UTF-8 limit ($bytes / $MAX_UTF8_BYTES bytes)."
        }
        return null
    }

    fun isValidIncomingMessage(msg: TextBridgeMessageDto): Boolean {
        if (msg.v != 1) return false
        if (!uuidRegex.matches(msg.messageId)) return false
        if (msg.createdAtEpochMs <= 0L) return false
        if (msg.text.trim().isEmpty()) return false
        if (utf8ByteCount(msg.text) > MAX_UTF8_BYTES) return false
        return true
    }
}

object TextBridgeJsonParser {
    private val json = Json {
        ignoreUnknownKeys = true
        encodeDefaults = true
    }

    fun encodeSubmitRequest(dto: TextBridgeMessageDto): String =
        json.encodeToString(TextBridgeMessageDto.serializer(), dto)

    fun parseInboxResponse(raw: String): TextBridgeInboxResponseDto {
        val parsed = runCatching {
            json.decodeFromString(TextBridgeInboxResponseDto.serializer(), raw)
        }.getOrElse { throw ProtocolValidationException("Invalid text inbox JSON") }
        if (parsed.v != 1) {
            throw ProtocolValidationException("Unsupported text inbox version: ${parsed.v}")
        }
        return parsed
    }

    fun parseAckResponse(raw: String): TextBridgeAckResponseDto {
        val parsed = runCatching {
            json.decodeFromString(TextBridgeAckResponseDto.serializer(), raw)
        }.getOrElse { throw ProtocolValidationException("Invalid text response JSON") }
        if (parsed.v != 1) {
            throw ProtocolValidationException("Unsupported text response version: ${parsed.v}")
        }
        return parsed
    }
}

enum class SentTextStatus {
    SENDING,
    DELIVERED,
    FAILED,
}

data class SentTextRecord(
    val messageId: String,
    val pairId: String,
    val macDisplayName: String,
    val text: String,
    val createdAtEpochMs: Long,
    val status: SentTextStatus,
    val errorMessage: String? = null,
)

data class ReceivedTextRecord(
    val messageId: String,
    val pairId: String,
    val senderName: String,
    val text: String,
    val createdAtEpochMs: Long,
    val receivedAtEpochMs: Long,
)
