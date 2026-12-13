package com.droidbridge.android.ui.screens

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.History
import androidx.compose.material3.FilterChip
import androidx.compose.material3.FilterChipDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.HistoryRow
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
    modifier: Modifier = Modifier,
) {
    val colors = DroidBridgeTheme.colors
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
        contentPadding = PaddingValues(DroidBridgeSpacing.standard),
        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
    ) {
        if (records.isNotEmpty()) {
            item {
                Column(verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related)) {
                    Row(horizontalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related)) {
                        HistoryFilter.entries.forEach { option ->
                            FilterChip(
                                selected = filter == option,
                                onClick = { filter = option },
                                label = { Text(option.label) },
                                colors = FilterChipDefaults.filterChipColors(
                                    selectedContainerColor = colors.selectedSurface,
                                    selectedLabelColor = colors.primaryAccent,
                                ),
                            )
                        }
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
            items(filtered, key = { it.id }) { record ->
                HistoryRow(record = record)
            }
        }
    }
}
