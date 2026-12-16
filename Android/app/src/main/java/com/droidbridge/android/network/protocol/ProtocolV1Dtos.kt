package com.droidbridge.android.network.protocol

import kotlinx.serialization.Serializable

/**
 * Wire DTOs for DroidBridge Wi-Fi Protocol v1.0.
 * Strictly separated from Android UI/domain models.
 * Secret-bearing DTOs redact sensitive fields in toString().
 */

@Serializable
data class QrPairingPayload(
    val v: Int,
    val macId: String,
    val name: String,
    val host: String,
    val port: Int,
    val spki: String,
    val invite: String,
) {
    override fun toString(): String =
        "QrPairingPayload(v=$v, macId=$macId, name=$name, host=$host, port=$port, spki=$spki, invite=[REDACTED])"
}

@Serializable
data class PairRequestDto(
    val v: Int,
    val invite: String,
    val phoneId: String,
    val name: String,
) {
    override fun toString(): String =
        "PairRequestDto(v=$v, invite=[REDACTED], phoneId=$phoneId, name=$name)"
}

@Serializable
data class PairResponseDto(
    val v: Int,
    val macId: String,
    val phoneId: String,
    val pairId: String,
    val token: String,
) {
    override fun toString(): String =
        "PairResponseDto(v=$v, macId=$macId, phoneId=$phoneId, pairId=$pairId, token=[REDACTED])"
}

@Serializable
data class InfoResponseDto(
    val v: Int,
    val macId: String,
    val name: String,
    val pairId: String,
    val capabilities: List<String> = emptyList(),
)

@Serializable
data class ErrorBodyDto(
    val code: String,
    val message: String,
)

@Serializable
data class ErrorEnvelopeDto(
    val v: Int,
    val error: ErrorBodyDto,
)

@Serializable
data class TransferFileDto(
    val fileId: String,
    val path: List<String>,
    val sizeBytes: Long,
    val sha256: String,
)

@Serializable
data class TransferManifestDto(
    val v: Int,
    val transferId: String,
    val direction: String,
    val files: List<TransferFileDto>,
)

@Serializable
data class TransferStateResponseDto(
    val v: Int,
    val transferId: String,
    val state: String,
)

@Serializable
data class TransferStatusDto(
    val v: Int,
    val manifest: TransferManifestDto,
    val state: String,
    val verifiedFileIds: List<String> = emptyList(),
)

@Serializable
data class OffersResponseDto(
    val v: Int,
    val offers: List<TransferStatusDto> = emptyList(),
)

@Serializable
data class TransferDecisionRequestDto(
    val v: Int,
    val accept: Boolean,
)

@Serializable
data class FileVerifiedResponseDto(
    val v: Int,
    val fileId: String,
    val verified: Boolean,
)

@Serializable
data class DownloadReceiptRequestDto(
    val v: Int,
    val sizeBytes: Long,
    val sha256: String,
)

@Serializable
data class TransferActionRequestDto(
    val v: Int,
)

@Serializable
data class TransferFailRequestDto(
    val v: Int,
    val code: String? = null,
    val message: String? = null,
)

@Serializable
data class BackgroundHeartbeatRequestDto(
    val v: Int = 1,
    val sessionId: String,
    val sequence: Long,
    val mode: String,
    val receivingEnabled: Boolean,
    val notificationsEnabled: Boolean,
)

@Serializable
data class BackgroundHeartbeatResponseDto(
    val v: Int,
    val sessionId: String,
    val acceptedSequence: Long,
    val leaseSeconds: Int,
    val heartbeatIntervalSeconds: Int,
    val pendingFileOffers: Int = 0,
    val pendingTextMessages: Int = 0,
)
