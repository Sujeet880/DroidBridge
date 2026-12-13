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
