package com.droidbridge.android.network.protocol

import kotlinx.serialization.encodeToString

/**
 * Strict Phase 3 (Protocol v1.1) JSON parser & serializer.
 * Reuses [ProtocolJsonParser] 256 KiB bounds, duplicate-key rejection, and UUID checks.
 */
object RemoteFsJsonParser {
    private val ALLOWED_ACCESS = setOf("read_only", "read_write")
    private val ALLOWED_KINDS = setOf("file", "directory")
    private val ALLOWED_OPS = setOf("list", "stat", "thumbnail", "download", "upload", "mkdir")
    private val SHA256_HEX_REGEX = Regex("^[0-9a-f]{64}$")

    fun parseGrantsResponse(rawJson: String): RemoteGrantsResponseDto {
        val dto: RemoteGrantsResponseDto = ProtocolJsonParser.decodeStrict(rawJson)
        ProtocolJsonParser.requireVersion(dto.v)
        dto.grants.forEach(::validateGrant)
        return dto
    }

    fun parseListResponse(rawJson: String): RemoteListResponseDto {
        val dto: RemoteListResponseDto = ProtocolJsonParser.decodeStrict(rawJson)
        ProtocolJsonParser.requireVersion(dto.v)
        ProtocolJsonParser.requireUuid(dto.grantId, "grantId")
        RemotePathValidator.validateSegments(dto.path)
        dto.entries.forEach(::validateEntry)
        return dto
    }

    fun parseStatResponse(rawJson: String): RemoteStatResponseDto {
        val dto: RemoteStatResponseDto = ProtocolJsonParser.decodeStrict(rawJson)
        ProtocolJsonParser.requireVersion(dto.v)
        ProtocolJsonParser.requireUuid(dto.grantId, "grantId")
        RemotePathValidator.validateSegments(dto.path)
        validateEntry(dto.entry)
        return dto
    }

    fun parseMkdirResponse(rawJson: String): RemoteMkdirResponseDto {
        val dto: RemoteMkdirResponseDto = ProtocolJsonParser.decodeStrict(rawJson)
        ProtocolJsonParser.requireVersion(dto.v)
        ProtocolJsonParser.requireUuid(dto.grantId, "grantId")
        RemotePathValidator.validateSegments(dto.path)
        return dto
    }

    fun parseAndroidRequestsResponse(rawJson: String): AndroidRemoteRequestsResponseDto {
        val dto: AndroidRemoteRequestsResponseDto = ProtocolJsonParser.decodeStrict(rawJson)
        ProtocolJsonParser.requireVersion(dto.v)
        dto.requests.forEach(::validateCommand)
        return dto
    }

    fun encodeMkdirRequest(grantId: String, path: List<String>): String {
        ProtocolJsonParser.requireUuid(grantId, "grantId")
        RemotePathValidator.validateSegments(path)
        return ProtocolJsonParser.strictJson.encodeToString(
            RemoteMkdirRequestDto(v = 1, grantId = grantId, path = path),
        )
    }

    fun encodeAndroidGrantsSync(grants: List<RemoteGrantDto>): String {
        grants.forEach(::validateGrant)
        return ProtocolJsonParser.strictJson.encodeToString(
            AndroidGrantsSyncRequestDto(v = 1, grants = grants),
        )
    }

    fun encodeAndroidCommandResponse(response: AndroidRemoteCommandResponseDto): String {
        ProtocolJsonParser.requireVersion(response.v)
        ProtocolJsonParser.requireUuid(response.requestId, "requestId")
        return ProtocolJsonParser.strictJson.encodeToString(response)
    }

    private fun validateGrant(grant: RemoteGrantDto) {
        ProtocolJsonParser.requireUuid(grant.grantId, "grantId")
        if (grant.name.isBlank()) throw ProtocolValidationException("Grant name cannot be blank")
        if (grant.access !in ALLOWED_ACCESS) {
            throw ProtocolValidationException("Invalid grant access: ${grant.access}")
        }
        if (grant.createdAtEpochMs < 0L) {
            throw ProtocolValidationException("Invalid grant timestamp")
        }
    }

    private fun validateEntry(entry: RemoteEntryDto) {
        if (!RemotePathValidator.isValidSegment(entry.name)) {
            throw ProtocolValidationException("Invalid remote entry name")
        }
        if (entry.kind !in ALLOWED_KINDS) {
            throw ProtocolValidationException("Invalid entry kind: ${entry.kind}")
        }
        if (entry.sizeBytes < 0L) {
            throw ProtocolValidationException("Negative entry sizeBytes")
        }
    }

    private fun validateCommand(cmd: AndroidRemoteCommandDto) {
        ProtocolJsonParser.requireUuid(cmd.requestId, "requestId")
        ProtocolJsonParser.requireUuid(cmd.grantId, "grantId")
        if (cmd.op !in ALLOWED_OPS) {
            throw ProtocolValidationException("Unsupported remote fs op: ${cmd.op}")
        }
        RemotePathValidator.validateSegments(cmd.path)
        if (cmd.limit != null && (cmd.limit < 1 || cmd.limit > 500)) {
            throw ProtocolValidationException("Invalid pagination limit: ${cmd.limit}")
        }
        if (cmd.maxSize != null && (cmd.maxSize < 64 || cmd.maxSize > 512)) {
            throw ProtocolValidationException("Invalid thumbnail maxSize: ${cmd.maxSize}")
        }
        if (cmd.overwrite != null && cmd.overwrite !in setOf("fail", "rename")) {
            throw ProtocolValidationException("Invalid overwrite policy: ${cmd.overwrite}")
        }
        if (cmd.expectedSizeBytes != null && cmd.expectedSizeBytes < 0L) {
            throw ProtocolValidationException("Negative expectedSizeBytes")
        }
        if (cmd.expectedSha256 != null && !SHA256_HEX_REGEX.matches(cmd.expectedSha256)) {
            throw ProtocolValidationException("Invalid expectedSha256")
        }
    }
}
