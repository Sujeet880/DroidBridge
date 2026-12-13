package com.droidbridge.android.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.droidbridge.android.ui.DevicesUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton

@Composable
fun DevicesScreen(
    uiState: DevicesUiState,
    onSelectDevice: (String) -> Unit,
    onCycleConnectionState: (String) -> Unit,
    onClearDevices: () -> Unit,
    onRestoreSampleDevices: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var showAddDeviceDialog by remember { mutableStateOf(false) }

    if (showAddDeviceDialog) {
        AlertDialog(
            onDismissRequest = { showAddDeviceDialog = false },
            icon = {
                androidx.compose.material3.Icon(
                    imageVector = Icons.Outlined.QrCodeScanner,
                    contentDescription = null,
                )
            },
            title = { Text("QR Pairing Coming in Phase 2") },
            text = {
                Text(
                    "Trusted-device QR pairing and local network discovery require the approved Phase 2 protocol. " +
                        "In Phase 1, you can select and test simulated MacBook states here.",
                )
            },
            confirmButton = {
                TextButton(onClick = { showAddDeviceDialog = false }) {
                    Text("OK")
                }
            },
        )
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "Trusted MacBooks",
                        style = MaterialTheme.typography.titleMedium,
                        fontWeight = FontWeight.SemiBold,
                    )
                    Text(
                        text = if (uiState.isDemoModeEnabled) {
                            "Tap a device to select it. Tap Status to cycle simulated states."
                        } else {
                            "Tap a trusted MacBook to select it."
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = MaterialTheme.colorScheme.onSurfaceVariant,
                    )
                }
                if (uiState.isDemoModeEnabled && uiState.devices.isNotEmpty()) {
                    TextButton(onClick = onClearDevices) {
                        Text("Clear")
                    }
                }
            }
        }

        if (uiState.devices.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.LaptopMac,
                    title = "No Trusted MacBooks",
                    description = if (uiState.isDemoModeEnabled) {
                        "Pair a MacBook via QR code in Phase 2, or restore the sample simulated devices for testing."
                    } else {
                        "Pair a MacBook via QR code in Phase 2 to start transferring files."
                    },
                    actionLabel = if (uiState.isDemoModeEnabled) "Restore Sample Devices" else null,
                    onAction = if (uiState.isDemoModeEnabled) onRestoreSampleDevices else null,
                )
            }
        } else {
            items(uiState.devices, key = { it.id }) { device ->
                DeviceCard(
                    device = device,
                    isSelected = device.id == uiState.selectedDeviceId,
                    onClick = { onSelectDevice(device.id) },
                    trailingContent = if (uiState.isDemoModeEnabled) {
                        {
                            TextButton(onClick = { onCycleConnectionState(device.id) }) {
                                Text("Status")
                            }
                        }
                    } else {
                        null
                    },
                )
            }
        }

        item {
            Spacer(modifier = Modifier.height(4.dp))
            PrimaryActionButton(
                label = "Add Device (QR Pairing Placeholder)",
                icon = Icons.Outlined.QrCodeScanner,
                onClick = { showAddDeviceDialog = true },
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
