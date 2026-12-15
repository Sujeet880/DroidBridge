package com.droidbridge.android.ui.screens

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.net.Uri
import android.os.Build
import android.util.Size
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Image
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
import androidx.compose.material.icons.automirrored.outlined.InsertDriveFile
import androidx.compose.material.icons.outlined.Close
import androidx.compose.material.icons.outlined.Description
import androidx.compose.material.icons.outlined.Image
import androidx.compose.material.icons.outlined.LibraryAdd
import androidx.compose.material.icons.outlined.Movie
import androidx.compose.material.icons.outlined.MusicNote
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.produceState
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import com.droidbridge.android.model.PickedFileItem
import com.droidbridge.android.model.formatFileSize
import com.droidbridge.android.ui.SendFilesUiState
import com.droidbridge.android.ui.components.ConnectionIndicator
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import com.droidbridge.android.ui.theme.TabularNumeralStyle

@Composable
fun SendFilesScreen(
    uiState: SendFilesUiState,
    onUrisSelected: (List<Uri>) -> Unit,
    onRemoveFile: (Uri) -> Unit,
    onClearFiles: () -> Unit,
    onDismissError: () -> Unit,
    onChangeDevice: () -> Unit,
    onAddDevice: () -> Unit = {},
    onSendFiles: () -> Unit = {},
    autoOpenPicker: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors

    val singleFileLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri: Uri? ->
        onUrisSelected(listOfNotNull(uri))
    }

    val multiFileLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris: List<Uri> ->
        onUrisSelected(uris)
    }

    var didAutoLaunch by remember { mutableStateOf(false) }
    LaunchedEffect(autoOpenPicker, uiState.pickedFiles.size, uiState.isResolvingShare) {
        if (autoOpenPicker && !didAutoLaunch && uiState.pickedFiles.isEmpty() && !uiState.isResolvingShare) {
            didAutoLaunch = true
            runCatching { multiFileLauncher.launch(arrayOf("*/*")) }
        }
    }

    val knownTotalBytes = remember(uiState.pickedFiles) {
        uiState.pickedFiles.mapNotNull { it.sizeBytes }.sum()
    }
    val hasUnknownSizes = remember(uiState.pickedFiles) {
        uiState.pickedFiles.any { it.sizeBytes == null }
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
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(DroidBridgeSpacing.standard),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = "Destination Mac",
                            style = MaterialTheme.typography.labelMedium,
                            color = colors.secondaryText,
                        )
                        Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                        val device = uiState.selectedDevice
                        if (device != null) {
                            Text(
                                text = device.name,
                                style = MaterialTheme.typography.titleMedium,
                                color = colors.primaryText,
                            )
                            Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                            ConnectionIndicator(
                                state = device.connectionState,
                                statusLabel = device.lastSeenLabel,
                                authStatus = device.authStatus,
                            )
                        } else {
                            Text(
                                text = "No device selected",
                                style = MaterialTheme.typography.titleMedium,
                                color = colors.error,
                            )
                            Text(
                                text = "Pair or connect a Mac to send files.",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.secondaryText,
                            )
                        }
                    }
                    TextButton(
                        onClick = if (uiState.selectedDevice == null) onAddDevice else onChangeDevice,
                    ) {
                        Text(
                            text = if (uiState.selectedDevice == null) "Add Device" else "Change",
                            color = colors.primaryAccent,
                        )
                    }
                }
            }
        }

        if (uiState.errorMessage != null) {
            item {
                Surface(
                    shape = MaterialTheme.shapes.small,
                    color = colors.elevatedSurface,
                    border = BorderStroke(1.dp, colors.error),
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = uiState.errorMessage,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.error,
                            modifier = Modifier.weight(1f),
                        )
                        TextButton(onClick = onDismissError) {
                            Text("Dismiss", color = colors.primaryAccent)
                        }
                    }
                }
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
            ) {
                PrimaryActionButton(
                    label = "Pick Files",
                    icon = Icons.Outlined.LibraryAdd,
                    onClick = {
                        runCatching { multiFileLauncher.launch(arrayOf("*/*")) }
                            .onFailure { onUrisSelected(emptyList()) }
                    },
                    modifier = Modifier.weight(1f),
                )
                SecondaryActionButton(
                    label = "Pick Single",
                    icon = Icons.Outlined.UploadFile,
                    onClick = {
                        runCatching { singleFileLauncher.launch(arrayOf("*/*")) }
                            .onFailure { onUrisSelected(emptyList()) }
                    },
                    modifier = Modifier.weight(1f),
                )
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column {
                    Text(
                        text = "Selected Files (${uiState.pickedFiles.size})",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )
                    if (uiState.pickedFiles.isNotEmpty()) {
                        val sizeSuffix = if (hasUnknownSizes) " + unknown" else ""
                        Text(
                            text = "Total: ${formatFileSize(knownTotalBytes)}$sizeSuffix",
                            style = MaterialTheme.typography.bodySmall.merge(TabularNumeralStyle),
                            color = colors.secondaryText,
                        )
                    }
                }
                if (uiState.pickedFiles.isNotEmpty()) {
                    TextButton(onClick = onClearFiles) {
                        Text("Clear All", color = colors.primaryAccent)
                    }
                }
            }
        }

        if (uiState.pickedFiles.isEmpty() && uiState.isResolvingShare) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.UploadFile,
                    title = "Preparing Shared Files…",
                    description = "Loading selected items for review.",
                )
            }
        } else if (uiState.pickedFiles.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.UploadFile,
                    title = "No Files Selected",
                    description = "Choose one or more files to prepare a transfer batch.",
                )
            }
        } else {
            items(uiState.pickedFiles, key = { it.uri.toString() }) { item ->
                PickedFileRow(
                    item = item,
                    onRemove = { onRemoveFile(item.uri) },
                )
            }
            item {
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                PrimaryActionButton(
                    label = if (uiState.isSubmitting) "Starting…" else "Send Files",
                    icon = Icons.Outlined.UploadFile,
                    enabled = !uiState.isSubmitting &&
                        uiState.selectedDevice?.connectionState == com.droidbridge.android.model.DeviceConnectionState.CONNECTED,
                    onClick = onSendFiles,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun PickedFileRow(
    item: PickedFileItem,
    onRemove: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val isImage = item.mimeType?.startsWith("image/") == true ||
        item.displayName.substringAfterLast('.', "").lowercase() in setOf("jpg", "jpeg", "png", "webp", "heic", "gif")

    val thumbnail by produceState<Bitmap?>(initialValue = null, item.uri, isImage) {
        if (!isImage) {
            value = null
        } else {
            value = withContext(Dispatchers.IO) {
                runCatching {
                    if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q) {
                        context.contentResolver.loadThumbnail(item.uri, Size(96, 96), null)
                    } else {
                        val opts = BitmapFactory.Options().apply { inSampleSize = 4 }
                        context.contentResolver.openInputStream(item.uri)?.use {
                            BitmapFactory.decodeStream(it, null, opts)
                        }
                    }
                }.getOrNull()
            }
        }
    }

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, end = 6.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
        ) {
            Surface(
                shape = MaterialTheme.shapes.small,
                color = colors.elevatedSurface,
                modifier = Modifier.size(40.dp),
            ) {
                val bmp = thumbnail
                if (bmp != null) {
                    Image(
                        bitmap = bmp.asImageBitmap(),
                        contentDescription = null,
                        contentScale = ContentScale.Crop,
                        modifier = Modifier
                            .size(40.dp)
                            .clip(MaterialTheme.shapes.small),
                    )
                } else {
                    Box(contentAlignment = Alignment.Center) {
                        Icon(
                            imageVector = pickedFileIcon(item.displayName, item.mimeType),
                            contentDescription = null,
                            tint = colors.primaryAccent,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = item.displayName,
                    style = MaterialTheme.typography.bodyMedium,
                    color = colors.primaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = formatFileSize(item.sizeBytes),
                    style = MaterialTheme.typography.bodySmall.merge(TabularNumeralStyle),
                    color = colors.secondaryText,
                )
            }
            IconButton(onClick = onRemove) {
                Icon(
                    imageVector = Icons.Outlined.Close,
                    contentDescription = "Remove ${item.displayName}",
                    tint = colors.secondaryText,
                )
            }
        }
    }
}

private fun pickedFileIcon(fileName: String, mimeType: String?) = when {
    mimeType?.startsWith("image/") == true -> Icons.Outlined.Image
    mimeType?.startsWith("video/") == true -> Icons.Outlined.Movie
    mimeType?.startsWith("audio/") == true -> Icons.Outlined.MusicNote
    fileName.substringAfterLast('.', "").lowercase() in setOf("pdf", "txt", "md", "doc", "docx", "csv") ->
        Icons.Outlined.Description
    else -> Icons.AutoMirrored.Outlined.InsertDriveFile
}
