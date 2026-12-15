package com.droidbridge.android.ui.screens

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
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
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.Send
import androidx.compose.material.icons.automirrored.outlined.TextSnippet
import androidx.compose.material.icons.outlined.Check
import androidx.compose.material.icons.outlined.Clear
import androidx.compose.material.icons.outlined.ContentCopy
import androidx.compose.material.icons.outlined.ContentPaste
import androidx.compose.material.icons.outlined.DeleteOutline
import androidx.compose.material.icons.outlined.ExpandLess
import androidx.compose.material.icons.outlined.ExpandMore
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TextField
import androidx.compose.material3.TextFieldDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import com.droidbridge.android.data.textbridge.ReceivedTextRecord
import com.droidbridge.android.data.textbridge.SentTextRecord
import com.droidbridge.android.data.textbridge.SentTextStatus
import com.droidbridge.android.data.textbridge.TextBridgeValidation
import com.droidbridge.android.ui.TextBridgeUiState
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.LiquidGlassSurface
import com.droidbridge.android.ui.components.SageCapsuleButton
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
            if (uiState.connectedMacs.isEmpty()) {
                LiquidGlassSurface(
                    cornerRadius = 20.dp,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Box(modifier = Modifier.padding(DroidBridgeSpacing.standard)) {
                        EmptyStateView(
                            icon = Icons.Outlined.LaptopMac,
                            title = "No Connected Mac",
                            description = "Connect to a paired MacBook over Wi-Fi to send and receive text.",
                            actionLabel = "Open Devices",
                            onAction = onOpenDevices,
                        )
                    }
                }
            } else {
                LiquidGlassSurface(
                    cornerRadius = 18.dp,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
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
                                    leadingIcon = {
                                        Icon(
                                            imageVector = Icons.Outlined.LaptopMac,
                                            contentDescription = null,
                                            modifier = Modifier.size(16.dp),
                                        )
                                    },
                                    colors = FilterChipDefaults.filterChipColors(
                                        selectedContainerColor = colors.selectedSurface,
                                        selectedLabelColor = colors.primaryAccent,
                                        selectedLeadingIconColor = colors.primaryAccent,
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
                }
            }
        }

        item {
            LiquidGlassSurface(
                cornerRadius = 22.dp,
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    TextField(
                        value = uiState.draftText,
                        onValueChange = onDraftChange,
                        modifier = Modifier.fillMaxWidth(),
                        minLines = 3,
                        maxLines = 8,
                        placeholder = {
                            Text(
                                text = "Type a message to send to your Mac…",
                                color = colors.tertiaryText,
                            )
                        },
                        colors = TextFieldDefaults.colors(
                            focusedContainerColor = Color.Transparent,
                            unfocusedContainerColor = Color.Transparent,
                            focusedIndicatorColor = Color.Transparent,
                            unfocusedIndicatorColor = Color.Transparent,
                            focusedTextColor = colors.primaryText,
                            unfocusedTextColor = colors.primaryText,
                            cursorColor = colors.primaryAccent,
                        ),
                    )

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.SpaceBetween,
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            SecondaryActionButton(
                                label = "Paste",
                                icon = Icons.Outlined.ContentPaste,
                                onClick = {
                                    val pasted = readClipboardText(context)
                                    if (!pasted.isNullOrEmpty()) {
                                        onDraftChange(pasted)
                                    }
                                },
                            )
                            if (uiState.draftText.isNotEmpty()) {
                                IconButton(onClick = onClearDraft) {
                                    Icon(
                                        imageVector = Icons.Outlined.Clear,
                                        contentDescription = "Clear draft",
                                        tint = colors.secondaryText,
                                    )
                                }
                            }
                        }

                        SageCapsuleButton(
                            label = if (uiState.isSending) "Sending…" else "Send",
                            icon = Icons.AutoMirrored.Outlined.Send,
                            onClick = onSendText,
                            enabled = !uiState.isSending &&
                                selectedMac != null &&
                                selectedMac.supportsTextBridge &&
                                uiState.draftText.trim().isNotEmpty() &&
                                uiState.utf8Bytes <= TextBridgeValidation.MAX_UTF8_BYTES,
                        )
                    }

                    if (uiState.utf8Bytes > 0) {
                        val limitExceeded = uiState.utf8Bytes > TextBridgeValidation.MAX_UTF8_BYTES
                        Text(
                            text = "${uiState.utf8Bytes} / 65,536 bytes",
                            style = MaterialTheme.typography.labelSmall,
                            color = if (limitExceeded) colors.error else colors.tertiaryText,
                        )
                    }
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
            items(uiState.sentMessages.take(5), key = { "sent-${it.pairId}-${it.messageId}" }) { sent ->
                SentTextBubble(record = sent)
            }
        }

        item {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = "Received (${uiState.receivedMessages.size})",
                    style = MaterialTheme.typography.titleSmall,
                    color = colors.secondaryText,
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
                LiquidGlassSurface(
                    cornerRadius = 20.dp,
                    modifier = Modifier.fillMaxWidth(),
                ) {
                    Box(modifier = Modifier.padding(DroidBridgeSpacing.standard)) {
                        EmptyStateView(
                            icon = Icons.AutoMirrored.Outlined.TextSnippet,
                            title = "No Received Text",
                            description = "Text sent from your connected MacBook appears here in memory only.",
                        )
                    }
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
private fun SentTextBubble(record: SentTextRecord) {
    val colors = DroidBridgeTheme.colors
    val timeText = remember(record.createdAtEpochMs) {
        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(record.createdAtEpochMs))
    }
    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.End,
    ) {
        val bubbleBg = when (record.status) {
            SentTextStatus.FAILED -> colors.error.copy(alpha = 0.2f)
            else -> colors.primaryAccent
        }
        val bubbleText = when (record.status) {
            SentTextStatus.FAILED -> colors.error
            else -> colors.onPrimary
        }
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(18.dp))
                .background(bubbleBg)
                .padding(horizontal = 14.dp, vertical = 10.dp),
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = record.text,
                    style = MaterialTheme.typography.bodyMedium,
                    color = bubbleText,
                    maxLines = 4,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = timeText,
                        style = MaterialTheme.typography.labelSmall,
                        color = bubbleText.copy(alpha = 0.78f),
                    )
                    if (record.status == SentTextStatus.DELIVERED) {
                        Icon(
                            imageVector = Icons.Outlined.Check,
                            contentDescription = "Delivered",
                            tint = bubbleText,
                            modifier = Modifier.size(14.dp),
                        )
                    } else if (record.status == SentTextStatus.SENDING) {
                        Text(
                            text = "Sending…",
                            style = MaterialTheme.typography.labelSmall,
                            color = bubbleText.copy(alpha = 0.78f),
                        )
                    }
                }
            }
        }
        record.errorMessage?.let { err ->
            Text(
                text = err,
                style = MaterialTheme.typography.bodySmall,
                color = colors.error,
                modifier = Modifier.padding(top = 4.dp),
            )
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

    LiquidGlassSurface(
        cornerRadius = 18.dp,
        modifier = Modifier.fillMaxWidth(),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    modifier = Modifier.weight(1f),
                ) {
                    Icon(
                        imageVector = Icons.Outlined.LaptopMac,
                        contentDescription = null,
                        tint = colors.secondaryText,
                        modifier = Modifier.size(16.dp),
                    )
                    Text(
                        text = "${record.senderName} • $timeText",
                        style = MaterialTheme.typography.labelMedium,
                        color = colors.secondaryText,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                IconButton(onClick = onDelete, modifier = Modifier.size(32.dp)) {
                    Icon(
                        imageVector = Icons.Outlined.DeleteOutline,
                        contentDescription = "Delete message",
                        tint = colors.tertiaryText,
                        modifier = Modifier.size(18.dp),
                    )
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
