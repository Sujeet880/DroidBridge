package com.droidbridge.android.network.protocol

import kotlinx.serialization.Serializable

/**
 * Wire DTOs for DroidBridge Phase 3 Remote Filesystem Access Protocol (v1.1).
 * Backward-compatible extension to Protocol v1.0 ("v": 1).
 */

@Serializable
data class RemoteGrantDto(
    val grantId: String,
    val name: String,
    val access: String,
    val allowDelete: Boolean = false,
    val createdAtEpochMs: Long,
    val scope: String = "selected_folder",
)

@Serializable
data class RemoteGrantsResponseDto(
    val v: Int,
    val grants: List<RemoteGrantDto> = emptyList(),
)

@Serializable
data class RemoteEntryDto(
    val name: String,
    val kind: String,
    val sizeBytes: Long,
    val modifiedAtEpochMs: Long,
    val mimeType: String? = null,
    val canRead: Boolean = true,
    val canWrite: Boolean = false,
    val canDelete: Boolean = false,
    val hasThumbnail: Boolean = false,
)

@Serializable
data class RemoteListResponseDto(
    val v: Int,
    val grantId: String,
    val path: List<String> = emptyList(),
    val entries: List<RemoteEntryDto> = emptyList(),
    val nextCursor: String? = null,
    val truncated: Boolean = false,
)

@Serializable
data class RemoteStatResponseDto(
    val v: Int,
    val grantId: String,
    val path: List<String> = emptyList(),
    val entry: RemoteEntryDto,
)

@Serializable
data class RemoteMkdirRequestDto(
    val v: Int = 1,
    val grantId: String,
    val path: List<String>,
    val idempotencyKey: String? = null,
)

@Serializable
data class RemoteRenameRequestDto(
    val v: Int = 1,
    val grantId: String,
    val path: List<String>,
    val newName: String,
    val expectedModifiedAtEpochMs: Long? = null,
    val idempotencyKey: String? = null,
)

@Serializable
data class RemoteDeleteRequestDto(
    val v: Int = 1,
    val grantId: String,
    val path: List<String>,
    val expectedModifiedAtEpochMs: Long? = null,
    val idempotencyKey: String? = null,
)

@Serializable
data class RemoteMutationResponseDto(
    val v: Int,
    val grantId: String,
    val path: List<String> = emptyList(),
    val ok: Boolean = true,
    val newName: String? = null,
)

@Serializable
data class RemoteMkdirResponseDto(
    val v: Int,
    val grantId: String,
    val path: List<String> = emptyList(),
    val created: Boolean = true,
)

@Serializable
data class AndroidGrantsSyncRequestDto(
    val v: Int = 1,
    val grants: List<RemoteGrantDto>,
)

@Serializable
data class AndroidRemoteCommandDto(
    val requestId: String,
    val op: String,
    val grantId: String,
    val path: List<String> = emptyList(),
    val query: String? = null,
    val cursor: String? = null,
    val limit: Int? = null,
    val maxSize: Int? = null,
    val overwrite: String? = null,
    val newName: String? = null,
    val expectedModifiedAtEpochMs: Long? = null,
    val idempotencyKey: String? = null,
    val expiresAtEpochMs: Long? = null,
    val expectedSizeBytes: Long? = null,
    val expectedSha256: String? = null,
)

@Serializable
data class AndroidRemoteRequestsResponseDto(
    val v: Int,
    val requests: List<AndroidRemoteCommandDto> = emptyList(),
)

@Serializable
data class AndroidRemoteCommandResponseDto(
    val v: Int = 1,
    val requestId: String,
    val ok: Boolean,
    val errorCode: String? = null,
    val errorMessage: String? = null,
    val grants: List<RemoteGrantDto>? = null,
    val entries: List<RemoteEntryDto>? = null,
    val nextCursor: String? = null,
    val truncated: Boolean? = null,
    val entry: RemoteEntryDto? = null,
    val created: Boolean? = null,
)
