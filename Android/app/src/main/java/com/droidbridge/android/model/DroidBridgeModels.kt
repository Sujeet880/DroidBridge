package com.droidbridge.android.model

import android.net.Uri
import java.util.Locale

/**
 * UI and Android-domain models.
 * Kept strictly separate from any future cross-platform wire protocol schemas.
 */

enum class DeviceConnectionState {
    CONNECTED,
    CONNECTING,
    DISCONNECTED,
}

enum class DeviceTrustState {
    TRUSTED,
    UNTRUSTED,
    REVOKED,
}

enum class PeerAuthStatus {
    UNPAIRED_DISCOVERED,
    PAIRING,
    TRUSTED_OFFLINE,
    AUTHENTICATED,
    AUTH_REJECTED,
    CERT_MISMATCH,
    UNAVAILABLE,
}

data class DeviceDiscoveryInfo(
    val isDiscovered: Boolean = false,
    val endpointSummary: String? = null,
)

data class MacDevice(
    val id: String,
    val name: String,
    val modelLabel: String,
    val osVersion: String,
    val connectionState: DeviceConnectionState,
    val lastSeenLabel: String,
    val trustState: DeviceTrustState = DeviceTrustState.TRUSTED,
    val authStatus: PeerAuthStatus? = null,
    val discoveryInfo: DeviceDiscoveryInfo? = null,
    val isSimulated: Boolean = true,
    val supportsRemoteFs: Boolean = false,
    val supportsTextBridge: Boolean = false,
    val supportsBackgroundV1: Boolean = false,
)

data class PickedFileItem(
    val uri: Uri,
    val displayName: String,
    val sizeBytes: Long?,
    val mimeType: String?,
)

data class ActiveTransfer(
    val id: String,
    val fileName: String,
    val deviceId: String,
    val deviceName: String,
    val direction: TransferDirection = TransferDirection.SENT,
    val totalBytes: Long?,
    val transferredBytes: Long,
    val speedLabel: String,
    val status: TransferStatus,
    val errorDetail: String? = null,
    val isSimulated: Boolean = true,
) {
    /**
     * Returns null when totalBytes is unknown or preparing so the UI can show indeterminate progress.
     * Handles zero-byte files safely without division by zero.
     */
    val progressFraction: Float?
        get() = when {
            status == TransferStatus.PREPARING -> null
            totalBytes == null || totalBytes < 0L -> null
            totalBytes == 0L -> if (status == TransferStatus.COMPLETED) 1f else 0f
            else -> (transferredBytes.toDouble() / totalBytes.toDouble()).toFloat().coerceIn(0f, 1f)
        }
}

enum class TransferDirection {
    SENT,
    RECEIVED,
}

enum class TransferStatus {
    PREPARING,
    IN_PROGRESS,
    CANCELLING,
    COMPLETED,
    FAILED,
    CANCELLED,
}

data class TransferRecord(
    val id: String,
    val fileName: String,
    val sizeBytes: Long?,
    val deviceId: String,
    val deviceName: String,
    val direction: TransferDirection,
    val status: TransferStatus,
    val timestampLabel: String,
    val timestampEpochMs: Long? = null,
    val destinationUri: String? = null,
    val errorDetail: String? = null,
    val isSimulated: Boolean = true,
)

data class RemoteFolderPlaceholder(
    val id: String,
    val name: String,
    val itemCountLabel: String,
    val permissionLabel: String,
    val isSimulated: Boolean = true,
)

enum class ThemeMode(val label: String) {
    SYSTEM("System default"),
    LIGHT("Light"),
    DARK("Dark"),
}

fun formatFileSize(bytes: Long?): String {
    if (bytes == null || bytes < 0L) return "Unknown size"
    if (bytes < 1024L) return "$bytes B"
    val kb = bytes / 1024.0
    if (kb < 1024.0) return String.format(Locale.US, "%.1f KB", kb)
    val mb = kb / 1024.0
    if (mb < 1024.0) return String.format(Locale.US, "%.1f MB", mb)
    val gb = mb / 1024.0
    return String.format(Locale.US, "%.2f GB", gb)
}
