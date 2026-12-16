package com.droidbridge.android.ui.screens

import android.content.Intent
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.data.remotefs.AndroidFolderGrant
import com.droidbridge.android.data.remotefs.GrantSyncState
import com.droidbridge.android.data.remotefs.RemoteFsSecurityGate
import com.droidbridge.android.data.remotefs.SharedStorageAccessPolicy
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.ui.SettingsUiState
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.LiquidGlassDestructiveButton
import com.droidbridge.android.ui.components.LiquidGlassSurface
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.components.StatusPill
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme

@Composable
fun PhoneStorageAccessScreen(
    uiState: SettingsUiState,
    initialMacId: String? = null,
    onAddFolderGrant: (macId: String, Uri) -> Unit,
    onToggleGrantAccess: (grantId: String) -> Unit,
    onToggleGrantAllowDelete: (grantId: String) -> Unit,
    onRevokeFolderGrant: (grantId: String) -> Unit,
    onRevokeAllForMac: (macId: String) -> Unit,
    onRetryGrantSync: (macId: String) -> Unit = {},
    onAuthorizeSharedStorage: (macId: String) -> Unit = {},
    onOpenDevices: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val pairedMacs = uiState.pairedMacs
    var selectedMacId by remember(initialMacId, pairedMacs) {
        mutableStateOf(
            initialMacId?.takeIf { id -> pairedMacs.any { it.id == id } }
                ?: pairedMacs.firstOrNull()?.id,
        )
    }
    var guidedMultiAuthorize by remember { mutableStateOf(false) }
    var confirmRevokeAllMac by remember { mutableStateOf<MacDevice?>(null) }
    var confirmRemoveGrant by remember { mutableStateOf<AndroidFolderGrant?>(null) }

    val folderPickerLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocumentTree(),
    ) { treeUri: Uri? ->
        val macId = selectedMacId
        if (treeUri != null && macId != null) {
            onAddFolderGrant(macId, treeUri)
        }
    }

    val activeMac = pairedMacs.firstOrNull { it.id == selectedMacId }
    val macGrants = remember(uiState.folderGrants, activeMac, uiState.pairedMacs, uiState.pairIdsByMacId) {
        if (activeMac == null) {
            emptyList()
        } else {
            uiState.folderGrants.filter { grant ->
                val targetPairId = uiState.pairIdsByMacId[activeMac.id]
                targetPairId != null && grant.pairId.equals(targetPairId, ignoreCase = true)
            }
        }
    }
    val mutationsEnabled = RemoteFsSecurityGate.isRemoteMutationsEnabled()

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
    ) {
        if (pairedMacs.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.LaptopMac,
                    title = "No Paired MacBooks",
                    description = "Pair a MacBook first to authorize which Android folders it can browse.",
                    actionLabel = "Go to Devices",
                    onAction = onOpenDevices,
                )
            }
            return@LazyColumn
        }

        if (pairedMacs.size > 1) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    pairedMacs.forEach { mac ->
                        val selected = mac.id == selectedMacId
                        FilterChip(
                            selected = selected,
                            onClick = { selectedMacId = mac.id },
                            label = { Text(mac.name) },
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = colors.selectedSurface,
                                selectedLabelColor = colors.primaryAccent,
                            ),
                        )
                    }
                }
            }
        }

        activeMac?.let { mac ->
            val pairId = uiState.pairIdsByMacId[mac.id]
            val syncStatus = pairId?.let { uiState.grantSyncStatuses[it.lowercase()] }
            item {
                LiquidGlassSurface(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 20.dp,
                ) {
                    Column(
                        modifier = Modifier.padding(DroidBridgeSpacing.standard),
                        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = mac.name,
                                    style = MaterialTheme.typography.titleMedium,
                                    color = colors.primaryText,
                                    fontWeight = FontWeight.SemiBold,
                                )
                                val countLabel = when (macGrants.size) {
                                    0 -> "No folders shared"
                                    1 -> "1 folder shared"
                                    else -> "${macGrants.size} folders shared"
                                }
                                val syncLabel = when {
                                    mac.connectionState != DeviceConnectionState.CONNECTED -> "Offline — syncs on reconnect"
                                    syncStatus?.state == GrantSyncState.SYNCING -> "Syncing with Mac…"
                                    syncStatus?.state == GrantSyncState.SYNCED -> "Synced with Mac"
                                    syncStatus?.state == GrantSyncState.FAILED -> syncStatus.message ?: "Sync failed"
                                    else -> "Ready to sync"
                                }
                                Text(
                                    text = "$countLabel • $syncLabel",
                                    style = MaterialTheme.typography.bodySmall,
                                    color = when {
                                        syncStatus?.state == GrantSyncState.FAILED && mac.connectionState == DeviceConnectionState.CONNECTED -> colors.error
                                        macGrants.isEmpty() -> colors.secondaryText
                                        else -> colors.primaryAccent
                                    },
                                )
                            }
                            StatusPill(
                                label = if (macGrants.isEmpty()) "No Access" else "Selected Folders",
                                containerColor = if (macGrants.isEmpty()) colors.elevatedSurface else colors.selectedSurface,
                                contentColor = if (macGrants.isEmpty()) colors.secondaryText else colors.primaryAccent,
                            )
                            if (mac.connectionState == DeviceConnectionState.CONNECTED &&
                                syncStatus?.state == GrantSyncState.FAILED
                            ) {
                                TextButton(onClick = { onRetryGrantSync(mac.id) }) {
                                    Text("Retry", color = colors.primaryAccent)
                                }
                            }
                        }

                        PrimaryActionButton(
                            label = "Add Folder",
                            icon = Icons.Outlined.CreateNewFolder,
                            onClick = { folderPickerLauncher.launch(null) },
                            modifier = Modifier.fillMaxWidth(),
                        )

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                        ) {
                            SecondaryActionButton(
                                label = "Add Multiple",
                                onClick = { guidedMultiAuthorize = true },
                                modifier = Modifier.weight(1f),
                            )
                        }

                        if (SharedStorageAccessPolicy.isSharedStorageOptInSupported()) {
                            val hasSharedGrant = macGrants.any {
                                it.scope == AndroidFolderGrant.SCOPE_SHARED_STORAGE
                            }
                            val hasOsPermission = SharedStorageAccessPolicy.hasSystemAllFilesAccess()
                            Surface(
                                shape = MaterialTheme.shapes.medium,
                                color = colors.elevatedSurface,
                                border = BorderStroke(1.dp, colors.border),
                                modifier = Modifier.fillMaxWidth(),
                            ) {
                                Column(
                                    modifier = Modifier.padding(12.dp),
                                    verticalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            text = "Full Shared Storage (Optional)",
                                            style = MaterialTheme.typography.titleSmall,
                                            color = colors.primaryText,
                                            fontWeight = FontWeight.Medium,
                                        )
                                        StatusPill(
                                            label = if (hasSharedGrant && hasOsPermission) "Authorized" else "Selected Folders",
                                            containerColor = if (hasSharedGrant && hasOsPermission) colors.selectedSurface else colors.surface,
                                            contentColor = if (hasSharedGrant && hasOsPermission) colors.primaryAccent else colors.secondaryText,
                                        )
                                    }
                                    Text(
                                        text = "Grants read-only access to user-accessible shared storage for ${mac.name}, excluding Android/data, Android/obb, and protected system folders.",
                                        style = MaterialTheme.typography.bodySmall,
                                        color = colors.secondaryText,
                                    )
                                    if (!hasOsPermission && Build.VERSION.SDK_INT >= Build.VERSION_CODES.R) {
                                        SecondaryActionButton(
                                            label = "Allow in Android Settings",
                                            onClick = {
                                                val intent = Intent(Settings.ACTION_MANAGE_APP_ALL_FILES_ACCESS_PERMISSION).apply {
                                                    data = Uri.parse("package:${context.packageName}")
                                                }
                                                runCatching { context.startActivity(intent) }
                                            },
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                    } else if (!hasSharedGrant) {
                                        SecondaryActionButton(
                                            label = "Share Full Storage with ${mac.name}",
                                            onClick = { onAuthorizeSharedStorage(mac.id) },
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }

            item {
                Surface(
                    shape = MaterialTheme.shapes.medium,
                    color = colors.elevatedSurface,
                    border = BorderStroke(1.dp, colors.border),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(12.dp),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Info,
                            contentDescription = null,
                            tint = colors.mutedGold,
                            modifier = Modifier.size(20.dp),
                        )
                        Text(
                            text = "Only folders you choose here are visible to ${mac.name} (read-only by default). Android keeps all other phone folders private.",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.secondaryText,
                        )
                    }
                }
            }

            uiState.storageErrorMessage?.let { err ->
                item {
                    Text(
                        text = err,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.error,
                    )
                }
            }

            if (macGrants.isEmpty()) {
                item {
                    EmptyStateView(
                        icon = Icons.Outlined.Folder,
                        title = "No Shared Folders",
                        description = "${mac.name} cannot browse any Android folders until you tap Add Folder.",
                    )
                }
            } else {
                items(macGrants, key = { it.grantId }) { grant ->
                    AuthorizedGrantCard(
                        grant = grant,
                        mutationsEnabled = mutationsEnabled,
                        onToggleAccess = { onToggleGrantAccess(grant.grantId) },
                        onToggleDelete = { onToggleGrantAllowDelete(grant.grantId) },
                        onRemove = { confirmRemoveGrant = grant },
                    )
                }
                item {
                    LiquidGlassDestructiveButton(
                        label = "Revoke All Access",
                        icon = Icons.Outlined.DeleteOutline,
                        onClick = { confirmRevokeAllMac = mac },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }

    confirmRemoveGrant?.let { grant ->
        AlertDialog(
            onDismissRequest = { confirmRemoveGrant = null },
            containerColor = colors.elevatedSurface,
            title = { Text("Remove \"${grant.name}\"?", color = colors.primaryText) },
            text = {
                Text(
                    text = "This folder will no longer be visible to ${activeMac?.name ?: "this MacBook"}. No files on your phone will be deleted.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onRevokeFolderGrant(grant.grantId)
                        confirmRemoveGrant = null
                    },
                ) {
                    Text("Remove", color = colors.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemoveGrant = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    if (guidedMultiAuthorize && activeMac != null) {
        AlertDialog(
            onDismissRequest = { guidedMultiAuthorize = false },
            containerColor = colors.elevatedSurface,
            title = { Text("Authorize Multiple Folders", color = colors.primaryText) },
            text = {
                Text(
                    text = "Android requires approving each top-level folder (for example Documents, Pictures, or Music) individually. Tap Continue to pick the next folder for ${activeMac.name}; repeat for each folder you want to share.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        guidedMultiAuthorize = false
                        folderPickerLauncher.launch(null)
                    },
                ) {
                    Text("Continue", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(onClick = { guidedMultiAuthorize = false }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    confirmRevokeAllMac?.let { targetMac ->
        AlertDialog(
            onDismissRequest = { confirmRevokeAllMac = null },
            containerColor = colors.elevatedSurface,
            title = { Text("Revoke All Access for ${targetMac.name}?", color = colors.primaryText) },
            text = {
                Text(
                    text = "${targetMac.name} will immediately lose access to all shared Android folders. Permissions used by other paired Macs remain untouched.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onRevokeAllForMac(targetMac.id)
                        confirmRevokeAllMac = null
                    },
                ) {
                    Text("Revoke All", color = colors.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmRevokeAllMac = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }
}

@Composable
private fun AuthorizedGrantCard(
    grant: AndroidFolderGrant,
    mutationsEnabled: Boolean,
    onToggleAccess: () -> Unit,
    onToggleDelete: () -> Unit,
    onRemove: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(
            modifier = Modifier.padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(40.dp)
                        .clip(MaterialTheme.shapes.small)
                        .background(colors.elevatedSurface),
                    contentAlignment = Alignment.Center,
                ) {
                    Icon(
                        imageVector = Icons.Outlined.Folder,
                        contentDescription = null,
                        tint = colors.mutedGold,
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = grant.name,
                        style = MaterialTheme.typography.bodyLarge,
                        color = colors.primaryText,
                        fontWeight = FontWeight.Medium,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = buildString {
                            append(if (grant.access == AndroidFolderGrant.ACCESS_READ_WRITE) "Read & write" else "Read-only")
                            if (grant.access == AndroidFolderGrant.ACCESS_READ_WRITE && grant.allowDelete) {
                                append(" • Delete allowed")
                            }
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                }
                TextButton(onClick = onRemove) {
                    Text("Remove", color = colors.error)
                }
            }

            if (mutationsEnabled) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    TextButton(onClick = onToggleAccess) {
                        Text(
                            text = if (grant.access == AndroidFolderGrant.ACCESS_READ_WRITE) "Set Read-only" else "Allow Write",
                            color = colors.primaryAccent,
                        )
                    }
                    if (grant.access == AndroidFolderGrant.ACCESS_READ_WRITE) {
                        TextButton(onClick = onToggleDelete) {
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
