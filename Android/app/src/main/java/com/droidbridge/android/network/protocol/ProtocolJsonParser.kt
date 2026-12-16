package com.droidbridge.android.network.protocol

import com.droidbridge.android.network.LocalNetworkValidator
import kotlinx.serialization.SerializationException
import kotlinx.serialization.json.Json

class ProtocolValidationException(message: String, cause: Throwable? = null) :
    Exception(message, cause)

/**
 * Strict Protocol v1.0 JSON parser and validator.
 * - Enforces 256 KiB payload ceiling
 * - Rejects duplicate JSON object keys at any depth
 * - Ignores unknown optional fields
 * - Validates v=1, UUIDs, SPKI hex, 43-char base64url tokens, ports, and local literal IPs
 */
object ProtocolJsonParser {

    const val MAX_JSON_BYTES = 256 * 1024 // 256 KiB
    const val SUPPORTED_VERSION = 1
    const val MAX_FILES_PER_BATCH = 1000
    const val MAX_RELATIVE_DEPTH = 32

    private val UUID_REGEX =
        Regex("^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{4}-[0-9a-fA-F]{12}$")
    private val SPKI_HEX_REGEX = Regex("^[0-9a-f]{64}$")
    private val TOKEN_BASE64URL_REGEX = Regex("^[A-Za-z0-9_-]{43}$")
    private val ALLOWED_DIRECTIONS = setOf("phone_to_mac", "mac_to_phone")
    private val ALLOWED_HEARTBEAT_MODES = setOf("foreground", "background", "unavailable")
    private val ALLOWED_TRANSFER_STATES = setOf(
        "pending",
        "accepted",
        "transferring",
        "completed",
        "rejected",
        "cancelled",
        "failed",
        "expired",
    )

    @PublishedApi
    internal val strictJson = Json {
        ignoreUnknownKeys = true
        isLenient = false
        coerceInputValues = false
        encodeDefaults = true
    }

    fun parseQrPairingPayload(
        rawJson: String,
        allowLoopbackForTest: Boolean = false,
    ): QrPairingPayload {
        val dto: QrPairingPayload = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.macId, "macId")
        if (dto.name.isBlank()) throw ProtocolValidationException("Missing or blank name")
        if (!LocalNetworkValidator.isValidLocalLiteralIp(dto.host, allowLoopbackForTest)) {
            throw ProtocolValidationException("Non-local or invalid literal host IP")
        }
        if (dto.port !in 1..65535) {
            throw ProtocolValidationException("Invalid port: ${dto.port}")
        }
        if (!SPKI_HEX_REGEX.matches(dto.spki)) {
            throw ProtocolValidationException("Invalid SPKI fingerprint format")
        }
        if (!TOKEN_BASE64URL_REGEX.matches(dto.invite)) {
            throw ProtocolValidationException("Invalid invitation token format")
        }
        return dto
    }

    fun encodePairRequest(request: PairRequestDto): String {
        requireVersion(request.v)
        requireUuid(request.phoneId, "phoneId")
        if (!TOKEN_BASE64URL_REGEX.matches(request.invite)) {
            throw ProtocolValidationException("Invalid invitation token format")
        }
        if (request.name.isBlank()) throw ProtocolValidationException("Missing phone name")
        return strictJson.encodeToString(PairRequestDto.serializer(), request)
    }

    fun parsePairResponse(rawJson: String): PairResponseDto {
        val dto: PairResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.macId, "macId")
        requireUuid(dto.phoneId, "phoneId")
        requireUuid(dto.pairId, "pairId")
        if (!TOKEN_BASE64URL_REGEX.matches(dto.token)) {
            throw ProtocolValidationException("Invalid bearer token format")
        }
        return dto
    }

    fun parseInfoResponse(rawJson: String): InfoResponseDto {
        val dto: InfoResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.macId, "macId")
        requireUuid(dto.pairId, "pairId")
        if (dto.name.isBlank()) throw ProtocolValidationException("Missing Mac name")
        return dto
    }

    fun parseErrorEnvelope(rawJson: String): ErrorEnvelopeDto? {
        return runCatching {
            val dto: ErrorEnvelopeDto = decodeStrict(rawJson)
            requireVersion(dto.v)
            dto
        }.getOrNull()
    }

    fun encodeTransferManifest(manifest: TransferManifestDto): String {
        validateTransferManifest(manifest)
        return strictJson.encodeToString(TransferManifestDto.serializer(), manifest)
    }

    fun encodeTransferDecision(accept: Boolean): String =
        strictJson.encodeToString(
            TransferDecisionRequestDto.serializer(),
            TransferDecisionRequestDto(v = SUPPORTED_VERSION, accept = accept),
        )

    fun encodeDownloadReceipt(sizeBytes: Long, sha256Hex: String): String {
        if (sizeBytes < 0L) throw ProtocolValidationException("Negative receipt sizeBytes")
        if (!SPKI_HEX_REGEX.matches(sha256Hex)) throw ProtocolValidationException("Invalid receipt sha256")
        return strictJson.encodeToString(
            DownloadReceiptRequestDto.serializer(),
            DownloadReceiptRequestDto(v = SUPPORTED_VERSION, sizeBytes = sizeBytes, sha256 = sha256Hex),
        )
    }

    fun encodeTransferAction(): String =
        strictJson.encodeToString(
            TransferActionRequestDto.serializer(),
            TransferActionRequestDto(v = SUPPORTED_VERSION),
        )

    fun encodeTransferFail(code: String? = null, message: String? = null): String =
        strictJson.encodeToString(
            TransferFailRequestDto.serializer(),
            TransferFailRequestDto(v = SUPPORTED_VERSION, code = code, message = message),
        )

    fun parseOffersResponse(rawJson: String): OffersResponseDto {
        val dto: OffersResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        dto.offers.forEach { validateTransferStatus(it) }
        return dto
    }

    fun parseTransferStateResponse(rawJson: String): TransferStateResponseDto {
        val dto: TransferStateResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.transferId, "transferId")
        requireTransferState(dto.state)
        return dto
    }

    fun parseTransferStatus(rawJson: String): TransferStatusDto {
        val dto: TransferStatusDto = decodeStrict(rawJson)
        validateTransferStatus(dto)
        return dto
    }

    fun parseFileVerifiedResponse(rawJson: String): FileVerifiedResponseDto {
        val dto: FileVerifiedResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.fileId, "fileId")
        return dto
    }

    fun validateTransferStatus(status: TransferStatusDto) {
        requireVersion(status.v)
        validateTransferManifest(status.manifest)
        requireTransferState(status.state)
        status.verifiedFileIds.forEach { requireUuid(it, "verifiedFileIds") }
    }

    fun validateTransferManifest(manifest: TransferManifestDto) {
        requireVersion(manifest.v)
        requireUuid(manifest.transferId, "transferId")
        if (manifest.direction !in ALLOWED_DIRECTIONS) {
            throw ProtocolValidationException("Unsupported transfer direction: ${manifest.direction}")
        }
        if (manifest.files.isEmpty() || manifest.files.size > MAX_FILES_PER_BATCH) {
            throw ProtocolValidationException("Invalid manifest file count: ${manifest.files.size}")
        }
        val seenIds = HashSet<String>(manifest.files.size)
        for (file in manifest.files) {
            requireUuid(file.fileId, "fileId")
            if (!seenIds.add(file.fileId.lowercase())) {
                throw ProtocolValidationException("Duplicate fileId in manifest")
            }
            if (file.sizeBytes < 0L) {
                throw ProtocolValidationException("Negative file sizeBytes")
            }
            if (!SPKI_HEX_REGEX.matches(file.sha256)) {
                throw ProtocolValidationException("Invalid file sha256")
            }
            if (file.path.isEmpty() || file.path.size > MAX_RELATIVE_DEPTH) {
                throw ProtocolValidationException("Invalid file path depth: ${file.path.size}")
            }
            for (seg in file.path) {
                if (seg.isEmpty() || seg == "." || seg == ".." ||
                    seg.contains('/') || seg.contains('\\') || seg.contains('\u0000')
                ) {
                    throw ProtocolValidationException("Unsafe path segment in manifest")
                }
            }
        }
    }

    private fun requireTransferState(state: String) {
        if (state !in ALLOWED_TRANSFER_STATES) {
            throw ProtocolValidationException("Unsupported transfer state: $state")
        }
    }

    fun isValidUuid(value: String): Boolean = UUID_REGEX.matches(value)

    fun isValidSpkiHex(value: String): Boolean = SPKI_HEX_REGEX.matches(value)

    internal inline fun <reified T> decodeStrict(rawJson: String): T {
        val bytes = rawJson.toByteArray(Charsets.UTF_8)
        if (bytes.size > MAX_JSON_BYTES) {
            throw ProtocolValidationException("JSON payload exceeds 256 KiB limit")
        }
        rejectDuplicateJsonKeys(rawJson)
        return try {
            strictJson.decodeFromString<T>(rawJson)
        } catch (e: SerializationException) {
            throw ProtocolValidationException("Malformed or invalid protocol JSON", e)
        } catch (e: IllegalArgumentException) {
            throw ProtocolValidationException("Invalid protocol JSON argument", e)
        }
    }

    fun encodeBackgroundHeartbeatRequest(dto: BackgroundHeartbeatRequestDto): String {
        requireVersion(dto.v)
        requireUuid(dto.sessionId, "sessionId")
        if (dto.sequence < 1L) {
            throw ProtocolValidationException("Heartbeat sequence must be >= 1")
        }
        if (dto.mode !in ALLOWED_HEARTBEAT_MODES) {
            throw ProtocolValidationException("Invalid heartbeat mode: ${dto.mode}")
        }
        return strictJson.encodeToString(BackgroundHeartbeatRequestDto.serializer(), dto)
    }

    fun parseBackgroundHeartbeatResponse(rawJson: String): BackgroundHeartbeatResponseDto {
        val dto: BackgroundHeartbeatResponseDto = decodeStrict(rawJson)
        requireVersion(dto.v)
        requireUuid(dto.sessionId, "sessionId")
        if (dto.acceptedSequence < 1L || dto.leaseSeconds <= 0 || dto.heartbeatIntervalSeconds <= 0) {
            throw ProtocolValidationException("Invalid heartbeat lease or sequence values")
        }
        return dto
    }

    internal fun requireVersion(v: Int) {
        if (v != SUPPORTED_VERSION) {
            throw ProtocolValidationException("Unsupported protocol version: $v")
        }
    }

    internal fun requireUuid(value: String, field: String) {
        if (!UUID_REGEX.matches(value)) {
            throw ProtocolValidationException("Invalid UUID for $field")
        }
    }

    /**
     * Lightweight recursive-descent JSON key uniqueness check.
     * Rejects duplicate object keys even when kotlinx.serialization would overwrite them.
     */
    internal fun rejectDuplicateJsonKeys(input: String) {
        val scanner = JsonKeyScanner(input)
        scanner.scanValue()
        scanner.skipWhitespace()
        if (!scanner.isAtEnd()) {
            throw ProtocolValidationException("Trailing characters after JSON payload")
        }
    }

    private class JsonKeyScanner(private val s: String) {
        private var pos = 0

        fun isAtEnd(): Boolean = pos >= s.length

        fun skipWhitespace() {
            while (pos < s.length && s[pos] in charArrayOf(' ', '\t', '\r', '\n')) {
                pos++
            }
        }

        fun scanValue() {
            skipWhitespace()
            if (isAtEnd()) throw ProtocolValidationException("Unexpected end of JSON")
            when (s[pos]) {
                '{' -> scanObject()
                '[' -> scanArray()
                '"' -> {
                    scanString()
                }
                't', 'f' -> scanBoolean()
                'n' -> scanNull()
                '-', in '0'..'9' -> scanNumber()
                else -> throw ProtocolValidationException("Unexpected JSON token at index $pos")
            }
        }

        private fun scanObject() {
            pos++ // '{'
            skipWhitespace()
            if (!isAtEnd() && s[pos] == '}') {
                pos++
                return
            }
            val keys = HashSet<String>()
            while (true) {
                skipWhitespace()
                if (isAtEnd() || s[pos] != '"') {
                    throw ProtocolValidationException("Expected string key at index $pos")
                }
                val key = scanString()
                if (!keys.add(key)) {
                    throw ProtocolValidationException("Duplicate JSON key detected: $key")
                }
                skipWhitespace()
                if (isAtEnd() || s[pos] != ':') {
                    throw ProtocolValidationException("Expected ':' after key at index $pos")
                }
                pos++
                scanValue()
                skipWhitespace()
                if (isAtEnd()) throw ProtocolValidationException("Unterminated JSON object")
                when (s[pos]) {
                    ',' -> pos++
                    '}' -> {
                        pos++
                        return
                    }
                    else -> throw ProtocolValidationException("Expected ',' or '}' at index $pos")
                }
            }
        }

        private fun scanArray() {
            pos++ // '['
            skipWhitespace()
            if (!isAtEnd() && s[pos] == ']') {
                pos++
                return
            }
            while (true) {
                scanValue()
                skipWhitespace()
                if (isAtEnd()) throw ProtocolValidationException("Unterminated JSON array")
                when (s[pos]) {
                    ',' -> pos++
                    ']' -> {
                        pos++
                        return
                    }
                    else -> throw ProtocolValidationException("Expected ',' or ']' at index $pos")
                }
            }
        }

        private fun scanString(): String {
            pos++ // opening '"'
            val sb = StringBuilder()
            while (pos < s.length) {
                val c = s[pos++]
                when {
                    c == '"' -> return sb.toString()
                    c == '\\' -> {
                        if (pos >= s.length) throw ProtocolValidationException("Unterminated escape")
                        when (val esc = s[pos++]) {
                            '"', '\\', '/' -> sb.append(esc)
                            'b' -> sb.append('\b')
                            'f' -> sb.append('\u000C')
                            'n' -> sb.append('\n')
                            'r' -> sb.append('\r')
                            't' -> sb.append('\t')
                            'u' -> {
                                if (pos + 4 > s.length) {
                                    throw ProtocolValidationException("Invalid unicode escape")
                                }
                                val hex = s.substring(pos, pos + 4)
                                val code = hex.toIntOrNull(16)
                                    ?: throw ProtocolValidationException("Invalid unicode hex: $hex")
                                sb.append(code.toChar())
                                pos += 4
                            }
                            else -> throw ProtocolValidationException("Invalid escape '\\$esc'")
                        }
                    }
                    c.code < 0x20 -> throw ProtocolValidationException("Unescaped control char in string")
                    else -> sb.append(c)
                }
            }
            throw ProtocolValidationException("Unterminated JSON string")
        }

        private fun scanBoolean() {
            if (s.startsWith("true", pos)) {
                pos += 4
            } else if (s.startsWith("false", pos)) {
                pos += 5
            } else {
                throw ProtocolValidationException("Invalid boolean at index $pos")
            }
        }

        private fun scanNull() {
            if (s.startsWith("null", pos)) {
                pos += 4
            } else {
                throw ProtocolValidationException("Invalid null at index $pos")
            }
        }

        private fun scanNumber() {
            val start = pos
            if (s[pos] == '-') pos++
            if (pos >= s.length || s[pos] !in '0'..'9') {
                throw ProtocolValidationException("Invalid number at index $start")
            }
            if (s[pos] == '0') {
                pos++
            } else {
                while (pos < s.length && s[pos] in '0'..'9') pos++
            }
            if (pos < s.length && s[pos] == '.') {
                pos++
                if (pos >= s.length || s[pos] !in '0'..'9') {
                    throw ProtocolValidationException("Invalid fraction at index $pos")
                }
                while (pos < s.length && s[pos] in '0'..'9') pos++
            }
            if (pos < s.length && (s[pos] == 'e' || s[pos] == 'E')) {
                pos++
                if (pos < s.length && (s[pos] == '+' || s[pos] == '-')) pos++
                if (pos >= s.length || s[pos] !in '0'..'9') {
                    throw ProtocolValidationException("Invalid exponent at index $pos")
                }
                while (pos < s.length && s[pos] in '0'..'9') pos++
            }
        }
    }
}
