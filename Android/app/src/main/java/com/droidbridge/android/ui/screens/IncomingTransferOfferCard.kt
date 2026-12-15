package com.droidbridge.android.ui.screens

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import android.os.Build
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.formatFileSize
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import com.droidbridge.android.ui.theme.TabularNumeralStyle

data class IncomingFileSummary(
    val name: String,
    val sizeBytes: Long,
)

data class IncomingTransferOfferUi(
    val transferId: String,
    val senderName: String,
    val files: List<IncomingFileSummary>,
) {
    val totalBytes: Long
        get() = files.sumOf { it.sizeBytes.coerceAtLeast(0L) }
}

enum class ReceivingDestinationMode {
    MEDIA_STORE_DOWNLOADS,
    SAF_TREE,
}

object SafDestinationHelper {
    fun hasValidPersistedTreePermission(
        contentResolver: ContentResolver,
        treeUriString: String?,
    ): Boolean {
        if (treeUriString.isNullOrBlank()) return false
        val target = runCatching { Uri.parse(treeUriString) }.getOrNull() ?: return false
        return contentResolver.persistedUriPermissions.any { perm ->
            perm.uri == target && perm.isReadPermission && perm.isWritePermission
        }
    }
}

/**
 * Reusable incoming transfer offer card requiring explicit Accept or Reject.
 * Supports MediaStore Downloads (API 29+) and user-authorized SAF folder selection (API 26+).
 */
@Composable
fun IncomingTransferOfferCard(
    offer: IncomingTransferOfferUi,
    selectedSafTreeUri: String?,
    onSafFolderSelected: (Uri) -> Unit,
    onAccept: (ReceivingDestinationMode) -> Unit,
    onReject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val supportsMediaStore = Build.VERSION.SDK_INT >= Build.VERSION_CODES.Q
    val hasValidSaf = SafDestinationHelper.hasValidPersistedTreePermission(
        context.contentResolver,
        selectedSafTreeUri,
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

    val destinationMode = if (!supportsMediaStore || hasValidSaf) {
        ReceivingDestinationMode.SAF_TREE
    } else {
        ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS
    }
    val canAccept = destinationMode == ReceivingDestinationMode.MEDIA_STORE_DOWNLOADS || hasValidSaf
    var expanded by remember(offer.transferId) { mutableStateOf(false) }

    Card(
        modifier = modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(
            modifier = Modifier.padding(DroidBridgeSpacing.standard),
            verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
        ) {
            Text(
                text = "Incoming files from ${offer.senderName}",
                style = MaterialTheme.typography.titleMedium,
                color = colors.primaryText,
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                val summaryTitle = if (offer.files.size == 1) {
                    offer.files.first().name
                } else {
                    "${offer.files.size} files"
                }
                Text(
                    text = "$summaryTitle • ${formatFileSize(offer.totalBytes)}",
                    style = MaterialTheme.typography.bodySmall.merge(TabularNumeralStyle),
                    color = colors.secondaryText,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (offer.files.size > 1) {
                    TextButton(onClick = { expanded = !expanded }) {
                        Text(
                            text = if (expanded) "Hide" else "Details",
                            color = colors.primaryAccent,
                        )
                    }
                }
            }

            if (expanded && offer.files.size > 1) {
                Column(verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.compact)) {
                    offer.files.take(5).forEach { file ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = file.name,
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.primaryText,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = formatFileSize(file.sizeBytes),
                                style = MaterialTheme.typography.bodySmall.merge(TabularNumeralStyle),
                                color = colors.secondaryText,
                            )
                        }
                    }
                    if (offer.files.size > 5) {
                        Text(
                            text = "+${offer.files.size - 5} more file(s)",
                            style = MaterialTheme.typography.labelSmall,
                            color = colors.tertiaryText,
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = "Save to",
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.secondaryText,
                    )
                    Text(
                        text = when {
                            hasValidSaf -> "Authorized folder"
                            supportsMediaStore -> "Downloads/DroidBridge"
                            else -> "Choose a destination folder"
                        },
                        style = MaterialTheme.typography.bodySmall,
                        color = if (canAccept) colors.primaryText else colors.warning,
                    )
                }
                TextButton(onClick = { folderPickerLauncher.launch(null) }) {
                    Text("Change", color = colors.primaryAccent)
                }
            }

            Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
            ) {
                SecondaryActionButton(
                    label = "Decline",
                    onClick = onReject,
                    modifier = Modifier.weight(1f),
                )
                PrimaryActionButton(
                    label = "Accept",
                    icon = Icons.Outlined.FolderOpen,
                    enabled = canAccept,
                    onClick = { onAccept(destinationMode) },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}
