package com.droidbridge.android.ui.screens

import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.selection.selectable
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.droidbridge.android.BuildConfig
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.ui.SettingsUiState
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme

@Composable
fun SettingsScreen(
    uiState: SettingsUiState,
    onSaveDeviceName: (String) -> Unit,
    onSelectThemeMode: (ThemeMode) -> Unit,
    onOpenDevices: () -> Unit,
    onSafFolderSelected: (Uri) -> Unit = {},
    onClearSafFolder: () -> Unit = {},
    onAddFolderGrant: (macId: String, Uri) -> Unit = { _, _ -> },
    onToggleGrantAccess: (grantId: String) -> Unit = {},
    onToggleGrantAllowDelete: (grantId: String) -> Unit = {},
    onRevokeFolderGrant: (grantId: String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val supportsMediaStore = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
    var pendingGrantMacId by remember { mutableStateOf<String?>(null) }
    val shareFolderLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocumentTree(),
    ) { treeUri: Uri? ->
        val targetMac = pendingGrantMacId
        pendingGrantMacId = null
        if (treeUri != null && targetMac != null) {
            onAddFolderGrant(targetMac, treeUri)
        }
    }
    val hasValidSaf = SafDestinationHelper.hasValidPersistedTreePermission(
        context.contentResolver,
        uiState.safDestinationTreeUri,
    )
    val folderPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocumentTree(),
    ) { treeUri: Uri? ->
        if (treeUri != null) {
            runCatching {
                context.contentResolver.takePersistableUriPermission(
                    treeUri,
                    Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_GRANT_WRITE_URI_PERMISSION,
                )
            }
            onSafFolderSelected(treeUri)
        }
    }
    var draftName by remember(uiState.localDeviceName) {
        mutableStateOf(uiState.localDeviceName)
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.standard),
    ) {
        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                ) {
                    Text(
                        text = "This Device",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    OutlinedTextField(
                        value = draftName,
                        onValueChange = { draftName = it },
                        label = { Text("Device Name") },
                        singleLine = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                    PrimaryActionButton(
                        label = "Save Device Name",
                        onClick = { onSaveDeviceName(draftName) },
                        enabled = draftName.trim().isNotEmpty() && draftName.trim() != uiState.localDeviceName,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.compact),
                ) {
                    Text(
                        text = "Appearance",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                    ThemeMode.entries.forEach { mode ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .selectable(
                                    selected = uiState.themeMode == mode,
                                    onClick = { onSelectThemeMode(mode) },
                                    role = Role.RadioButton,
                                )
                                .padding(vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            RadioButton(
                                selected = uiState.themeMode == mode,
                                onClick = null,
                                colors = RadioButtonDefaults.colors(
                                    selectedColor = colors.primaryAccent,
                                    unselectedColor = colors.secondaryText,
                                ),
                            )
                            Text(
                                text = mode.label,
                                style = MaterialTheme.typography.bodyLarge,
                                color = colors.primaryText,
                                modifier = Modifier.padding(start = 12.dp),
                            )
                        }
                    }
                }
            }
        }

        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                ) {
                    Text(
                        text = "Receiving Destination",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    Text(
                        text = when {
                            hasValidSaf -> "Authorized custom folder"
                            supportsMediaStore -> "Downloads/DroidBridge"
                            else -> "No folder selected"
                        },
                        style = MaterialTheme.typography.bodyMedium,
                        color = if (hasValidSaf || supportsMediaStore) colors.primaryText else colors.warning,
                    )
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                    ) {
                        SecondaryActionButton(
                            label = "Choose Folder",
                            onClick = { folderPickerLauncher.launch(null) },
                            modifier = Modifier.weight(1f),
                        )
                        if (hasValidSaf && supportsMediaStore) {
                            TextButton(onClick = onClearSafFolder) {
                                Text("Use Default", color = colors.primaryAccent)
                            }
                        }
                    }
                }
            }
        }

        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                ) {
                    Text(
                        text = "Shared Folders (for Mac)",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    Text(
                        text = "Allow paired MacBooks to browse authorized Android folders while the app is open.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                    if (uiState.pairedMacs.isEmpty()) {
                        Text(
                            text = "Pair a MacBook first to authorize shared folders.",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.tertiaryText,
                        )
                    } else {
                        uiState.pairedMacs.forEach { mac ->
                            SecondaryActionButton(
                                label = "Share Folder with ${mac.name}",
                                onClick = {
                                    pendingGrantMacId = mac.id
                                    shareFolderLauncher.launch(null)
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                    val mutationsEnabled = com.droidbridge.android.data.remotefs.RemoteFsSecurityGate.isRemoteMutationsEnabled()
                    uiState.folderGrants.forEach { grant ->
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = grant.name,
                                        style = MaterialTheme.typography.bodyMedium,
                                        color = colors.primaryText,
                                    )
                                    Text(
                                        text = buildString {
                                            append(if (grant.access == "read_write") "Read & write" else "Read-only")
                                            if (grant.access == "read_write" && grant.allowDelete) {
                                                append(" • Delete allowed")
                                            }
                                        },
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.secondaryText,
                                    )
                                }
                                if (mutationsEnabled) {
                                    TextButton(onClick = { onToggleGrantAccess(grant.grantId) }) {
                                        Text(
                                            text = if (grant.access == "read_write") "Set Read-only" else "Allow Write",
                                            color = colors.primaryAccent,
                                        )
                                    }
                                }
                                TextButton(onClick = { onRevokeFolderGrant(grant.grantId) }) {
                                    Text("Revoke", color = colors.error)
                                }
                            }
                            if (mutationsEnabled && grant.access == "read_write") {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.End,
                                ) {
                                    TextButton(onClick = { onToggleGrantAllowDelete(grant.grantId) }) {
                                        Text(
                                            text = if (grant.allowDelete) "Disable Delete" else "Allow Delete",
                                            color = if (grant.allowDelete) colors.warning else colors.secondaryText,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                ) {
                    Text(
                        text = "Trusted Devices",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    Text(
                        text = "Manage paired MacBooks or add a new device.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                    SecondaryActionButton(
                        label = "Manage Paired Macs",
                        onClick = onOpenDevices,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        item {
            Card(
                modifier = Modifier.fillMaxWidth(),
                shape = MaterialTheme.shapes.large,
                colors = CardDefaults.cardColors(containerColor = colors.surface),
                border = BorderStroke(1.dp, colors.border),
            ) {
                Column(
                    modifier = Modifier.padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                ) {
                    Text(
                        text = "About DroidBridge",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    Text(
                        text = "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.primaryText,
                    )
                    Text(
                        text = "Private local-network file sharing between Android and macOS. No cloud servers, no accounts, and no analytics.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                }
            }
        }
    }
}
