package com.droidbridge.android.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.FilterChip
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
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.dp
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.HistoryRow
import com.droidbridge.android.ui.components.SimulatedBadge

private enum class HistoryFilter(val label: String) {
    ALL("All"),
    SENT("Sent"),
    RECEIVED("Received"),
}

@Composable
fun HistoryScreen(
    records: List<TransferRecord>,
    isDemoModeEnabled: Boolean,
    onClearHistory: () -> Unit,
    onRestoreSampleHistory: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var filter by remember { mutableStateOf(HistoryFilter.ALL) }

    val filtered = remember(records, filter) {
        when (filter) {
            HistoryFilter.ALL -> records
            HistoryFilter.SENT -> records.filter { it.direction == TransferDirection.SENT }
            HistoryFilter.RECEIVED -> records.filter { it.direction == TransferDirection.RECEIVED }
        }
    }

    LazyColumn(
        modifier = modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        item {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = "Transfer History",
                            style = MaterialTheme.typography.titleMedium,
                            fontWeight = FontWeight.SemiBold,
                        )
                        if (isDemoModeEnabled) {
                            SimulatedBadge()
                        }
                    }
                    if (isDemoModeEnabled && records.isNotEmpty()) {
                        TextButton(onClick = onClearHistory) {
                            Text("Clear")
                        }
                    }
                }

                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    HistoryFilter.entries.forEach { option ->
                        FilterChip(
                            selected = filter == option,
                            onClick = { filter = option },
                            label = { Text(option.label) },
                        )
                    }
                }
            }
        }

        if (filtered.isEmpty()) {
            item {
                EmptyStateView(
                    icon = Icons.Outlined.History,
                    title = "No Transfer History",
                    description = "Completed, failed, and cancelled transfers appear here.",
                    actionLabel = if (isDemoModeEnabled && records.isEmpty()) "Restore Sample History" else null,
                    onAction = if (isDemoModeEnabled && records.isEmpty()) onRestoreSampleHistory else null,
                )
            }
        } else {
            items(filtered, key = { it.id }) { record ->
                HistoryRow(record = record)
            }
        }
    }
}
