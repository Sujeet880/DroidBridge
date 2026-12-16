package com.droidbridge.android.ui.components

import android.content.ContentResolver
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.util.Size
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.CallMade
import androidx.compose.material.icons.automirrored.outlined.CallReceived
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.ArrowUpward
import androidx.compose.material.icons.outlined.Cancel
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material3.Button
import androidx.compose.material3.ButtonDefaults
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.produceState
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import com.droidbridge.android.model.HistoryDateGrouping
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.PeerAuthStatus
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.model.formatFileSize
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import com.droidbridge.android.ui.theme.TabularNumeralStyle

@Composable
fun ConnectionIndicator(
    state: DeviceConnectionState,
    statusLabel: String? = null,
    authStatus: PeerAuthStatus? = null,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val (dotColor, textColor, defaultLabel) = when (authStatus) {
        PeerAuthStatus.AUTHENTICATED -> Triple(colors.success, colors.success, "Connected")
        PeerAuthStatus.PAIRING -> Triple(colors.warning, colors.warning, "Connecting…")
        PeerAuthStatus.AUTH_REJECTED -> Triple(colors.error, colors.error, "Pairing required")
        PeerAuthStatus.CERT_MISMATCH -> Triple(colors.error, colors.error, "Verification failed")
        PeerAuthStatus.UNAVAILABLE -> Triple(colors.tertiaryText, colors.secondaryText, "Disconnected")
        PeerAuthStatus.TRUSTED_OFFLINE -> Triple(colors.tertiaryText, colors.secondaryText, "Disconnected")
        PeerAuthStatus.UNPAIRED_DISCOVERED -> Triple(colors.mutedGold, colors.mutedGold, "Available nearby")
        null -> when (state) {
            DeviceConnectionState.CONNECTED -> Triple(colors.success, colors.success, "Connected")
            DeviceConnectionState.CONNECTING -> Triple(colors.warning, colors.warning, "Connecting…")
            DeviceConnectionState.DISCONNECTED -> Triple(colors.tertiaryText, colors.secondaryText, "Disconnected")
        }
    }

    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            modifier = Modifier
                .size(8.dp)
                .clip(CircleShape)
                .background(dotColor),
        )
        Text(
            text = statusLabel?.takeIf { it.isNotBlank() } ?: defaultLabel,
            style = MaterialTheme.typography.labelMedium,
            color = textColor,
        )
    }
}

@Composable
fun DeviceCard(
    device: MacDevice,
    isSelected: Boolean,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
    trailingContent: (@Composable () -> Unit)? = null,
) {
    val colors = DroidBridgeTheme.colors
    val border = if (isSelected) {
        BorderStroke(1.5.dp, colors.primaryAccent)
    } else {
        BorderStroke(1.dp, colors.border)
    }

    val containerColor = if (isSelected) colors.selectedSurface else colors.surface

    val content: @Composable () -> Unit = {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(DroidBridgeSpacing.standard),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
        ) {
            Surface(
                shape = MaterialTheme.shapes.small,
                color = if (isSelected) colors.elevatedSurface else colors.navigationSurface,
                modifier = Modifier.size(44.dp),
            ) {
                Box(contentAlignment = Alignment.Center) {
                    Icon(
                        imageVector = Icons.Outlined.LaptopMac,
                        contentDescription = null,
                        tint = if (isSelected) colors.primaryAccent else colors.secondaryText,
                    )
                }
            }

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = device.name,
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.primaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                ConnectionIndicator(
                    state = device.connectionState,
                    statusLabel = device.lastSeenLabel,
                    authStatus = device.authStatus,
                )
            }

            if (trailingContent != null) {
                trailingContent()
            }
        }
    }

    LiquidGlassSurface(
        modifier = modifier.fillMaxWidth(),
        cornerRadius = 20.dp,
        selected = isSelected,
        accentGlow = isSelected,
        onClick = onClick,
    ) {
        content()
    }
}

@Composable
fun TransferProgressCard(
    transfer: ActiveTransfer,
    onCancel: () -> Unit,
    onDismiss: () -> Unit,
    onSendMore: (() -> Unit)? = null,
    onRetry: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(modifier = Modifier.padding(DroidBridgeSpacing.standard)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = transfer.fileName,
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.primaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )

                when (transfer.status) {
                    TransferStatus.PREPARING, TransferStatus.IN_PROGRESS -> {
                        TextButton(onClick = onCancel) {
                            Text("Cancel", color = colors.primaryAccent)
                        }
                    }
                    TransferStatus.CANCELLING -> {
                        TextButton(onClick = {}, enabled = false) {
                            Text("Cancelling…", color = colors.disabledText)
                        }
                    }
                    TransferStatus.COMPLETED -> {
                        Row {
                            if (transfer.direction == TransferDirection.SENT && onSendMore != null) {
                                TextButton(onClick = onSendMore) {
                                    Text("Send More", color = colors.primaryAccent)
                                }
                            }
                            TextButton(onClick = onDismiss) {
                                Text("Done", color = colors.primaryAccent)
                            }
                        }
                    }
                    TransferStatus.FAILED -> {
                        Row {
                            if (transfer.direction == TransferDirection.SENT && onRetry != null) {
                                TextButton(onClick = onRetry) {
                                    Text("Retry", color = colors.primaryAccent)
                                }
                            }
                            TextButton(onClick = onDismiss) {
                                Text("Dismiss", color = colors.secondaryText)
                            }
                        }
                    }
                    TransferStatus.CANCELLED -> {
                        TextButton(onClick = onDismiss) {
                            Text("Dismiss", color = colors.primaryAccent)
                        }
                    }
                }
            }

            val directionText = if (transfer.direction == TransferDirection.SENT) {
                "Sending to ${transfer.deviceName}"
            } else {
                "Receiving from ${transfer.deviceName}"
            }

            Text(
                text = directionText,
                style = MaterialTheme.typography.bodySmall,
                color = colors.secondaryText,
            )

            Spacer(modifier = Modifier.height(10.dp))

            val fraction = transfer.progressFraction
            val barColor = when (transfer.status) {
                TransferStatus.FAILED -> colors.error
                TransferStatus.COMPLETED -> colors.success
                else -> colors.primaryAccent
            }
            if (fraction != null) {
                LinearProgressIndicator(
                    progress = { fraction },
                    color = barColor,
                    trackColor = colors.progressTrack,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(6.dp)
                        .clip(RoundedCornerShape(3.dp)),
                )
            } else {
                LinearProgressIndicator(
                    color = barColor,
                    trackColor = colors.progressTrack,
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(6.dp)
                        .clip(RoundedCornerShape(3.dp)),
                )
            }

            Spacer(modifier = Modifier.height(DroidBridgeSpacing.related))

            val statusRightLabel = when (transfer.status) {
                TransferStatus.PREPARING -> transfer.speedLabel.ifBlank { "Preparing…" }
                TransferStatus.CANCELLING -> "Cancelling…"
                TransferStatus.COMPLETED -> "Completed"
                TransferStatus.CANCELLED -> "Cancelled"
                TransferStatus.FAILED -> "Failed"
                TransferStatus.IN_PROGRESS -> transfer.speedLabel
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = "${formatFileSize(transfer.transferredBytes)} / ${formatFileSize(transfer.totalBytes)}",
                    style = MaterialTheme.typography.labelSmall.merge(TabularNumeralStyle),
                    color = colors.secondaryText,
                )
                Text(
                    text = statusRightLabel,
                    style = MaterialTheme.typography.labelSmall.merge(TabularNumeralStyle),
                    color = when (transfer.status) {
                        TransferStatus.FAILED, TransferStatus.CANCELLED -> colors.error
                        TransferStatus.COMPLETED -> colors.success
                        else -> colors.secondaryText
                    },
                )
            }

            transfer.errorDetail?.takeIf { it.isNotBlank() }?.let { detail ->
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                Text(
                    text = detail,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.error,
                )
            }
        }
    }
}

@Composable
fun HistoryRow(
    record: TransferRecord,
    onOpenFile: (() -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    embedded: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val directionLabel = if (record.direction == TransferDirection.SENT) "Sent" else "Received"
    val fileTypeIcon = rememberFileTypeIcon(record.fileName)
    val formattedTimestamp = HistoryDateGrouping.format(record)
    val isImage = record.fileName.substringAfterLast('.', "").lowercase() in
        setOf("jpg", "jpeg", "png", "webp", "heic", "gif")
    val thumbnail by produceState<Bitmap?>(
        initialValue = null,
        record.destinationUri,
        record.status,
        isImage,
    ) {
        val uriString = record.destinationUri
        if (!isImage || record.status != TransferStatus.COMPLETED || uriString.isNullOrBlank()) {
            value = null
        } else {
            value = withContext(Dispatchers.IO) {
                runCatching {
                    val uri = Uri.parse(uriString)
                    if (!ContentResolver.SCHEME_CONTENT.equals(uri.scheme, ignoreCase = true)) {
                        return@runCatching null
                    }
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        context.contentResolver.loadThumbnail(uri, Size(84, 84), null)
                    } else {
                        val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
                        context.contentResolver.openInputStream(uri)?.use {
                            BitmapFactory.decodeStream(it, null, opts)
                        }
                    }
                }.getOrNull()
            }
        }
    }

    val (statusDotColor, statusLabel) = when (record.status) {
        TransferStatus.COMPLETED -> colors.success to "Completed"
        TransferStatus.FAILED -> colors.error to "Failed"
        TransferStatus.CANCELLED -> colors.tertiaryText to "Cancelled"
        TransferStatus.PREPARING -> colors.warning to "Preparing"
        TransferStatus.CANCELLING -> colors.warning to "Cancelling"
        TransferStatus.IN_PROGRESS -> colors.warning to "In progress"
    }
    val directionIcon = if (record.direction == TransferDirection.SENT) {
        Icons.AutoMirrored.Outlined.CallMade
    } else {
        Icons.AutoMirrored.Outlined.CallReceived
    }

    val rowContent: @Composable () -> Unit = {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .let { base ->
                    if (embedded && onClick != null) base.clickable(onClick = onClick) else base
                }
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Surface(
                shape = RoundedCornerShape(10.dp),
                color = colors.elevatedSurface,
                modifier = Modifier.size(38.dp),
            ) {
                val bmp = thumbnail
                if (bmp != null) {
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = record.fileName,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.size(38.dp),
                    )
                } else {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(
                            imageVector = fileTypeIcon,
                            contentDescription = directionLabel,
                            tint = colors.secondaryText,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }

            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = record.fileName,
                    style = MaterialTheme.typography.bodyMedium,
                    fontWeight = FontWeight.Medium,
                    color = colors.primaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Spacer(modifier = Modifier.height(2.dp))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Icon(
                        imageVector = directionIcon,
                        contentDescription = directionLabel,
                        tint = if (record.direction == TransferDirection.SENT) colors.primaryAccent else colors.mutedGold,
                        modifier = Modifier.size(13.dp),
                    )
                    Text(
                        text = "${formatFileSize(record.sizeBytes)} • ${record.deviceName}",
                        style = MaterialTheme.typography.bodySmall.merge(TabularNumeralStyle),
                        color = colors.secondaryText,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Column(horizontalAlignment = Alignment.End) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (formattedTimestamp.timeLabel.isNotBlank()) {
                        Text(
                            text = formattedTimestamp.timeLabel,
                            style = MaterialTheme.typography.labelSmall.merge(TabularNumeralStyle),
                            color = colors.tertiaryText,
                            maxLines = 1,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(8.dp)
                            .clip(CircleShape)
                            .background(statusDotColor)
                            .semantics { contentDescription = statusLabel },
                    )
                }
                if (onOpenFile != null && record.status == TransferStatus.COMPLETED) {
                    TextButton(
                        onClick = onOpenFile,
                        contentPadding = androidx.compose.foundation.layout.PaddingValues(horizontal = 6.dp, vertical = 0.dp),
                        modifier = Modifier.heightIn(min = 28.dp),
                    ) {
                        Text("Open", color = colors.primaryAccent, style = MaterialTheme.typography.labelMedium)
                    }
                }
            }
        }
    }

    if (embedded) {
        Box(modifier = modifier.fillMaxWidth()) {
            rowContent()
        }
    } else if (onClick != null) {
        LiquidGlassSurface(
            onClick = onClick,
            modifier = modifier.fillMaxWidth(),
            cornerRadius = 18.dp,
        ) {
            rowContent()
        }
    } else {
        LiquidGlassSurface(
            modifier = modifier.fillMaxWidth(),
            cornerRadius = 18.dp,
        ) {
            rowContent()
        }
    }
}

private fun rememberFileTypeIcon(fileName: String): ImageVector {
    val ext = fileName.substringAfterLast('.', "").lowercase()
    return when (ext) {
        "jpg", "jpeg", "png", "gif", "webp", "heic", "svg" -> Icons.Outlined.Image
        "mp4", "mov", "mkv", "webm", "avi" -> Icons.Outlined.Movie
        "mp3", "wav", "flac", "aac", "m4a", "ogg" -> Icons.Outlined.MusicNote
        "pdf", "txt", "md", "doc", "docx", "csv", "json" -> Icons.Outlined.Description
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }
}

@Composable
fun EmptyStateView(
    icon: ImageVector,
    title: String,
    description: String,
    modifier: Modifier = Modifier,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val colors = DroidBridgeTheme.colors
    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = DroidBridgeSpacing.section, vertical = 28.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
        ) {
            Icon(
                imageVector = icon,
                contentDescription = null,
                tint = colors.secondaryText,
                modifier = Modifier.size(36.dp),
            )
            Spacer(modifier = Modifier.height(DroidBridgeSpacing.component))
            Text(
                text = title,
                style = MaterialTheme.typography.titleMedium,
                color = colors.primaryText,
                textAlign = TextAlign.Center,
            )
            Spacer(modifier = Modifier.height(6.dp))
            Text(
                text = description,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.secondaryText,
                textAlign = TextAlign.Center,
            )
            if (actionLabel != null && onAction != null) {
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.standard))
                PrimaryActionButton(
                    label = actionLabel,
                    onClick = onAction,
                )
            }
        }
    }
}

@Composable
fun PrimaryActionButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
) {
    SageCapsuleButton(
        label = label,
        onClick = onClick,
        modifier = modifier,
        enabled = enabled,
        icon = icon,
    )
}

@Composable
fun SecondaryActionButton(
    label: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    icon: ImageVector? = null,
) {
    val colors = DroidBridgeTheme.colors
    OutlinedButton(
        onClick = onClick,
        enabled = enabled,
        modifier = modifier.heightIn(min = 50.dp),
        shape = RoundedCornerShape(50),
        border = BorderStroke(1.dp, if (enabled) colors.border else colors.disabledSurface),
        colors = ButtonDefaults.outlinedButtonColors(
            containerColor = colors.elevatedSurface.copy(alpha = 0.55f),
            contentColor = colors.primaryText,
            disabledContentColor = colors.disabledText,
        ),
    ) {
        if (icon != null) {
            Icon(imageVector = icon, contentDescription = null, modifier = Modifier.size(18.dp))
            Spacer(modifier = Modifier.width(DroidBridgeSpacing.related))
        }
        Text(text = label, maxLines = 1, overflow = TextOverflow.Ellipsis)
    }
}

@Composable
fun SectionHeader(
    title: String,
    modifier: Modifier = Modifier,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val colors = DroidBridgeTheme.colors
    Row(
        modifier = modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.SpaceBetween,
        verticalAlignment = Alignment.CenterVertically,
    ) {
        Text(
            text = title,
            style = MaterialTheme.typography.titleSmall,
            fontWeight = FontWeight.SemiBold,
            color = colors.secondaryText,
        )
        if (actionLabel != null && onAction != null) {
            TextButton(onClick = onAction) {
                Text(text = actionLabel, color = colors.primaryAccent)
            }
        }
    }
}

@Composable
fun StatusPill(
    label: String,
    containerColor: androidx.compose.ui.graphics.Color,
    contentColor: androidx.compose.ui.graphics.Color,
    modifier: Modifier = Modifier,
) {
    Surface(
        modifier = modifier,
        shape = RoundedCornerShape(999.dp),
        color = containerColor,
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelSmall,
            color = contentColor,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 4.dp),
        )
    }
}

@Composable
fun ActionTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    iconTint: androidx.compose.ui.graphics.Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    badgeText: String? = null,
) {
    val colors = DroidBridgeTheme.colors
    LiquidGlassSurface(
        modifier = modifier.heightIn(min = 64.dp),
        cornerRadius = 20.dp,
        onClick = onClick,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.elevatedSurface),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = iconTint,
                    modifier = Modifier.size(22.dp),
                )
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.primaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = subtitle,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (badgeText != null) {
                StatusPill(
                    label = badgeText,
                    containerColor = colors.selectedSurface,
                    contentColor = colors.primaryAccent,
                )
            }
        }
    }
}
