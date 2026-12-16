package com.droidbridge.android.ui.screens

import android.net.Uri
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.TextSnippet
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.data.IncomingWifiOffer
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.ui.HomeUiState
import com.droidbridge.android.ui.components.ActionTile
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.HistoryRow
import com.droidbridge.android.ui.components.LiquidGlassSurface
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.components.SectionHeader
import com.droidbridge.android.ui.components.TransferProgressCard
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme

@Composable
fun HomeScreen(
    uiState: HomeUiState,
    onAddDevice: () -> Unit,
    onChangeDevice: () -> Unit,
    onReconnectDevice: (String) -> Unit,
    onCancelTransfer: (String) -> Unit,
    onDismissTransfer: (String) -> Unit,
    onSendFiles: () -> Unit = {},
    onBrowseMac: () -> Unit = {},
    onSharePhoneStorage: () -> Unit = {},
    onOpenTextBridge: () -> Unit = {},
    onOpenHistory: () -> Unit = {},
    onSafFolderSelected: (Uri) -> Unit = {},
    onAcceptOffer: (IncomingWifiOffer, ReceivingDestinationMode) -> Unit = { _, _ -> },
    onRejectOffer: (IncomingWifiOffer) -> Unit = {},
    onDismissOfferError: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = DroidBridgeSpacing.standard, end = DroidBridgeSpacing.standard, top = 12.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item {
            val selectedDevice = uiState.selectedDevice
            if (selectedDevice != null) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    DeviceCard(
                        device = selectedDevice,
                        isSelected = true,
                        onClick = onChangeDevice,
                        trailingContent = {
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                                contentDescription = "Switch Mac",
                                tint = colors.secondaryText,
                            )
                        },
                    )

                    if (selectedDevice.connectionState != DeviceConnectionState.CONNECTED) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                        ) {
                            val isConnecting = selectedDevice.connectionState == DeviceConnectionState.CONNECTING
                            PrimaryActionButton(
                                label = if (isConnecting) "Reconnecting…" else "Reconnect",
                                icon = Icons.Outlined.Refresh,
                                enabled = !isConnecting,
                                onClick = { onReconnectDevice(selectedDevice.id) },
                                modifier = Modifier.weight(1f),
                            )
                            SecondaryActionButton(
                                label = "Devices",
                                onClick = onChangeDevice,
                                modifier = Modifier.weight(1f),
                            )
                        }
                    } else {
                        SendFilesHeroCard(onClick = onSendFiles)

                        ActionTile(
                            title = "Text Bridge",
                            subtitle = "Send and receive text with your Mac",
                            icon = Icons.AutoMirrored.Outlined.TextSnippet,
                            iconTint = colors.primaryAccent,
                            onClick = onOpenTextBridge,
                            modifier = Modifier.fillMaxWidth(),
                        )

                        SectionHeader(title = "File Access")
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(IntrinsicSize.Max),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            FileAccessTile(
                                title = "Browse Mac",
                                subtitle = "Access shared Mac folders",
                                icon = Icons.Outlined.Folder,
                                iconTint = colors.mutedGold,
                                onClick = onBrowseMac,
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxHeight(),
                            )
                            FileAccessTile(
                                title = "Share Phone Folders",
                                subtitle = "Let your Mac browse folders",
                                icon = Icons.Outlined.FolderShared,
                                iconTint = colors.primaryAccent,
                                onClick = onSharePhoneStorage,
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxHeight(),
                            )
                        }
                    }
                }
            } else {
                LiquidGlassSurface(
                    cornerRadius = 22.dp,
                    accentGlow = true,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Box(modifier = Modifier.padding(DroidBridgeSpacing.standard)) {
                        EmptyStateView(
                            icon = Icons.Outlined.LaptopMac,
                            title = "No Paired Mac",
                            description = "Pair your MacBook over local Wi-Fi to get started.",
                            actionLabel = "Add Device",
                            onAction = onAddDevice,
                        )
                    }
                }
            }
        }

        if (uiState.unpairedDiscovered.isNotEmpty()) {
            items(uiState.unpairedDiscovered, key = { it.macId }) { ep ->
                LiquidGlassSurface(
                    onClick = onAddDevice,
                    cornerRadius = 18.dp,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(42.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.elevatedSurface),
                            contentAlignment = Alignment.Center,
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.LaptopMac,
                                contentDescription = null,
                                tint = colors.secondaryText,
                            )
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = ep.displayName,
                                style = MaterialTheme.typography.titleMedium,
                                color = colors.primaryText,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "Available nearby",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.mutedGold,
                            )
                        }
                        Icon(
                            imageVector = Icons.Outlined.QrCodeScanner,
                            contentDescription = "Pair Mac",
                            tint = colors.primaryAccent,
                        )
                    }
                }
            }
        }

        if (uiState.activeTransfers.isNotEmpty()) {
            item { SectionHeader(title = "Active Transfers") }
            items(uiState.activeTransfers, key = { it.id }) { transfer ->
                TransferProgressCard(
                    transfer = transfer,
                    onCancel = { onCancelTransfer(transfer.id) },
                    onDismiss = { onDismissTransfer(transfer.id) },
                )
            }
        }

        if (uiState.recentTransfers.isNotEmpty()) {
            item {
                SectionHeader(
                    title = "Recent Activity",
                    actionLabel = "See All",
                    onAction = onOpenHistory,
                )
            }
            item {
                LiquidGlassSurface(
                    cornerRadius = 20.dp,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(modifier = Modifier.fillMaxWidth()) {
                        uiState.recentTransfers.forEachIndexed { index, record ->
                            if (index > 0) {
                                HorizontalDivider(
                                    color = colors.border.copy(alpha = 0.55f),
                                    modifier = Modifier.padding(horizontal = 14.dp),
                                )
                            }
                            HistoryRow(
                                record = record,
                                onOpenFile = null,
                                onClick = onOpenHistory,
                                embedded = true,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SendFilesHeroCard(
    onClick: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    LiquidGlassSurface(
        onClick = onClick,
        cornerRadius = 22.dp,
        accentGlow = true,
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 112.dp),
    ) {
        Box(modifier = Modifier.fillMaxWidth()) {
            Canvas(
                modifier = Modifier
                    .matchParentSize(),
            ) {
                val w = size.width
                val h = size.height
                drawCircle(
                    brush = Brush.radialGradient(
                        colors = listOf(
                            colors.strongAccent.copy(alpha = 0.24f),
                            Color.Transparent,
                        ),
                        center = Offset(w * 0.85f, h * 0.65f),
                        radius = w * 0.45f,
                    ),
                    center = Offset(w * 0.85f, h * 0.65f),
                    radius = w * 0.45f,
                )
                val wave = Path().apply {
                    moveTo(w * 0.15f, h * 0.92f)
                    cubicTo(w * 0.45f, h * 0.72f, w * 0.70f, h * 0.98f, w * 0.98f, h * 0.62f)
                }
                drawPath(
                    path = wave,
                    color = colors.primaryAccent.copy(alpha = 0.22f),
                    style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round),
                )
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 18.dp, vertical = 20.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = "Send Files",
                        style = MaterialTheme.typography.titleLarge,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.primaryText,
                    )
                    Text(
                        text = "Photos, videos, documents and more to your Mac",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                }
                Box(
                    modifier = Modifier
                        .size(52.dp)
                        .clip(CircleShape)
                        .background(
                            Brush.linearGradient(
                                listOf(colors.primaryAccent, colors.strongAccent),
                            ),
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.Send,
                        contentDescription = "Send Files",
                        tint = colors.onPrimary,
                        modifier = Modifier.size(22.dp),
                    )
                }
            }
        }
    }
}

@Composable
internal fun FileAccessTile(
    title: String,
    subtitle: String,
    icon: androidx.compose.ui.graphics.vector.ImageVector,
    iconTint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    LiquidGlassSurface(
        onClick = onClick,
        cornerRadius = 20.dp,
        modifier = modifier.heightIn(min = 124.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(38.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.elevatedSurface),
                contentAlignment = Alignment.Center,
            ) {
                Icon(
                    imageVector = icon,
                    contentDescription = null,
                    tint = iconTint,
                    modifier = Modifier.size(20.dp),
                )
            }
            Text(
                text = title,
                style = MaterialTheme.typography.titleSmall,
                fontWeight = FontWeight.SemiBold,
                color = colors.primaryText,
                minLines = 2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                style = MaterialTheme.typography.bodySmall,
                color = colors.secondaryText,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
