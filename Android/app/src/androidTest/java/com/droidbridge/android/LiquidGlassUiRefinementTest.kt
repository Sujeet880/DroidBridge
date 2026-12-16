package com.droidbridge.android

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.Folder
import androidx.compose.material.icons.outlined.FolderShared
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.getBoundsInRoot
import androidx.compose.ui.test.hasSetTextAction
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithTag
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.performClick
import androidx.compose.ui.test.performTextReplacement
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.height
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.ui.SettingsUiState
import com.droidbridge.android.ui.screens.FileAccessTile
import com.droidbridge.android.ui.screens.HistoryScreen
import com.droidbridge.android.ui.screens.SettingsScreen
import com.droidbridge.android.ui.screens.SettingsShortcutTile
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class LiquidGlassUiRefinementTest {

    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun homeFileAccessTiles_haveExactEqualHeight() {
        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                val colors = DroidBridgeTheme.colors
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(IntrinsicSize.Max),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    FileAccessTile(
                        title = "Browse Mac",
                        subtitle = "Access shared Mac folders",
                        icon = Icons.Outlined.Folder,
                        iconTint = colors.mutedGold,
                        onClick = {},
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .testTag("tile_browse"),
                    )
                    FileAccessTile(
                        title = "Share Phone Folders",
                        subtitle = "Let your Mac browse folders",
                        icon = Icons.Outlined.FolderShared,
                        iconTint = colors.primaryAccent,
                        onClick = {},
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .testTag("tile_share"),
                    )
                }
            }
        }

        val browseBounds = composeRule.onNodeWithTag("tile_browse").getBoundsInRoot()
        val shareBounds = composeRule.onNodeWithTag("tile_share").getBoundsInRoot()
        assertEquals(browseBounds.height.value, shareBounds.height.value, 0.5f)
    }

    @Test
    fun historyScreen_groupsByDateAndSupportsClearConfirmation() {
        var cleared = false
        val records = listOf(
            TransferRecord(
                id = "1",
                fileName = "TodayPhoto.jpg",
                sizeBytes = 2048,
                deviceId = "mac",
                deviceName = "MacBook Air",
                direction = TransferDirection.SENT,
                status = TransferStatus.COMPLETED,
                timestampLabel = "Today, 10:15 AM",
                isSimulated = false,
            ),
            TransferRecord(
                id = "2",
                fileName = "YesterdayDoc.pdf",
                sizeBytes = 4096,
                deviceId = "mac",
                deviceName = "MacBook Air",
                direction = TransferDirection.RECEIVED,
                status = TransferStatus.COMPLETED,
                timestampLabel = "Yesterday, 8:40 PM",
                isSimulated = false,
            ),
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                HistoryScreen(
                    records = records,
                    onClearHistory = { cleared = true },
                    showClearDialog = true,
                    onDismissClearDialog = {},
                )
            }
        }

        composeRule.onNodeWithText("Today").assertIsDisplayed()
        composeRule.onNodeWithText("Yesterday").assertIsDisplayed()
        composeRule.onNodeWithText("10:15 AM").assertIsDisplayed()
        composeRule.onNodeWithText("8:40 PM").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Sent").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Received").assertIsDisplayed()
        composeRule.onNodeWithText("Clear").performClick()
        assertTrue(cleared)
    }

    @Test
    fun historyRow_showsStatusDotSemanticsAndFullStatusInDetails() {
        val records = listOf(
            TransferRecord(
                id = "fail-1",
                fileName = "broken.zip",
                sizeBytes = 512,
                deviceId = "mac",
                deviceName = "MacBook Air",
                direction = TransferDirection.SENT,
                status = TransferStatus.FAILED,
                timestampLabel = "Today, 2:10 PM",
                errorDetail = "Connection lost",
                isSimulated = false,
            ),
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                HistoryScreen(
                    records = records,
                    onClearHistory = {},
                )
            }
        }

        composeRule.onNodeWithContentDescription("Failed").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Sent").assertIsDisplayed()
        composeRule.onNodeWithText("Failed").assertDoesNotExist()
        composeRule.onNodeWithText("broken.zip").performClick()
        composeRule.onNodeWithText("Status: Failed").assertIsDisplayed()
        composeRule.onNodeWithText("Connection lost").assertIsDisplayed()
    }

    @Test
    fun settingsScreen_renameDialogAppearanceSelectorAndAboutModalWork() {
        var savedName = ""
        var selectedMode: ThemeMode? = null
        val state = SettingsUiState(
            localDeviceName = "DroidBridgePhone",
            themeMode = ThemeMode.DARK,
            pairedMacs = listOf(
                MacDevice(
                    id = "mac-1",
                    name = "Pritam's MacBook Air",
                    modelLabel = "MacBook Air",
                    osVersion = "macOS",
                    connectionState = DeviceConnectionState.CONNECTED,
                    lastSeenLabel = "Connected",
                ),
            ),
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                SettingsScreen(
                    uiState = state,
                    onSaveDeviceName = { savedName = it },
                    onSelectThemeMode = { selectedMode = it },
                    onOpenDevices = {},
                )
            }
        }

        // Read-only name shown; edit icon opens Rename Device dialog
        composeRule.onNodeWithText("DroidBridgePhone").assertIsDisplayed()
        composeRule.onNodeWithContentDescription("Edit device name").performClick()
        composeRule.onNodeWithText("Rename Device").assertIsDisplayed()
        composeRule.onNode(hasSetTextAction()).performTextReplacement("Pixel Phone")
        composeRule.onNodeWithText("Save").performClick()
        assertEquals("Pixel Phone", savedName)

        // 3-option Appearance selector
        composeRule.onNodeWithText("Light").performClick()
        assertEquals(ThemeMode.LIGHT, selectedMode)

        // About modal
        composeRule.onNodeWithText("About DroidBridge").performClick()
        composeRule.onNodeWithText("Close").assertIsDisplayed()
    }

    @Test
    fun settingsShortcutTiles_haveExactEqualHeight() {
        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                val colors = DroidBridgeTheme.colors
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(IntrinsicSize.Max),
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    SettingsShortcutTile(
                        title = "Storage Access",
                        subtitle = "2 shared",
                        icon = Icons.Outlined.FolderShared,
                        iconTint = colors.primaryAccent,
                        onClick = {},
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .testTag("settings_storage"),
                    )
                    SettingsShortcutTile(
                        title = "Trusted Devices",
                        subtitle = "1 paired",
                        icon = Icons.Outlined.LaptopMac,
                        iconTint = colors.mutedGold,
                        onClick = {},
                        modifier = Modifier
                            .weight(1f)
                            .fillMaxHeight()
                            .testTag("settings_devices"),
                    )
                }
            }
        }

        val storageBounds = composeRule.onNodeWithTag("settings_storage").getBoundsInRoot()
        val devicesBounds = composeRule.onNodeWithTag("settings_devices").getBoundsInRoot()
        assertEquals(storageBounds.height.value, devicesBounds.height.value, 0.5f)
    }
}
