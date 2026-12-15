package com.droidbridge.android.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.ui.HomeUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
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
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.section),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Selected Mac",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    if (uiState.selectedDevice != null) {
                        TextButton(onClick = onChangeDevice) {
                            Text("Change", color = colors.primaryAccent)
                        }
                    }
                }

                val selectedDevice = uiState.selectedDevice
                if (selectedDevice != null) {
                    DeviceCard(
                        device = selectedDevice,
                        isSelected = true,
                    )

                    if (selectedDevice.connectionState != DeviceConnectionState.CONNECTED) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                        ) {
                            PrimaryActionButton(
                                label = "Reconnect",
                                icon = Icons.Outlined.Refresh,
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
                        Card(
                            modifier = Modifier.fillMaxWidth(),
                            shape = MaterialTheme.shapes.large,
                            colors = CardDefaults.cardColors(containerColor = colors.surface),
                            border = BorderStroke(1.dp, colors.border),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(DroidBridgeSpacing.standard),
                                horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                androidx.compose.material3.Icon(
                                    imageVector = Icons.Outlined.SwapHoriz,
                                    contentDescription = null,
                                    tint = colors.primaryAccent,
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = "Ready on local Wi-Fi",
                                        style = MaterialTheme.typography.titleSmall,
                                        color = colors.primaryText,
                                    )
                                    Text(
                                        text = "Your Mac is paired and verified. File transfers will be enabled once transfer support is added.",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.secondaryText,
                                    )
                                }
                            }
                        }
                    }
                } else {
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

        if (uiState.unpairedDiscovered.isNotEmpty()) {
            items(uiState.unpairedDiscovered, key = { it.macId }) { ep ->
                Card(
                    onClick = onAddDevice,
                    modifier = Modifier.fillMaxWidth(),
                    shape = MaterialTheme.shapes.large,
                    colors = CardDefaults.cardColors(containerColor = colors.surface),
                    border = BorderStroke(1.dp, colors.border),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(DroidBridgeSpacing.standard),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                    ) {
                        Surface(
                            shape = MaterialTheme.shapes.small,
                            color = colors.navigationSurface,
                            modifier = Modifier.size(44.dp),
                        ) {
                            Box(contentAlignment = Alignment.Center) {
                                Icon(
                                    imageVector = Icons.Outlined.LaptopMac,
                                    contentDescription = null,
                                    tint = colors.secondaryText,
                                )
                            }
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
                    }
                }
            }
        }

        if (uiState.activeTransfers.isNotEmpty()) {
            item {
                Text(
                    text = if (uiState.activeTransfers.size > 1) {
                        "Active Transfers (${uiState.activeTransfers.size})"
                    } else {
                        "Active Transfer"
                    },
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.primaryText,
                )
            }
            items(uiState.activeTransfers, key = { it.id }) { transfer ->
                TransferProgressCard(
                    transfer = transfer,
                    onCancel = { onCancelTransfer(transfer.id) },
                    onDismiss = { onDismissTransfer(transfer.id) },
                )
            }
        } else if (uiState.selectedDevice != null) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component)) {
                    Text(
                        text = "Transfers",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    EmptyStateView(
                        icon = Icons.Outlined.QrCodeScanner,
                        title = "No Active Transfers",
                        description = "Active file transfers will appear here.",
                    )
                }
            }
        }

        item {
            Spacer(modifier = Modifier.height(DroidBridgeSpacing.related))
        }
    }
}
