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
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.ui.DevicesUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton

@Composable
fun DevicesScreen(
    uiState: DevicesUiState,
    onStartDiscovery: () -> Unit,
    onStopDiscovery: () -> Unit,
    onOpenQrPairing: () -> Unit,
    onSelectDevice: (String) -> Unit,
    onVerifyDevice: (String, String?, Int?) -> Unit,
    onUnpairDevice: (String) -> Unit,
    onDismissStatusMessage: () -> Unit,
    onCycleConnectionState: (String) -> Unit,
    onClearDevices: () -> Unit,
    onRestoreSampleDevices: () -> Unit,
    modifier: Modifier = Modifier,
) {
    DisposableEffect(Unit) {
        onStartDiscovery()
        onDispose { onStopDiscovery() }
    }

    var unpairTarget by remember { mutableStateOf<MacDevice?>(null) }
    var manualEndpointTarget by remember { mutableStateOf<MacDevice?>(null) }

    unpairTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { unpairTarget = null },
            title = { Text("Unpair ${target.name}?") },
            text = {
                Text(
                    "DroidBridge will attempt to revoke this pairing on ${target.name} and remove the local credential. " +
                        "Other paired MacBooks will not be affected.",
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onUnpairDevice(target.id)
                        unpairTarget = null
                    },
                ) {
                    Text("Unpair")
                }
            },
            dismissButton = {
                TextButton(onClick = { unpairTarget = null }) {
                    Text("Cancel")
                }
            },
        )
    }

    manualEndpointTarget?.let { target ->
        var hostInput by remember { mutableStateOf("") }
        var portInput by remember { mutableStateOf("") }
        var validationError by remember { mutableStateOf<String?>(null) }

        AlertDialog(
            onDismissRequest = { manualEndpointTarget = null },
            title = { Text("Connect to ${target.name}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = "Enter a local IP and port to verify this already-trusted MacBook using its existing SPKI pin.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    OutlinedTextField(
                        value = hostInput,
                        onValueChange = { hostInput = it },
                        label = { Text("Local IP (IPv4 or IPv6)") },
                        singleLine = true,
                    )
                    OutlinedTextField(
                        value = portInput,
                        onValueChange = { portInput = it },
                        label = { Text("Port") },
                        singleLine = true,
                    )
                    validationError?.let { err ->
                        Text(
                            text = err,
                            style = MaterialTheme.typography.bodySmall,
                            color = MaterialTheme.colorScheme.error,
                        )
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val port = portInput.trim().toIntOrNull()
                        if (!LocalNetworkValidator.isValidLocalLiteralIp(hostInput)) {
                            validationError = "Enter a valid local IP address."
                        } else if (port == null || port !in 1..65535) {
                            validationError = "Enter a valid port (1–65535)."
                        } else {
                            onVerifyDevice(target.id, hostInput.trim(), port)
                            manualEndpointTarget = null
                        }
                    },
                ) {
                    Text("Verify")
                }
            },
            dismissButton = {
                TextButton(onClick = { manualEndpointTarget = null }) {
                    Text("Cancel")
                }
            },
        )
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        uiState.storageError?.let { err ->
            item {
                ErrorBanner(message = err)
            }
        }

        uiState.discoveryError?.let { err ->
            item {
                ErrorBanner(message = err)
            }
        }

        uiState.statusMessage?.let { msg ->
            item {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = MaterialTheme.colorScheme.secondaryContainer,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = msg,
                            style = MaterialTheme.typography.bodySmall,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = onDismissStatusMessage) {
                            Text("OK")
                        }
                    }
                }
            }
        }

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
                        text = if (uiState.isDiscovering) {
                            "Scanning local network for DroidBridge Macs…"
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
                    description = "Scan a MacBook pairing QR code to establish a verified local connection.",
                    actionLabel = if (uiState.isDemoModeEnabled) "Restore Sample Devices" else null,
                    onAction = if (uiState.isDemoModeEnabled) onRestoreSampleDevices else null,
                )
            }
        } else {
            items(uiState.devices, key = { it.id }) { device ->
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    DeviceCard(
                        device = device,
                        isSelected = device.id == uiState.selectedDeviceId,
                        onClick = { onSelectDevice(device.id) },
                        trailingContent = {
                            if (uiState.isDemoModeEnabled && device.isSimulated) {
                                TextButton(onClick = { onCycleConnectionState(device.id) }) {
                                    Text("Status")
                                }
                            } else {
                                TextButton(onClick = { onVerifyDevice(device.id, null, null) }) {
                                    Text("Verify")
                                }
                            }
                        },
                    )
                    if (!device.isSimulated) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.End,
                        ) {
                            TextButton(onClick = { manualEndpointTarget = device }) {
                                Text("Manual IP")
                            }
                            TextButton(onClick = { unpairTarget = device }) {
                                Text("Unpair")
                            }
                        }
                    }
                }
            }
        }

        if (uiState.unpairedDiscovered.isNotEmpty()) {
            item {
                Spacer(modifier = Modifier.height(4.dp))
                Text(
                    text = "Discovered on Local Network (Unpaired)",
                    style = MaterialTheme.typography.titleSmall,
                    fontWeight = FontWeight.SemiBold,
                )
            }
            items(uiState.unpairedDiscovered, key = { it.macId }) { ep ->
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
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = ep.displayName,
                                style = MaterialTheme.typography.titleSmall,
                                fontWeight = FontWeight.Medium,
                            )
                            Text(
                                text = "Unpaired • ${ep.host}:${ep.port}",
                                style = MaterialTheme.typography.bodySmall,
                                color = MaterialTheme.colorScheme.onSurfaceVariant,
                            )
                        }
                        TextButton(onClick = onOpenQrPairing) {
                            Text("Pair QR")
                        }
                    }
                }
            }
        }

        item {
            Spacer(modifier = Modifier.height(4.dp))
            PrimaryActionButton(
                label = "Add Device (Scan QR)",
                icon = Icons.Outlined.QrCodeScanner,
                onClick = onOpenQrPairing,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
private fun ErrorBanner(message: String) {
    Surface(
        shape = RoundedCornerShape(12.dp),
        color = MaterialTheme.colorScheme.errorContainer,
        contentColor = MaterialTheme.colorScheme.onErrorContainer,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Text(
            text = message,
            style = MaterialTheme.typography.bodySmall,
            modifier = Modifier.padding(14.dp),
        )
    }
}
