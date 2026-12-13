package com.droidbridge.android.model

import android.net.Uri
import java.util.Locale

/**
 * UI-only models for Phase 1 Android Foundation.
 * Kept strictly separate from any future cross-platform protocol schemas.
 */

enum class DeviceConnectionState {
    CONNECTED,
    CONNECTING,
    DISCONNECTED,
}

data class MacDevice(
    val id: String,
    val name: String,
    val modelLabel: String,
    val osVersion: String,
    val connectionState: DeviceConnectionState,
    val lastSeenLabel: String,
    val isSimulated: Boolean = true,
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
    val deviceName: String,
    val totalBytes: Long,
    val transferredBytes: Long,
    val speedLabel: String,
    val status: TransferStatus,
    val isSimulated: Boolean = true,
) {
    val progressFraction: Float
        get() = if (totalBytes <= 0L) 0f else (transferredBytes.toFloat() / totalBytes.toFloat()).coerceIn(0f, 1f)
}

enum class TransferDirection {
    SENT,
    RECEIVED,
}

enum class TransferStatus {
    IN_PROGRESS,
    COMPLETED,
    FAILED,
    CANCELLED,
}

data class TransferRecord(
    val id: String,
    val fileName: String,
    val sizeBytes: Long,
    val deviceName: String,
    val direction: TransferDirection,
    val status: TransferStatus,
    val timestampLabel: String,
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
