package com.droidbridge.android.ui.screens

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.RemoteFolderPlaceholder
import com.droidbridge.android.ui.BrowseMacUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.SimulatedBadge

@Composable
fun BrowseMacScreen(
    uiState: BrowseMacUiState,
    onChangeDevice: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        val device = uiState.selectedDevice
        if (device == null) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.LaptopMac,
                    title = "No MacBook Selected",
                    description = "Select a trusted MacBook in My Devices to view authorized folder placeholders.",
                    actionLabel = "Go to My Devices",
                    onAction = onChangeDevice,
                )
            }
        } else {
            item {
                DeviceCard(
                    device = device,
                    isSelected = true,
                )
            }

            if (device.connectionState != DeviceConnectionState.CONNECTED) {
                item {
                    EmptyStateView(
                        icon = Icons.Outlined.CloudOff,
                        title = "MacBook Unavailable",
                        description = "${device.name} is currently ${device.connectionState.name.lowercase()}. " +
                            "Remote folder browsing requires an active connection in Phase 3.",
                        actionLabel = "Manage Devices",
                        onAction = onChangeDevice,
                    )
                }
            } else {
                item {
                    Column {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = "Authorized Folders",
                                style = MaterialTheme.typography.titleMedium,
                                fontWeight = FontWeight.SemiBold,
                            )
                            SimulatedBadge(label = "Phase 3 Placeholder")
                        }
                        Spacer(modifier = Modifier.height(4.dp))
                        Text(
                            text = "No real remote filesystem access is active in Phase 1.",
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    }
                }

                items(uiState.folders, key = { it.id }) { folder ->
                    RemoteFolderRow(folder = folder)
                }
            }
        }
    }
}

@Composable
private fun RemoteFolderRow(folder: RemoteFolderPlaceholder) {
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        colors = CardDefaults.cardColors(containerColor = MaterialTheme.colorScheme.surface),
        border = BorderStroke(1.dp, MaterialTheme.colorScheme.outline.copy(alpha = 0.4f)),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Icon(
                imageVector = Icons.Outlined.Folder,
                contentDescription = null,
                tint = MaterialTheme.colorScheme.primary,
            )
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = folder.name,
                    style = MaterialTheme.typography.bodyLarge,
                    fontWeight = FontWeight.Medium,
                )
                Text(
                    text = "${folder.permissionLabel} • ${folder.itemCountLabel}",
                    style = MaterialTheme.typography.bodySmall,
                    color = MaterialTheme.colorScheme.onSurfaceVariant,
                )
            }
        }
    }
}
