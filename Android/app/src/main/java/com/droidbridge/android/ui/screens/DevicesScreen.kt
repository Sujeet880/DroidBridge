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
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.QrCodeScanner
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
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
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.network.LocalNetworkValidator
import com.droidbridge.android.ui.DevicesUiState
import com.droidbridge.android.ui.components.DeviceCard
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme

@Composable
fun DevicesScreen(
    uiState: DevicesUiState,
    onStartDiscovery: () -> Unit,
    onStopDiscovery: () -> Unit,
    onOpenQrPairing: () -> Unit,
    onSelectDevice: (String) -> Unit,
    onVerifyDevice: (String, String?, Int?) -> Unit,
    onUnpairDevice: (String) -> Unit,
    onOpenStorageAccess: (String) -> Unit = {},
    onDismissStatusMessage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors

    var unpairTarget by remember { mutableStateOf<MacDevice?>(null) }
    var manualEndpointTarget by remember { mutableStateOf<MacDevice?>(null) }

    unpairTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { unpairTarget = null },
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text("Remove ${target.name}?") },
            text = {
                Text(
                    "DroidBridge will ask ${target.name} to revoke this pairing and remove its saved credentials from this phone.",
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onUnpairDevice(target.id)
                        unpairTarget = null
                    },
                ) {
                    Text("Remove", color = colors.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { unpairTarget = null }) {
                    Text("Cancel", color = colors.primaryAccent)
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
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text("Connect to ${target.name}") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related)) {
                    Text(
                        text = "Enter the local address shown on ${target.name} to reconnect.",
                        style = MaterialTheme.typography.bodySmall,
                    )
                    OutlinedTextField(
                        value = hostInput,
                        onValueChange = { hostInput = it },
                        label = { Text("Local address") },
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
                            color = colors.error,
                        )
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val port = portInput.trim().toIntOrNull()
                        if (!LocalNetworkValidator.isValidLocalLiteralIp(hostInput)) {
                            validationError = "Enter a valid local network address."
                        } else if (port == null || port !in 1..65535) {
                            validationError = "Enter a valid port."
                        } else {
                            onVerifyDevice(target.id, hostInput.trim(), port)
                            manualEndpointTarget = null
                        }
                    },
                ) {
                    Text("Connect", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(onClick = { manualEndpointTarget = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
    ) {
        uiState.storageError?.let { err ->
            item { ErrorBanner(message = err) }
        }

        uiState.discoveryError?.let { err ->
            item { ErrorBanner(message = err) }
        }

        uiState.statusMessage?.let { msg ->
            item {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = colors.elevatedSurface,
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
                            color = colors.primaryText,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = onDismissStatusMessage) {
                            Text("OK", color = colors.primaryAccent)
                        }
                    }
                }
            }
        }

        item {
            Column {
                Text(
                    text = "Paired Macs",
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.primaryText,
                )
                Text(
                    text = "Select a paired Mac to use on Home.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            }
        }

        if (uiState.devices.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.LaptopMac,
                    title = "No Paired Macs",
                    description = "Scan the pairing code on your MacBook to connect securely.",
                )
            }
        } else {
            items(uiState.devices, key = { it.id }) { device ->
                var menuExpanded by remember(device.id) { mutableStateOf(false) }
                DeviceCard(
                    device = device,
                    isSelected = device.id == uiState.selectedDeviceId,
                    onClick = { onSelectDevice(device.id) },
                    trailingContent = {
                        androidx.compose.foundation.layout.Box {
                            IconButton(onClick = { menuExpanded = true }) {
                                Icon(
                                    imageVector = Icons.Outlined.MoreVert,
                                    contentDescription = "Device options for ${device.name}",
                                    tint = colors.secondaryText,
                                )
                            }
                            DropdownMenu(
                                expanded = menuExpanded,
                                onDismissRequest = { menuExpanded = false },
                                containerColor = colors.elevatedSurface,
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Phone Storage Access", color = colors.primaryText) },
                                    onClick = {
                                        menuExpanded = false
                                        onOpenStorageAccess(device.id)
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Enter Address", color = colors.primaryText) },
                                    onClick = {
                                        menuExpanded = false
                                        manualEndpointTarget = device
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Remove Device", color = colors.error) },
                                    onClick = {
                                        menuExpanded = false
                                        unpairTarget = device
                                    },
                                )
                            }
                        }
                    },
                )
            }
        }

        if (uiState.unpairedDiscovered.isNotEmpty()) {
            item {
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.related))
                Text(
                    text = "Nearby Macs",
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.primaryText,
                )
            }
            items(uiState.unpairedDiscovered, key = { it.macId }) { ep ->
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
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = ep.displayName,
                                style = MaterialTheme.typography.titleSmall,
                                color = colors.primaryText,
                            )
                            Text(
                                text = "Available nearby",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.mutedGold,
                            )
                        }
                        TextButton(onClick = onOpenQrPairing) {
                            Text("Pair", color = colors.primaryAccent)
                        }
                    }
                }
            }
        }

        item {
            Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
            PrimaryActionButton(
                label = "Add Device",
                icon = Icons.Outlined.QrCodeScanner,
                onClick = onOpenQrPairing,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
private fun ErrorBanner(message: String) {
    val colors = DroidBridgeTheme.colors
    Surface(
        shape = MaterialTheme.shapes.small,
        color = colors.elevatedSurface,
        border = BorderStroke(1.dp, colors.error),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Text(
            text = message,
            style = MaterialTheme.typography.bodySmall,
            color = colors.error,
            modifier = Modifier.padding(14.dp),
        )
    }
}
