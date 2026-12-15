package com.droidbridge.android.ui.screens

import android.graphics.BitmapFactory
import android.text.format.Formatter
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.automirrored.outlined.Sort
import androidx.compose.material.icons.automirrored.outlined.ViewList
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.CloudOff
import androidx.compose.material.icons.outlined.CreateNewFolder
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Download
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.GridView
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.RadioButtonUnchecked
import androidx.compose.material.icons.outlined.Refresh
import androidx.compose.material.icons.outlined.Search
import androidx.compose.material.icons.outlined.SelectAll
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.data.UriFileMetadataReader
import com.droidbridge.android.data.remotefs.RemoteBrowseRepository
import com.droidbridge.android.data.remotefs.RemoteFsSecurityGate
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.network.protocol.RemoteEntryDto
import com.droidbridge.android.network.protocol.RemoteGrantDto
import com.droidbridge.android.ui.BrowseMacUiState
import com.droidbridge.android.ui.BrowseSortBy
import com.droidbridge.android.ui.BrowseViewMode
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import java.io.File
import java.text.DateFormat
import java.util.Date

@Composable
fun BrowseMacScreen(
    uiState: BrowseMacUiState,
    onChangeDevice: () -> Unit,
    onSwitchDevice: (String) -> Unit = {},
    onRefresh: () -> Unit,
    onOpenGrant: (RemoteGrantDto) -> Unit,
    onOpenDirectory: (String) -> Unit,
    onNavigateBreadcrumb: (Int) -> Unit,
    onNavigateUp: () -> Boolean,
    onLoadMore: () -> Unit,
    onDownloadFile: (RemoteEntryDto) -> Unit,
    onUploadFile: (uri: android.net.Uri, displayName: String, sizeBytes: Long?) -> Unit,
    onCreateFolder: (String) -> Unit,
    onSearchQueryChange: (String) -> Unit = {},
    onSetViewMode: (BrowseViewMode) -> Unit = {},
    onSetSortBy: (BrowseSortBy) -> Unit = {},
    onToggleSelection: (String) -> Unit = {},
    onSelectAllFiles: () -> Unit = {},
    onClearSelection: () -> Unit = {},
    onDownloadSelected: () -> Unit = {},
    onRenameEntry: (RemoteEntryDto, String) -> Unit = { _, _ -> },
    onDeleteEntry: (RemoteEntryDto) -> Unit = {},
    onOpenPreview: (RemoteEntryDto) -> Unit = {},
    onDismissPreview: () -> Unit = {},
    onClearStatusMessage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    var showNewFolderDialog by remember { mutableStateOf(false) }
    var newFolderName by remember { mutableStateOf("") }
    var renameTarget by remember { mutableStateOf<RemoteEntryDto?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deleteTarget by remember { mutableStateOf<RemoteEntryDto?>(null) }
    var largePreviewTarget by remember { mutableStateOf<RemoteEntryDto?>(null) }
    var sortMenuExpanded by remember { mutableStateOf(false) }
    var selectionMode by remember { mutableStateOf(false) }

    val uploadLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri ->
        if (uri != null) {
            val meta = UriFileMetadataReader.readMetadata(context.contentResolver, uri).getOrNull()
            if (meta != null) {
                onUploadFile(uri, meta.displayName, meta.sizeBytes)
            }
        }
    }

    BackHandler(enabled = selectionMode || uiState.selectedEntryNames.isNotEmpty() || uiState.selectedGrant != null) {
        if (selectionMode || uiState.selectedEntryNames.isNotEmpty()) {
            selectionMode = false
            onClearSelection()
        } else {
            onNavigateUp()
        }
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
    ) {
        val device = uiState.selectedDevice
        if (device == null) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.LaptopMac,
                    title = "No MacBook Selected",
                    description = "Select a paired MacBook to browse its authorized folders.",
                    actionLabel = "Go to Devices",
                    onAction = onChangeDevice,
                )
            }
            return@LazyColumn
        }

        if (device.connectionState != DeviceConnectionState.CONNECTED) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.CloudOff,
                    title = "${device.name} Offline",
                    description = "Connect to ${device.name} over local Wi-Fi to browse authorized folders.",
                    actionLabel = "Manage Devices",
                    onAction = onChangeDevice,
                )
            }
            return@LazyColumn
        }

        if (uiState.connectedMacs.size > 1) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    uiState.connectedMacs.forEach { mac ->
                        FilterChip(
                            selected = mac.id == device.id,
                            onClick = { onSwitchDevice(mac.id) },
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

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    if (uiState.selectedGrant != null) {
                        IconButton(onClick = { onNavigateUp() }) {
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                                contentDescription = "Up",
                                tint = colors.primaryText,
                            )
                        }
                    }
                    Column {
                        Text(
                            text = uiState.selectedGrant?.name ?: device.name,
                            style = MaterialTheme.typography.titleMedium,
                            color = colors.primaryText,
                            fontWeight = FontWeight.SemiBold,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = if (uiState.selectedGrant != null) {
                                buildString {
                                    append(if (uiState.selectedGrant.access == "read_write") "Read & write" else "Read-only")
                                    if (uiState.selectedGrant.access == "read_write" && uiState.selectedGrant.allowDelete) {
                                        append(" • Delete allowed")
                                    }
                                }
                            } else {
                                "Authorized Mac folders"
                            },
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.secondaryText,
                        )
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(2.dp)) {
                    if (uiState.selectedGrant != null) {
                        IconButton(
                            onClick = {
                                val next = if (uiState.viewMode == BrowseViewMode.LIST) {
                                    BrowseViewMode.GRID
                                } else {
                                    BrowseViewMode.LIST
                                }
                                onSetViewMode(next)
                            },
                        ) {
                            Icon(
                                imageVector = if (uiState.viewMode == BrowseViewMode.LIST) {
                                    Icons.Outlined.GridView
                                } else {
                                    Icons.AutoMirrored.Outlined.ViewList
                                },
                                contentDescription = "Toggle View",
                                tint = colors.primaryText,
                            )
                        }
                        Box {
                            IconButton(onClick = { sortMenuExpanded = true }) {
                                Icon(
                                    imageVector = Icons.AutoMirrored.Outlined.Sort,
                                    contentDescription = "Sort",
                                    tint = colors.primaryText,
                                )
                            }
                            DropdownMenu(
                                expanded = sortMenuExpanded,
                                onDismissRequest = { sortMenuExpanded = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Name${if (uiState.sortBy == BrowseSortBy.NAME) " ✓" else ""}") },
                                    onClick = {
                                        sortMenuExpanded = false
                                        onSetSortBy(BrowseSortBy.NAME)
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Size${if (uiState.sortBy == BrowseSortBy.SIZE) " ✓" else ""}") },
                                    onClick = {
                                        sortMenuExpanded = false
                                        onSetSortBy(BrowseSortBy.SIZE)
                                    },
                                )
                                DropdownMenuItem(
                                    text = { Text("Date${if (uiState.sortBy == BrowseSortBy.DATE) " ✓" else ""}") },
                                    onClick = {
                                        sortMenuExpanded = false
                                        onSetSortBy(BrowseSortBy.DATE)
                                    },
                                )
                            }
                        }
                        IconButton(
                            onClick = {
                                selectionMode = !selectionMode
                                if (!selectionMode) onClearSelection()
                            },
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.SelectAll,
                                contentDescription = "Select Files",
                                tint = if (selectionMode) colors.primaryAccent else colors.primaryText,
                            )
                        }
                    }
                    if (RemoteFsSecurityGate.isRemoteMutationsEnabled() &&
                        uiState.selectedGrant?.access == "read_write"
                    ) {
                        IconButton(onClick = { showNewFolderDialog = true }) {
                            Icon(
                                imageVector = Icons.Outlined.CreateNewFolder,
                                contentDescription = "New Folder",
                                tint = colors.primaryAccent,
                            )
                        }
                        IconButton(onClick = { uploadLauncher.launch(arrayOf("*/*")) }) {
                            Icon(
                                imageVector = Icons.Outlined.UploadFile,
                                contentDescription = "Upload File",
                                tint = colors.primaryAccent,
                            )
                        }
                    }
                    IconButton(onClick = onRefresh) {
                        Icon(
                            imageVector = Icons.Outlined.Refresh,
                            contentDescription = "Refresh",
                            tint = colors.primaryText,
                        )
                    }
                }
            }
        }

        if (uiState.selectedGrant != null && (selectionMode || uiState.selectedEntryNames.isNotEmpty())) {
            item {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = colors.selectedSurface,
                    border = BorderStroke(1.dp, colors.primaryAccent.copy(alpha = 0.5f)),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = "${uiState.selectedEntryNames.size} selected",
                            style = MaterialTheme.typography.labelLarge,
                            color = colors.primaryText,
                        )
                        Row {
                            TextButton(onClick = onSelectAllFiles) {
                                Text("All", color = colors.primaryAccent)
                            }
                            if (uiState.selectedEntryNames.isNotEmpty()) {
                                TextButton(
                                    onClick = {
                                        onDownloadSelected()
                                        selectionMode = false
                                    },
                                ) {
                                    Text("Download", color = colors.primaryAccent)
                                }
                            }
                            TextButton(
                                onClick = {
                                    selectionMode = false
                                    onClearSelection()
                                },
                            ) {
                                Text("Cancel", color = colors.secondaryText)
                            }
                        }
                    }
                }
            }
        }

        if (uiState.selectedGrant != null) {
            item {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    BreadcrumbChip(
                        label = "Folders",
                        onClick = { onNavigateBreadcrumb(-1) },
                    )
                    Text("/", color = colors.tertiaryText, style = MaterialTheme.typography.labelMedium)
                    BreadcrumbChip(
                        label = uiState.selectedGrant.name,
                        onClick = { onNavigateBreadcrumb(0) },
                        isCurrent = uiState.currentPath.isEmpty(),
                    )
                    uiState.currentPath.forEachIndexed { idx, segment ->
                        Text("/", color = colors.tertiaryText, style = MaterialTheme.typography.labelMedium)
                        BreadcrumbChip(
                            label = segment,
                            onClick = { onNavigateBreadcrumb(idx + 1) },
                            isCurrent = idx == uiState.currentPath.lastIndex,
                        )
                    }
                }
            }

            item {
                OutlinedTextField(
                    value = uiState.searchQuery,
                    onValueChange = onSearchQueryChange,
                    placeholder = { Text("Search in folder…") },
                    leadingIcon = {
                        Icon(
                            imageVector = Icons.Outlined.Search,
                            contentDescription = null,
                            tint = colors.secondaryText,
                        )
                    },
                    trailingIcon = {
                        if (uiState.searchQuery.isNotEmpty()) {
                            IconButton(onClick = { onSearchQueryChange("") }) {
                                Icon(
                                    imageVector = Icons.Outlined.Close,
                                    contentDescription = "Clear search",
                                    tint = colors.secondaryText,
                                )
                            }
                        }
                    },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        uiState.statusMessage?.let { msg ->
            item {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = colors.selectedSurface,
                    border = BorderStroke(1.dp, colors.primaryAccent.copy(alpha = 0.5f)),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = msg,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.primaryText,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = onClearStatusMessage) {
                            Text("OK", color = colors.primaryAccent)
                        }
                    }
                }
            }
        }

        uiState.errorMessage?.let { err ->
            item {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = colors.elevatedSurface,
                    border = BorderStroke(1.dp, if (uiState.isUnsupported) colors.warning else colors.error),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Text(
                        text = err,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.primaryText,
                        modifier = Modifier.padding(12.dp),
                    )
                }
            }
        }

        if (uiState.isLoading || uiState.isPreviewLoading) {
            item {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    CircularProgressIndicator(color = colors.primaryAccent)
                }
            }
            if (uiState.isLoading) return@LazyColumn
        }

        if (uiState.selectedGrant == null) {
            if (uiState.grants.isEmpty() && uiState.errorMessage == null) {
                item {
                    EmptyStateView(
                        icon = Icons.Outlined.Folder,
                        title = "No Shared Mac Folders",
                        description = "Authorize a folder on ${device.name} to browse its files here.",
                        actionLabel = "Refresh",
                        onAction = onRefresh,
                    )
                }
            } else {
                items(uiState.grants, key = { it.grantId }) { grant ->
                    RemoteGrantCard(
                        grant = grant,
                        onClick = { onOpenGrant(grant) },
                    )
                }
            }
        } else {
            if (uiState.entries.isEmpty() && uiState.errorMessage == null) {
                item {
                    EmptyStateView(
                        icon = Icons.Outlined.Folder,
                        title = if (uiState.searchQuery.isNotEmpty()) "No Matches" else "Folder Is Empty",
                        description = if (uiState.searchQuery.isNotEmpty()) {
                            "No files or folders match \"${uiState.searchQuery}\"."
                        } else {
                            "No files or subfolders in this directory."
                        },
                    )
                }
            } else if (uiState.viewMode == BrowseViewMode.GRID) {
                val rows = uiState.entries.chunked(2)
                items(rows, key = { row -> row.joinToString("|") { "${it.kind}:${it.name}" } }) { rowEntries ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                    ) {
                        rowEntries.forEach { entry ->
                            val thumbKey = "${uiState.selectedGrant.grantId}|${(uiState.currentPath + entry.name).joinToString("/")}"
                            RemoteEntryGridTile(
                                entry = entry,
                                thumbnailBytes = uiState.thumbnails[thumbKey],
                                selectionMode = selectionMode,
                                isSelected = entry.name in uiState.selectedEntryNames,
                                onToggleSelect = { onToggleSelection(entry.name) },
                                onOpenDir = { onOpenDirectory(entry.name) },
                                onPreview = {
                                    if (entry.sizeBytes > RemoteBrowseRepository.PREVIEW_CONFIRM_THRESHOLD_BYTES) {
                                        largePreviewTarget = entry
                                    } else {
                                        onOpenPreview(entry)
                                    }
                                },
                                onDownload = { onDownloadFile(entry) },
                                modifier = Modifier.weight(1f),
                            )
                        }
                        if (rowEntries.size == 1) {
                            Spacer(modifier = Modifier.weight(1f))
                        }
                    }
                }
            } else {
                items(
                    items = uiState.entries,
                    key = { "${it.kind}:${it.name}" },
                ) { entry ->
                    val thumbKey = "${uiState.selectedGrant.grantId}|${(uiState.currentPath + entry.name).joinToString("/")}"
                    val mutationsAllowed = RemoteFsSecurityGate.isRemoteMutationsEnabled()
                    val canRename = mutationsAllowed && entry.canWrite && uiState.selectedGrant.access == "read_write"
                    val canDelete = mutationsAllowed && entry.canDelete && uiState.selectedGrant.allowDelete
                    RemoteEntryRow(
                        entry = entry,
                        thumbnailBytes = uiState.thumbnails[thumbKey],
                        selectionMode = selectionMode,
                        isSelected = entry.name in uiState.selectedEntryNames,
                        canRename = canRename,
                        canDelete = canDelete,
                        onToggleSelect = { onToggleSelection(entry.name) },
                        onOpenDir = { onOpenDirectory(entry.name) },
                        onPreview = {
                            if (entry.sizeBytes > RemoteBrowseRepository.PREVIEW_CONFIRM_THRESHOLD_BYTES) {
                                largePreviewTarget = entry
                            } else {
                                onOpenPreview(entry)
                            }
                        },
                        onDownload = { onDownloadFile(entry) },
                        onRename = {
                            renameTarget = entry
                            renameText = entry.name
                        },
                        onDelete = { deleteTarget = entry },
                    )
                }
            }
            if (uiState.nextCursor != null) {
                item {
                    SecondaryActionButton(
                        label = if (uiState.isLoadingMore) "Loading…" else "Load More",
                        onClick = onLoadMore,
                        enabled = !uiState.isLoadingMore,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }

    if (showNewFolderDialog) {
        AlertDialog(
            onDismissRequest = { showNewFolderDialog = false },
            containerColor = colors.elevatedSurface,
            title = { Text("New Folder", color = colors.primaryText) },
            text = {
                OutlinedTextField(
                    value = newFolderName,
                    onValueChange = { newFolderName = it },
                    label = { Text("Folder name") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onCreateFolder(newFolderName)
                        newFolderName = ""
                        showNewFolderDialog = false
                    },
                ) {
                    Text("Create", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(onClick = { showNewFolderDialog = false }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    renameTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { renameTarget = null },
            containerColor = colors.elevatedSurface,
            title = { Text("Rename", color = colors.primaryText) },
            text = {
                OutlinedTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    label = { Text("New name") },
                    singleLine = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onRenameEntry(target, renameText)
                        renameTarget = null
                    },
                ) {
                    Text("Rename", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(onClick = { renameTarget = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    deleteTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            containerColor = colors.elevatedSurface,
            title = { Text("Delete \"${target.name}\"?", color = colors.primaryText) },
            text = {
                Text(
                    text = if (target.kind == "directory") {
                        "This permanently deletes the empty folder on your Mac."
                    } else {
                        "This permanently deletes the file on your Mac. This cannot be undone."
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onDeleteEntry(target)
                        deleteTarget = null
                    },
                ) {
                    Text("Delete", color = colors.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    largePreviewTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { largePreviewTarget = null },
            containerColor = colors.elevatedSurface,
            title = { Text("Preview Large File?", color = colors.primaryText) },
            text = {
                Text(
                    text = "\"${target.name}\" is ${Formatter.formatShortFileSize(context, target.sizeBytes)}. Previewing downloads it temporarily over Wi-Fi.",
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onOpenPreview(target)
                        largePreviewTarget = null
                    },
                ) {
                    Text("Preview", color = colors.primaryAccent)
                }
            },
            dismissButton = {
                TextButton(onClick = { largePreviewTarget = null }) {
                    Text("Cancel", color = colors.secondaryText)
                }
            },
        )
    }

    val previewEntry = uiState.previewEntry
    val previewFile = uiState.previewFile
    if (previewEntry != null && previewFile != null) {
        RemoteFilePreviewDialog(
            entry = previewEntry,
            file = previewFile,
            onDownload = {
                onDismissPreview()
                onDownloadFile(previewEntry)
            },
            onDismiss = onDismissPreview,
        )
    }
}

@Composable
private fun RemoteEntryGridTile(
    entry: RemoteEntryDto,
    thumbnailBytes: ByteArray?,
    selectionMode: Boolean,
    isSelected: Boolean,
    onToggleSelect: () -> Unit,
    onOpenDir: () -> Unit,
    onPreview: () -> Unit,
    onDownload: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val isDir = entry.kind == "directory"
    val bitmap = remember(thumbnailBytes) {
        thumbnailBytes?.let { bytes ->
            runCatching { BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() }.getOrNull()
        }
    }

    Card(
        modifier = modifier.clickable {
            when {
                isDir -> onOpenDir()
                selectionMode -> onToggleSelect()
                entry.canRead && entry.sizeBytes <= RemoteBrowseRepository.MAX_PREVIEW_BYTES -> onPreview()
            }
        },
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(
            containerColor = if (isSelected) colors.selectedSurface else colors.surface,
        ),
        border = BorderStroke(1.dp, if (isSelected) colors.primaryAccent else colors.border),
    ) {
        Column(
            modifier = Modifier.padding(10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(84.dp)
                    .clip(MaterialTheme.shapes.small)
                    .background(colors.elevatedSurface),
                contentAlignment = Alignment.Center,
            ) {
                if (bitmap != null) {
                    Image(
                        bitmap = bitmap,
                        contentDescription = entry.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(
                        imageVector = remoteEntryIcon(entry),
                        contentDescription = null,
                        tint = if (isDir) colors.mutedGold else colors.secondaryText,
                        modifier = Modifier.size(34.dp),
                    )
                }
                if (selectionMode && !isDir) {
                    Icon(
                        imageVector = if (isSelected) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                        contentDescription = null,
                        tint = if (isSelected) colors.primaryAccent else colors.secondaryText,
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(6.dp)
                            .size(20.dp),
                    )
                }
            }
            Text(
                text = entry.name,
                style = MaterialTheme.typography.bodySmall,
                color = colors.primaryText,
                fontWeight = FontWeight.Medium,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = if (isDir) "Folder" else Formatter.formatShortFileSize(context, entry.sizeBytes),
                    style = MaterialTheme.typography.labelSmall,
                    color = colors.secondaryText,
                )
                if (!isDir && entry.canRead && !selectionMode) {
                    IconButton(onClick = onDownload, modifier = Modifier.size(28.dp)) {
                        Icon(
                            imageVector = Icons.Outlined.Download,
                            contentDescription = "Download ${entry.name}",
                            tint = colors.primaryAccent,
                            modifier = Modifier.size(18.dp),
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun RemoteFilePreviewDialog(
    entry: RemoteEntryDto,
    file: File,
    onDownload: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val lowerMime = entry.mimeType?.lowercase().orEmpty()
    val ext = entry.name.substringAfterLast('.', "").lowercase()
    val isImage = lowerMime.startsWith("image/") || ext in setOf("jpg", "jpeg", "png", "webp", "gif")
    val isText = lowerMime.startsWith("text/") || ext in setOf("txt", "md", "json", "csv", "log", "xml")
    val imageBitmap = remember(file.absolutePath) {
        if (isImage) {
            runCatching { BitmapFactory.decodeFile(file.absolutePath)?.asImageBitmap() }.getOrNull()
        } else {
            null
        }
    }
    val textSnippet = remember(file.absolutePath) {
        if (isText && file.length() <= 64 * 1024L) {
            runCatching { file.readText() }.getOrNull()
        } else {
            null
        }
    }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.elevatedSurface,
        title = {
            Text(
                text = entry.name,
                color = colors.primaryText,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        },
        text = {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                when {
                    imageBitmap != null -> {
                        Image(
                            bitmap = imageBitmap,
                            contentDescription = entry.name,
                            contentScale = ContentScale.Fit,
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 320.dp),
                        )
                    }
                    textSnippet != null -> {
                        Text(
                            text = textSnippet,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.primaryText,
                        )
                    }
                    else -> {
                        Text(
                            text = "Preview is ready (${file.length()} bytes). Save this file to your receiving folder to open it in a dedicated app.",
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.secondaryText,
                        )
                    }
                }
            }
        },
        confirmButton = {
            TextButton(onClick = onDownload) {
                Text("Save Copy", color = colors.primaryAccent)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text("Close", color = colors.secondaryText)
            }
        },
    )
}

@Composable
private fun BreadcrumbChip(
    label: String,
    onClick: () -> Unit,
    isCurrent: Boolean = false,
) {
    val colors = DroidBridgeTheme.colors
    Surface(
        shape = MaterialTheme.shapes.small,
        color = if (isCurrent) colors.selectedSurface else colors.surface,
        border = BorderStroke(1.dp, if (isCurrent) colors.primaryAccent.copy(alpha = 0.5f) else colors.border),
        modifier = Modifier.clickable(onClick = onClick),
    ) {
        Text(
            text = label,
            style = MaterialTheme.typography.labelMedium,
            color = if (isCurrent) colors.primaryAccent else colors.primaryText,
            modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun RemoteGrantCard(
    grant: RemoteGrantDto,
    onClick: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    Card(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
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
                        append(if (grant.access == "read_write") "Read & write" else "Read-only")
                        if (grant.access == "read_write" && grant.allowDelete) {
                            append(" • Delete allowed")
                        }
                    },
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.secondaryText,
                )
            }
        }
    }
}

@Composable
private fun RemoteEntryRow(
    entry: RemoteEntryDto,
    thumbnailBytes: ByteArray?,
    selectionMode: Boolean,
    isSelected: Boolean,
    canRename: Boolean,
    canDelete: Boolean,
    onToggleSelect: () -> Unit,
    onOpenDir: () -> Unit,
    onPreview: () -> Unit,
    onDownload: () -> Unit,
    onRename: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val isDir = entry.kind == "directory"
    var menuExpanded by remember { mutableStateOf(false) }
    val bitmap = remember(thumbnailBytes) {
        thumbnailBytes?.let { bytes ->
            runCatching { BitmapFactory.decodeByteArray(bytes, 0, bytes.size)?.asImageBitmap() }.getOrNull()
        }
    }
    val dateLabel = remember(entry.modifiedAtEpochMs) {
        if (entry.modifiedAtEpochMs > 0L) {
            DateFormat.getDateInstance(DateFormat.SHORT).format(Date(entry.modifiedAtEpochMs))
        } else {
            ""
        }
    }

    Card(
        modifier = Modifier
            .fillMaxWidth()
            .clickable {
                when {
                    isDir -> onOpenDir()
                    selectionMode -> onToggleSelect()
                    entry.canRead && entry.sizeBytes <= RemoteBrowseRepository.MAX_PREVIEW_BYTES -> onPreview()
                }
            },
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(
            containerColor = if (isSelected) colors.selectedSurface else colors.surface,
        ),
        border = BorderStroke(1.dp, if (isSelected) colors.primaryAccent else colors.border),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
        ) {
            if (selectionMode && !isDir) {
                Icon(
                    imageVector = if (isSelected) Icons.Outlined.CheckCircle else Icons.Outlined.RadioButtonUnchecked,
                    contentDescription = null,
                    tint = if (isSelected) colors.primaryAccent else colors.secondaryText,
                    modifier = Modifier.size(22.dp),
                )
            }
            Box(
                modifier = Modifier
                    .size(40.dp)
                    .clip(MaterialTheme.shapes.small)
                    .background(colors.elevatedSurface),
                contentAlignment = Alignment.Center,
            ) {
                if (bitmap != null) {
                    Image(
                        bitmap = bitmap,
                        contentDescription = entry.name,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier.fillMaxSize(),
                    )
                } else {
                    Icon(
                        imageVector = remoteEntryIcon(entry),
                        contentDescription = null,
                        tint = if (isDir) colors.mutedGold else colors.secondaryText,
                    )
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = entry.name,
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.primaryText,
                    fontWeight = FontWeight.Medium,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val meta = buildList {
                    if (!isDir) add(Formatter.formatShortFileSize(context, entry.sizeBytes))
                    if (dateLabel.isNotEmpty()) add(dateLabel)
                }.joinToString(" • ")
                if (meta.isNotEmpty()) {
                    Text(
                        text = meta,
                        style = MaterialTheme.typography.bodySmall,
                        color = colors.secondaryText,
                    )
                }
            }
            if (!isDir && entry.canRead && !selectionMode) {
                IconButton(onClick = onDownload) {
                    Icon(
                        imageVector = Icons.Outlined.Download,
                        contentDescription = "Download ${entry.name}",
                        tint = colors.primaryAccent,
                    )
                }
            }
            if ((!isDir || canRename || canDelete) && !selectionMode) {
                Box {
                    IconButton(onClick = { menuExpanded = true }) {
                        Icon(
                            imageVector = Icons.Outlined.MoreVert,
                            contentDescription = "More actions",
                            tint = colors.secondaryText,
                        )
                    }
                    DropdownMenu(
                        expanded = menuExpanded,
                        onDismissRequest = { menuExpanded = false },
                    ) {
                        if (!isDir && entry.canRead && entry.sizeBytes <= RemoteBrowseRepository.MAX_PREVIEW_BYTES) {
                            DropdownMenuItem(
                                text = { Text("Preview") },
                                onClick = {
                                    menuExpanded = false
                                    onPreview()
                                },
                            )
                        }
                        if (!isDir && entry.canRead) {
                            DropdownMenuItem(
                                text = { Text("Download") },
                                onClick = {
                                    menuExpanded = false
                                    onDownload()
                                },
                            )
                        }
                        if (canRename) {
                            DropdownMenuItem(
                                text = { Text("Rename") },
                                onClick = {
                                    menuExpanded = false
                                    onRename()
                                },
                            )
                        }
                        if (canDelete) {
                            DropdownMenuItem(
                                text = { Text("Delete", color = colors.error) },
                                onClick = {
                                    menuExpanded = false
                                    onDelete()
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

private fun remoteEntryIcon(entry: RemoteEntryDto): ImageVector {
    if (entry.kind == "directory") return Icons.Outlined.Folder
    val mime = entry.mimeType?.lowercase().orEmpty()
    val ext = entry.name.substringAfterLast('.', "").lowercase()
    return when {
        mime.startsWith("image/") || ext in setOf("jpg", "jpeg", "png", "webp", "gif", "heic") -> Icons.Outlined.Image
        mime.startsWith("video/") || ext in setOf("mp4", "mov", "mkv", "avi") -> Icons.Outlined.Movie
        mime.startsWith("audio/") || ext in setOf("mp3", "wav", "flac", "m4a", "aac") -> Icons.Outlined.MusicNote
        mime.startsWith("text/") || ext in setOf("pdf", "doc", "docx", "txt", "md", "csv") -> Icons.Outlined.Description
        else -> Icons.AutoMirrored.Outlined.InsertDriveFile
    }
}
