package com.droidbridge.android.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.TextSnippet
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material3.Card
import androidx.compose.material3.CardDefaults
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.data.textbridge.ReceivedTextRecord
import com.droidbridge.android.data.textbridge.SentTextRecord
import com.droidbridge.android.data.textbridge.SentTextStatus
import com.droidbridge.android.data.textbridge.TextBridgeValidation
import com.droidbridge.android.ui.TextBridgeUiState
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import java.text.DateFormat
import java.util.Date

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun TextBridgeScreen(
    uiState: TextBridgeUiState,
    onSelectMac: (String) -> Unit,
    onDraftChange: (String) -> Unit,
    onClearDraft: () -> Unit,
    onSendText: () -> Unit,
    onDeleteReceived: (pairId: String, messageId: String) -> Unit,
    onClearAllReceived: () -> Unit,
    onOpenDevices: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val context = LocalContext.current
    val expandedMap = remember { mutableStateMapOf<String, Boolean>() }
    val selectedMac = uiState.selectedMac

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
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
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(DroidBridgeSpacing.standard),
                    verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                ) {
                    Text(
                        text = "Send Text",
                        style = MaterialTheme.typography.titleMedium,
                        color = colors.primaryText,
                    )

                    if (uiState.connectedMacs.isEmpty()) {
                        EmptyStateView(
                            icon = Icons.Outlined.LaptopMac,
                            title = "No Connected Mac",
                            description = "Connect to a paired MacBook over Wi-Fi to send and receive text.",
                            actionLabel = "Open Devices",
                            onAction = onOpenDevices,
                        )
                    } else {
                        FlowRow(
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            uiState.connectedMacs.forEach { mac ->
                                val selected = selectedMac?.id.equals(mac.id, ignoreCase = true)
                                FilterChip(
                                    selected = selected,
                                    onClick = { onSelectMac(mac.id) },
                                    label = { Text(mac.name) },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = colors.primaryAccent.copy(alpha = 0.2f),
                                        selectedLabelColor = colors.primaryText,
                                    ),
                                )
                            }
                        }

                        if (selectedMac != null && !selectedMac.supportsTextBridge) {
                            Text(
                                text = "${selectedMac.name} has not enabled Text Bridge yet.",
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.mutedGold,
                            )
                        }
                    }

                    OutlinedTextField(
                        value = uiState.draftText,
                        onValueChange = onDraftChange,
                        modifier = Modifier.fillMaxWidth(),
                        minLines = 4,
                        maxLines = 8,
                        label = { Text("Plain text, URL, code, or Unicode") },
                        supportingText = {
                            val limitExceeded = uiState.utf8Bytes > TextBridgeValidation.MAX_UTF8_BYTES
                            Text(
                                text = "${uiState.utf8Bytes} / 65,536 bytes",
                                color = if (limitExceeded) colors.error else colors.secondaryText,
                            )
                        },
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                    ) {
                        SecondaryActionButton(
                            label = "Paste",
                            icon = Icons.Outlined.ContentPaste,
                            onClick = {
                                val pasted = readClipboardText(context)
                                if (!pasted.isNullOrEmpty()) {
                                    onDraftChange(pasted)
                                }
                            },
                            modifier = Modifier.weight(1f),
                        )
                        SecondaryActionButton(
                            label = "Clear",
                            icon = Icons.Outlined.Clear,
                            onClick = onClearDraft,
                            enabled = uiState.draftText.isNotEmpty(),
                            modifier = Modifier.weight(1f),
                        )
                    }

                    PrimaryActionButton(
                        label = if (uiState.isSending) "Sending…" else "Send Text",
                        icon = Icons.AutoMirrored.Outlined.Send,
                        onClick = onSendText,
                        enabled = !uiState.isSending &&
                            selectedMac != null &&
                            selectedMac.supportsTextBridge &&
                            uiState.draftText.trim().isNotEmpty() &&
                            uiState.utf8Bytes <= TextBridgeValidation.MAX_UTF8_BYTES,
                        modifier = Modifier.fillMaxWidth(),
                    )

                    uiState.errorMessage?.let { err ->
                        Text(
                            text = err,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.error,
                        )
                    }
                    uiState.statusBanner?.let { banner ->
                        Text(
                            text = banner,
                            style = MaterialTheme.typography.bodySmall,
                            color = colors.primaryAccent,
                        )
                    }
                }
            }
        }

        if (uiState.sentMessages.isNotEmpty()) {
            item {
                Text(
                    text = "Recent Sent",
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.secondaryText,
                )
            }
            items(uiState.sentMessages.take(5), key = { "sent-${it.pairId}-${it.messageId}" }) { sent ->
                SentTextStatusCard(record = sent)
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Received Text (${uiState.receivedMessages.size})",
                    style = MaterialTheme.typography.titleMedium,
                    color = colors.primaryText,
                )
                if (uiState.receivedMessages.isNotEmpty()) {
                    TextButton(onClick = onClearAllReceived) {
                        Text("Clear All", color = colors.error)
                    }
                }
            }
        }

        if (uiState.receivedMessages.isEmpty()) {
            item {
                Card(
                    modifier = Modifier.fillMaxWidth(),
                    shape = MaterialTheme.shapes.large,
                    colors = CardDefaults.cardColors(containerColor = colors.surface),
                    border = BorderStroke(1.dp, colors.border),
                ) {
                    EmptyStateView(
                        icon = Icons.AutoMirrored.Outlined.TextSnippet,
                        title = "No Received Text",
                        description = "Text sent from your connected MacBook appears here in memory only.",
                    )
                }
            }
        } else {
            items(
                uiState.receivedMessages,
                key = { "rx-${it.pairId}-${it.messageId}" },
            ) { msg ->
                val key = "${msg.pairId}::${msg.messageId}"
                val expanded = expandedMap[key] == true
                ReceivedTextCard(
                    record = msg,
                    expanded = expanded,
                    onToggleExpand = { expandedMap[key] = !expanded },
                    onCopy = { copyTextToClipboard(context, msg.text) },
                    onDelete = { onDeleteReceived(msg.pairId, msg.messageId) },
                )
            }
        }
    }
}

@Composable
private fun SentTextStatusCard(record: SentTextRecord) {
    val colors = DroidBridgeTheme.colors
    val statusLabel = when (record.status) {
        SentTextStatus.SENDING -> "Sending"
        SentTextStatus.DELIVERED -> "Delivered"
        SentTextStatus.FAILED -> "Failed"
    }
    val statusColor = when (record.status) {
        SentTextStatus.SENDING -> colors.mutedGold
        SentTextStatus.DELIVERED -> colors.primaryAccent
        SentTextStatus.FAILED -> colors.error
    }
    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.medium,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(DroidBridgeSpacing.component),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = record.macDisplayName,
                    style = MaterialTheme.typography.labelMedium,
                    color = colors.secondaryText,
                )
                Text(
                    text = statusLabel,
                    style = MaterialTheme.typography.labelMedium,
                    color = statusColor,
                )
            }
            Text(
                text = record.text,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.primaryText,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            record.errorMessage?.let { err ->
                Text(
                    text = err,
                    style = MaterialTheme.typography.bodySmall,
                    color = colors.error,
                )
            }
        }
    }
}

@Composable
private fun ReceivedTextCard(
    record: ReceivedTextRecord,
    expanded: Boolean,
    onToggleExpand: () -> Unit,
    onCopy: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = DroidBridgeTheme.colors
    val timeText = remember(record.receivedAtEpochMs) {
        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(record.receivedAtEpochMs))
    }
    val isLongMessage = record.text.length > 160 || record.text.count { it == '\n' } >= 3

    Card(
        modifier = Modifier.fillMaxWidth(),
        shape = MaterialTheme.shapes.large,
        colors = CardDefaults.cardColors(containerColor = colors.surface),
        border = BorderStroke(1.dp, colors.border),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(DroidBridgeSpacing.standard),
            verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.compact),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = record.senderName,
                        style = MaterialTheme.typography.titleSmall,
                        color = colors.primaryText,
                    )
                    Text(
                        text = timeText,
                        style = MaterialTheme.typography.labelSmall,
                        color = colors.secondaryText,
                    )
                }
                Row(verticalAlignment = Alignment.CenterVertically) {
                    IconButton(onClick = onCopy) {
                        Icon(
                            imageVector = Icons.Outlined.ContentCopy,
                            contentDescription = "Copy text",
                            tint = colors.primaryAccent,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                    IconButton(onClick = onDelete) {
                        Icon(
                            imageVector = Icons.Outlined.DeleteOutline,
                            contentDescription = "Delete message",
                            tint = colors.secondaryText,
                            modifier = Modifier.size(20.dp),
                        )
                    }
                }
            }

            Text(
                text = record.text,
                style = MaterialTheme.typography.bodyMedium,
                color = colors.primaryText,
                maxLines = if (expanded) Int.MAX_VALUE else 4,
                overflow = TextOverflow.Ellipsis,
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SecondaryActionButton(
                    label = "Copy",
                    icon = Icons.Outlined.ContentCopy,
                    onClick = onCopy,
                )
                if (isLongMessage) {
                    TextButton(onClick = onToggleExpand) {
                        Icon(
                            imageVector = if (expanded) Icons.Outlined.ExpandLess else Icons.Outlined.ExpandMore,
                            contentDescription = null,
                            tint = colors.primaryAccent,
                        )
                        Text(
                            text = if (expanded) "Show Less" else "Show More",
                            color = colors.primaryAccent,
                        )
                    }
                }
            }
        }
    }
}

private fun readClipboardText(context: Context): String? {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return null
    val clip = clipboard.primaryClip ?: return null
    if (clip.itemCount == 0) return null
    return clip.getItemAt(0).coerceToText(context)?.toString()
}

private fun copyTextToClipboard(context: Context, text: String) {
    val clipboard = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
    clipboard.setPrimaryClip(ClipData.newPlainText("DroidBridge Text", text))
}
