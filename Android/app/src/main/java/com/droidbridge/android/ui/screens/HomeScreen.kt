package com.droidbridge.android.ui.screens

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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.SwapHoriz
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.droidbridge.android.ui.HomeUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.components.TransferProgressCard

@Composable
fun HomeScreen(
    uiState: HomeUiState,
    onChangeDevice: () -> Unit,
    onSendFiles: () -> Unit,
    onBrowseMac: () -> Unit,
    onCancelTransfer: () -> Unit,
    onDismissTransfer: () -> Unit,
    onRestoreSampleTransfer: () -> Unit,
    modifier: Modifier = Modifier,
) {
    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(20.dp),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Selected MacBook",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    TextButton(onClick = onChangeDevice) {
                        Text("Change Device")
                    }
                }

                val selectedDevice = uiState.selectedDevice
                if (selectedDevice != null) {
                    DeviceCard(
                        device = selectedDevice,
                        isSelected = true,
                    )
                } else {
                    EmptyStateView(
                        icon = Icons.Outlined.LaptopMac,
                        title = "No MacBook Selected",
                        description = "Choose a trusted MacBook from My Devices to prepare transfers.",
                        actionLabel = "Select Device",
                        onAction = onChangeDevice,
                    )
                }
            }
        }

        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Text(
                    text = "Quick Actions",
                    style = MaterialTheme.typography.titleMedium,
                    fontWeight = FontWeight.SemiBold,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    PrimaryActionButton(
                        label = "Send Files",
                        icon = Icons.Outlined.UploadFile,
                        onClick = onSendFiles,
                        modifier = Modifier.weight(1f),
                    )
                    SecondaryActionButton(
                        label = "Browse Mac",
                        icon = Icons.Outlined.FolderOpen,
                        onClick = onBrowseMac,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }

        item {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Active Transfer",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    if (uiState.activeTransfer == null) {
                        TextButton(onClick = onRestoreSampleTransfer) {
                            Text("Show Mock Transfer")
                        }
                    }
                }

                val activeTransfer = uiState.activeTransfer
                if (activeTransfer != null) {
                    TransferProgressCard(
                        transfer = activeTransfer,
                        onCancel = onCancelTransfer,
                        onDismiss = onDismissTransfer,
                    )
                } else {
                    EmptyStateView(
                        icon = Icons.Outlined.SwapHoriz,
                        title = "No Active Transfers",
                        description = "Phase 1 foundation uses simulated transfer states. Live Wi-Fi transfers arrive in Phase 2.",
                    )
                }
            }
            Spacer(modifier = Modifier.height(8.dp))
        }
    }
}
