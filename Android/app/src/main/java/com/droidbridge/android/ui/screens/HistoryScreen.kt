package com.droidbridge.android.ui.screens

import android.content.ContentResolver
import android.content.Intent
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.HistoryDateGrouping
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.model.formatFileSize
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.HistoryRow
import com.droidbridge.android.ui.components.LiquidGlassSurface
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme

private enum class HistoryFilter(val label: String) {
    ALL("All"),
    SENT("Sent"),
    RECEIVED("Received"),
}

@Composable
fun HistoryScreen(
    records: List<TransferRecord>,
    onClearHistory: () -> Unit,
    showClearDialog: Boolean = false,
    onDismissClearDialog: () -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    var filter by remember { mutableStateOf(HistoryFilter.ALL) }
    var detailRecord by remember { mutableStateOf<TransferRecord?>(null) }

    detailRecord?.let { rec ->
        val canOpen = rec.direction == TransferDirection.RECEIVED &&
            rec.status == TransferStatus.COMPLETED &&
            !rec.destinationUri.isNullOrBlank() &&
            runCatching { Uri.parse(rec.destinationUri) }.getOrNull()?.let {
                ContentResolver.SCHEME_CONTENT.equals(it.scheme, ignoreCase = true)
            } == true
        AlertDialog(
            onDismissRequest = { detailRecord = null },
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text(rec.fileName) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text("Direction: ${if (rec.direction == TransferDirection.SENT) "Sent" else "Received"}")
                    Text("Mac: ${rec.deviceName}")
                    Text("Size: ${formatFileSize(rec.sizeBytes)}")
                    Text("Time: ${rec.timestampLabel}")
                    Text("Status: ${rec.status.name.lowercase().replaceFirstChar { it.uppercase() }}")
                    rec.errorDetail?.takeIf { it.isNotBlank() }?.let { err ->
                        Text(err, color = colors.error)
                    }
                }
            },
            confirmButton = {
                if (canOpen) {
                    TextButton(
                        onClick = {
                            val parsed = Uri.parse(rec.destinationUri)
                            val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                                setDataAndType(parsed, context.contentResolver.getType(parsed) ?: "*/*")
                                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                            }
                            runCatching { context.startActivity(viewIntent) }
                            detailRecord = null
                        },
                    ) {
                        Text("Open File", color = colors.primaryAccent)
                    }
                } else {
                    TextButton(onClick = { detailRecord = null }) {
                        Text("Close", color = colors.primaryAccent)
                    }
                }
            },
            dismissButton = if (canOpen) {
                {
                    TextButton(onClick = { detailRecord = null }) {
                        Text("Close", color = colors.secondaryText)
                    }
                }
            } else {
                null
            },
        )
    }

    if (showClearDialog) {
        AlertDialog(
            onDismissRequest = onDismissClearDialog,
            containerColor = colors.elevatedSurface,
            titleContentColor = colors.primaryText,
            textContentColor = colors.secondaryText,
            title = { Text("Clear transfer history?") },
            text = {
                Text("This clears your transfer log only. Files saved on your device will not be deleted.")
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        onClearHistory()
                        onDismissClearDialog()
                    },
                ) {
                    Text("Clear", color = colors.error)
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissClearDialog) {
                    Text("Cancel", color = colors.primaryAccent)
                }
            },
        )
    }

    val filtered = remember(records, filter) {
        when (filter) {
            HistoryFilter.ALL -> records
            HistoryFilter.SENT -> records.filter { it.direction == TransferDirection.SENT }
            HistoryFilter.RECEIVED -> records.filter { it.direction == TransferDirection.RECEIVED }
        }
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = DroidBridgeSpacing.standard, end = DroidBridgeSpacing.standard, top = 12.dp, bottom = 24.dp),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
    ) {
        if (records.isNotEmpty()) {
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    HistoryFilter.entries.forEach { option ->
                        FilterChip(
                            selected = filter == option,
                            onClick = { filter = option },
                            label = { Text(option.label) },
                            shape = RoundedCornerShape(50.dp),
                            colors = FilterChipDefaults.filterChipColors(
                                selectedContainerColor = colors.primaryAccent,
                                selectedLabelColor = colors.background,
                                containerColor = colors.elevatedSurface,
                                labelColor = colors.secondaryText,
                            ),
                            border = FilterChipDefaults.filterChipBorder(
                                enabled = true,
                                selected = filter == option,
                                borderColor = colors.border,
                                selectedBorderColor = colors.strongAccent,
                            ),
                        )
                    }
                }
            }
        }

        if (filtered.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.History,
                    title = "No Transfers Yet",
                    description = "Completed and cancelled file transfers will appear here.",
                )
            }
        } else {
            val grouped = filtered.groupBy { record ->
                HistoryDateGrouping.format(record).dateGroupLabel
            }
            grouped.forEach { (dateLabel, dateRecords) ->
                item(key = "header-$dateLabel") {
                    Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                    Text(
                        text = dateLabel,
                        style = MaterialTheme.typography.labelLarge,
                        color = colors.secondaryText,
                    )
                }
                item(key = "group-$dateLabel") {
                    LiquidGlassSurface(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 20.dp,
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            dateRecords.forEachIndexed { index, record ->
                                if (index > 0) {
                                    HorizontalDivider(
                                        color = colors.border.copy(alpha = 0.55f),
                                        modifier = Modifier.padding(horizontal = 14.dp),
                                    )
                                }
                                val authorizedOpen: (() -> Unit)? = remember(record) {
                                    val uriStr = record.destinationUri
                                    if (record.direction == TransferDirection.RECEIVED &&
                                        record.status == TransferStatus.COMPLETED &&
                                        !uriStr.isNullOrBlank()
                                    ) {
                                        val parsed = runCatching { Uri.parse(uriStr) }.getOrNull()
                                        if (parsed != null && ContentResolver.SCHEME_CONTENT.equals(parsed.scheme, ignoreCase = true)) {
                                            {
                                                val viewIntent = Intent(Intent.ACTION_VIEW).apply {
                                                    setDataAndType(parsed, context.contentResolver.getType(parsed) ?: "*/*")
                                                    addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
                                                }
                                                runCatching { context.startActivity(viewIntent) }
                                            }
                                        } else {
                                            null
                                        }
                                    } else {
                                        null
                                    }
                                }
                                HistoryRow(
                                    record = record,
                                    onOpenFile = authorizedOpen,
                                    onClick = { detailRecord = record },
                                    embedded = true,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
