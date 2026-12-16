package com.droidbridge.android.ui.screens

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.selection.selectable
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.KeyboardArrowRight
import androidx.compose.material.icons.outlined.BrightnessAuto
import androidx.compose.material.icons.outlined.DarkMode
import androidx.compose.material.icons.outlined.Edit
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material.icons.outlined.Info
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.LightMode
import androidx.compose.material.icons.outlined.Notifications
import androidx.compose.material.icons.outlined.PhoneAndroid
import androidx.compose.material.icons.outlined.WifiTethering
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Switch
import androidx.compose.material3.SwitchDefaults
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import com.droidbridge.android.BuildConfig
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.ui.SettingsUiState
import com.droidbridge.android.ui.components.LiquidGlassSurface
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
    onOpenPhoneStorageAccess: () -> Unit = {},
    onToggleBackgroundAvailability: (Boolean) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val supportsMediaStore = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
    val hasValidSaf = SafDestinationHelper.hasValidPersistedTreePermission(
        context.contentResolver,
        uiState.safDestinationTreeUri,
    )
    val notificationsEnabled = remember(context) {
        runCatching { NotificationManagerCompat.from(context).areNotificationsEnabled() }
            .getOrDefault(true)
    }
    val notificationPermissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            onToggleBackgroundAvailability(true)
        }
    }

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

    var showRenameDialog by remember { mutableStateOf(false) }
    var draftName by remember(uiState.localDeviceName) { mutableStateOf(uiState.localDeviceName) }
    var showAboutDialog by remember { mutableStateOf(false) }

    if (showRenameDialog) {
        AlertDialog(
            onDismissRequest = { showRenameDialog = false },
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text("Rename Device") },
            text = {
                OutlinedTextField(
                    value = draftName,
                    onValueChange = { draftName = it },
                    label = { Text("Device Name") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    enabled = draftName.trim().isNotEmpty() && draftName.trim() != uiState.localDeviceName,
                    onClick = {
                        onSaveDeviceName(draftName.trim())
                        showRenameDialog = false
                    },
                ) {
                    Text("Save", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(
                    onClick = {
                        draftName = uiState.localDeviceName
                        showRenameDialog = false
                    },
                ) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    if (showAboutDialog) {
        AlertDialog(
            onDismissRequest = { showAboutDialog = false },
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text("About DroidBridge") },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = "Version ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                        style = MaterialTheme.typography.bodyMedium,
                        color = colors.primaryText,
                        fontWeight = FontWeight.Medium,
                    )
                    Text(
                        text = "Private local-network file sharing and text bridge between Android and macOS. No cloud servers, no accounts, and no analytics.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                    Text(
                        text = "Availability: Stays connected while DroidBridge is open in the foreground. Reopening DroidBridge restores Wi-Fi connectivity automatically.",
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.tertiaryText,
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { showAboutDialog = false }) {
                    Text("Close", color = colors.primaryAccent)
                }
            },
        )
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(
            start = DroidBridgeSpacing.standard,
            end = DroidBridgeSpacing.standard,
            top = 12.dp,
            bottom = 24.dp,
        ),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // 1. Compact Device Identity Card (read-only + Edit icon -> Rename Dialog)
        item {
            LiquidGlassSurface(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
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
                            .size(42.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.elevatedSurface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.PhoneAndroid,
                            contentDescription = null,
                            tint = colors.primaryAccent,
                            modifier = Modifier.size(22.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = uiState.localDeviceName.ifBlank { "Android Device" },
                            style = MaterialTheme.typography.titleMedium,
                            color = colors.primaryText,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = "This Device",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.secondaryText,
                        )
                    }
                    IconButton(
                        onClick = {
                            draftName = uiState.localDeviceName
                            showRenameDialog = true
                        },
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Edit,
                            contentDescription = "Edit device name",
                            tint = colors.primaryAccent,
                        )
                    }
                }
            }
        }

        // 2. Appearance — 3-option visual selector (Light, Dark, System)
        item {
            LiquidGlassSurface(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
            ) {
                Column(
                    modifier = Modifier.padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = "Appearance",
                        style = MaterialTheme.typography.titleSmall,
                        fontWeight = FontWeight.SemiBold,
                        color = colors.primaryText,
                    )
                    val orderedModes = listOf(ThemeMode.LIGHT, ThemeMode.DARK, ThemeMode.SYSTEM)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(IntrinsicSize.Max)
                            .clip(RoundedCornerShape(14.dp))
                            .background(colors.background.copy(alpha = 0.55f))
                            .padding(4.dp),
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        orderedModes.forEach { mode ->
                            val selected = uiState.themeMode == mode
                            val (label, icon) = when (mode) {
                                ThemeMode.LIGHT -> "Light" to Icons.Outlined.LightMode
                                ThemeMode.DARK -> "Dark" to Icons.Outlined.DarkMode
                                ThemeMode.SYSTEM -> "System" to Icons.Outlined.BrightnessAuto
                            }
                            Row(
                                modifier = Modifier
                                    .weight(1f)
                                    .fillMaxHeight()
                                    .heightIn(min = 48.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(
                                        if (selected) colors.primaryAccent else Color.Transparent,
                                    )
                                    .then(
                                        if (selected) {
                                            Modifier.border(
                                                1.dp,
                                                colors.strongAccent,
                                                RoundedCornerShape(10.dp),
                                            )
                                        } else {
                                            Modifier
                                        },
                                    )
                                    .selectable(
                                        selected = selected,
                                        onClick = { onSelectThemeMode(mode) },
                                        role = Role.RadioButton,
                                    )
                                    .padding(horizontal = 4.dp, vertical = 8.dp),
                                horizontalArrangement = Arrangement.Center,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Icon(
                                    imageVector = icon,
                                    contentDescription = null,
                                    tint = if (selected) colors.onPrimary else colors.secondaryText,
                                    modifier = Modifier.size(16.dp),
                                )
                                Spacer(modifier = Modifier.size(4.dp))
                                Text(
                                    text = label,
                                    style = MaterialTheme.typography.labelMedium,
                                    color = if (selected) colors.onPrimary else colors.secondaryText,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
        }

        // 3. Receiving Destination — compact actionable preference row
        item {
            val destinationSubtitle = when {
                hasValidSaf -> "Authorized custom folder"
                supportsMediaStore -> "Downloads/DroidBridge"
                else -> "Tap to select a destination folder"
            }
            LiquidGlassSurface(
                onClick = { folderPickerLauncher.launch(null) },
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 60.dp)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.elevatedSurface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Folder,
                            contentDescription = null,
                            tint = colors.mutedGold,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "Receiving Destination",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Medium,
                            color = colors.primaryText,
                        )
                        Text(
                            text = destinationSubtitle,
                            style = MaterialTheme.typography.bodySmall,
                            color = if (hasValidSaf || supportsMediaStore) colors.secondaryText else colors.warning,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (hasValidSaf && supportsMediaStore) {
                        TextButton(onClick = onClearSafFolder) {
                            Text("Default", color = colors.primaryAccent, style = MaterialTheme.typography.labelMedium)
                        }
                    }
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                        contentDescription = "Choose destination folder",
                        tint = colors.secondaryText,
                    )
                }
            }
        }

        // 4. Storage Access & Trusted Devices — two equal-height glass shortcut tiles
        item {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(IntrinsicSize.Max),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                val storageSummary = if (uiState.folderGrants.isEmpty()) {
                    "No folders shared"
                } else {
                    "${uiState.folderGrants.size} shared"
                }
                val devicesSummary = if (uiState.pairedMacs.isEmpty()) {
                    "No paired Macs"
                } else {
                    "${uiState.pairedMacs.size} paired"
                }
                SettingsShortcutTile(
                    title = "Storage Access",
                    subtitle = storageSummary,
                    icon = Icons.Outlined.FolderShared,
                    iconTint = colors.primaryAccent,
                    onClick = onOpenPhoneStorageAccess,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight(),
                )
                SettingsShortcutTile(
                    title = "Trusted Devices",
                    subtitle = devicesSummary,
                    icon = Icons.Outlined.LaptopMac,
                    iconTint = colors.mutedGold,
                    onClick = onOpenDevices,
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxHeight(),
                )
            }
        }

        // 5. Background Availability — user-controlled Phase 4 connectedDevice service
        item {
            LiquidGlassSurface(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 64.dp)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.elevatedSurface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.WifiTethering,
                            contentDescription = null,
                            tint = if (uiState.backgroundAvailabilityEnabled) colors.success else colors.secondaryText,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "Background Availability",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Medium,
                            color = colors.primaryText,
                        )
                        Text(
                            text = when {
                                uiState.backgroundAvailabilityEnabled && !notificationsEnabled ->
                                    "Notification permission required"
                                uiState.backgroundAvailabilityEnabled ->
                                    uiState.connectionSummary
                                else ->
                                    "Off — active while app is open"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (uiState.backgroundAvailabilityEnabled && !notificationsEnabled) {
                                colors.warning
                            } else {
                                colors.secondaryText
                            },
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Switch(
                        checked = uiState.backgroundAvailabilityEnabled,
                        onCheckedChange = { wantEnable ->
                            if (!wantEnable) {
                                onToggleBackgroundAvailability(false)
                            } else if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                ContextCompat.checkSelfPermission(
                                    context,
                                    Manifest.permission.POST_NOTIFICATIONS,
                                ) != PackageManager.PERMISSION_GRANTED
                            ) {
                                notificationPermissionLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } else {
                                onToggleBackgroundAvailability(true)
                            }
                        },
                        colors = SwitchDefaults.colors(
                            checkedThumbColor = colors.onPrimary,
                            checkedTrackColor = colors.primaryAccent,
                            uncheckedThumbColor = colors.secondaryText,
                            uncheckedTrackColor = colors.elevatedSurface,
                        ),
                    )
                }
            }
        }

        // 6. Notifications — real Android notification channel/permission settings
        item {
            LiquidGlassSurface(
                onClick = {
                    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                    }
                    runCatching { context.startActivity(intent) }
                },
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 60.dp)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.elevatedSurface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Notifications,
                            contentDescription = null,
                            tint = if (notificationsEnabled) colors.primaryAccent else colors.warning,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "Notifications",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Medium,
                            color = colors.primaryText,
                        )
                        Text(
                            text = if (notificationsEnabled) {
                                "Enabled for incoming offers & text"
                            } else {
                                "Off — tap to enable in system settings"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = if (notificationsEnabled) colors.secondaryText else colors.warning,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                        contentDescription = "Open notification settings",
                        tint = colors.secondaryText,
                    )
                }
            }
        }

        // 6. About DroidBridge — compact row opening About modal + subtle version footer
        item {
            LiquidGlassSurface(
                onClick = { showAboutDialog = true },
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 20.dp,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 60.dp)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.elevatedSurface),
                        contentAlignment = Alignment.Center,
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.Info,
                            contentDescription = null,
                            tint = colors.secondaryText,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "About DroidBridge",
                            style = MaterialTheme.typography.titleSmall,
                            fontWeight = FontWeight.Medium,
                            color = colors.primaryText,
                        )
                        Text(
                            text = "Privacy, local network & availability",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.secondaryText,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    Icon(
                        imageVector = Icons.AutoMirrored.Outlined.KeyboardArrowRight,
                        contentDescription = "About DroidBridge",
                        tint = colors.secondaryText,
                    )
                }
            }
        }

        item {
            Text(
                text = "DroidBridge v${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})",
                style = MaterialTheme.typography.labelSmall,
                color = colors.tertiaryText,
                textAlign = TextAlign.Center,
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp),
            )
        }
    }
}

@Composable
internal fun SettingsShortcutTile(
    title: String,
    subtitle: String,
    icon: ImageVector,
    iconTint: Color,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    LiquidGlassSurface(
        onClick = onClick,
        cornerRadius = 20.dp,
        modifier = modifier.heightIn(min = 112.dp),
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
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
