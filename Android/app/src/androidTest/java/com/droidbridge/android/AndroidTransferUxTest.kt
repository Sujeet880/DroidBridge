package com.droidbridge.android

import android.net.Uri
import androidx.compose.foundation.layout.Column
import androidx.compose.ui.test.assertIsDisplayed
import androidx.compose.ui.test.assertIsEnabled
import androidx.compose.ui.test.assertIsNotEnabled
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.test.onAllNodesWithText
import androidx.compose.ui.test.onNodeWithContentDescription
import androidx.compose.ui.test.onNodeWithText
import androidx.compose.ui.test.onLast
import androidx.compose.ui.test.performClick
import com.droidbridge.android.model.ActiveTransfer
import com.droidbridge.android.model.DeviceConnectionState
import com.droidbridge.android.model.MacDevice
import com.droidbridge.android.model.PickedFileItem
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.model.TransferDirection
import com.droidbridge.android.model.TransferRecord
import com.droidbridge.android.model.TransferStatus
import com.droidbridge.android.ui.SendFilesUiState
import com.droidbridge.android.ui.components.TransferProgressCard
import com.droidbridge.android.ui.screens.HistoryScreen
import com.droidbridge.android.ui.screens.IncomingFileSummary
import com.droidbridge.android.ui.screens.IncomingTransferOfferCard
import com.droidbridge.android.ui.screens.IncomingTransferOfferUi
import com.droidbridge.android.ui.screens.SendFilesScreen
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import org.junit.Assert.assertEquals
import org.junit.Assert.assertTrue
import org.junit.Rule
import org.junit.Test

class AndroidTransferUxTest {

    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun sendFilesScreen_displaysTotalBatchSizeRemoveAndClearAll() {
        val uri1 = Uri.parse("content://example/1")
        val uri2 = Uri.parse("content://example/2")
        var removedUri: Uri? = null
        var cleared = false

        val state = SendFilesUiState(
            selectedDevice = MacDevice(
                id = "m1",
                name = "MacBook Air",
                modelLabel = "MacBook",
                osVersion = "",
                connectionState = DeviceConnectionState.CONNECTED,
                lastSeenLabel = "Connected",
                isSimulated = false,
            ),
            pickedFiles = listOf(
                PickedFileItem(uri1, "alpha.txt", 1024L, "text/plain"),
                PickedFileItem(uri2, "beta.bin", 2048L, "application/octet-stream"),
            ),
            errorMessage = "1 selected file(s) could not be accessed or permission expired.",
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                SendFilesScreen(
                    uiState = state,
                    onUrisSelected = {},
                    onRemoveFile = { removedUri = it },
                    onClearFiles = { cleared = true },
                    onDismissError = {},
                    onChangeDevice = {},
                )
            }
        }

        composeRule.onNodeWithText("Selected Files (2)").assertIsDisplayed()
        composeRule.onNodeWithText("Total: 3.0 KB").assertIsDisplayed()
        composeRule.onNodeWithText("1 selected file(s) could not be accessed or permission expired.").assertIsDisplayed()

        composeRule.onNodeWithContentDescription("Remove alpha.txt").performClick()
        assertEquals(uri1, removedUri)

        composeRule.onNodeWithText("Clear All").performClick()
        assertTrue(cleared)
    }

    @Test
    fun incomingTransferOfferCard_requiresExplicitAcceptOrReject() {
        var accepted = false
        var rejected = false
        val offer = IncomingTransferOfferUi(
            transferId = "t1",
            senderName = "Studio MacBook Pro",
            files = listOf(
                IncomingFileSummary("notes.pdf", 2048L),
                IncomingFileSummary("photo.jpg", 4096L),
            ),
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                IncomingTransferOfferCard(
                    offer = offer,
                    selectedSafTreeUri = null,
                    onSafFolderSelected = {},
                    onAccept = { accepted = true },
                    onReject = { rejected = true },
                )
            }
        }

        composeRule.onNodeWithText("Incoming files from Studio MacBook Pro").assertIsDisplayed()
        composeRule.onNodeWithText("2 files • 6.0 KB").assertIsDisplayed()
        composeRule.onNodeWithText("Details").performClick()
        composeRule.onNodeWithText("notes.pdf").assertIsDisplayed()
        composeRule.onNodeWithText("Decline").assertIsEnabled().performClick()
        assertTrue(rejected)
        assertTrue(!accepted)
    }

    @Test
    fun transferProgressCard_rendersPreparingCancellingAndPartialFailure() {
        var cancelledId: String? = null
        val preparing = ActiveTransfer(
            id = "p1",
            fileName = "archive.zip",
            deviceId = "d1",
            deviceName = "MacBook Air",
            direction = TransferDirection.SENT,
            totalBytes = 1000L,
            transferredBytes = 0L,
            speedLabel = "",
            status = TransferStatus.PREPARING,
            isSimulated = false,
        )
        val cancelling = preparing.copy(id = "c1", fileName = "movie.mp4", status = TransferStatus.CANCELLING)
        val failed = preparing.copy(
            id = "f1",
            fileName = "batch.tar",
            status = TransferStatus.FAILED,
            errorDetail = "2 of 3 files saved; 1 failed.",
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                Column {
                    TransferProgressCard(preparing, onCancel = { cancelledId = preparing.id }, onDismiss = {})
                    TransferProgressCard(cancelling, onCancel = {}, onDismiss = {})
                    TransferProgressCard(failed, onCancel = {}, onDismiss = {})
                }
            }
        }

        composeRule.onNodeWithText("Preparing…").assertIsDisplayed()
        composeRule.onAllNodesWithText("Cancelling…")[0].assertIsNotEnabled()
        composeRule.onNodeWithText("2 of 3 files saved; 1 failed.").assertIsDisplayed()
        composeRule.onNodeWithText("Cancel").performClick()
        assertEquals("p1", cancelledId)
    }

    @Test
    fun historyScreen_showsOpenOnlyForAuthorizedReceivedAndConfirmsClear() {
        var cleared = false
        val records = listOf(
            TransferRecord(
                id = "r1",
                fileName = "received_doc.pdf",
                sizeBytes = 1024L,
                deviceId = "d1",
                deviceName = "MacBook Air",
                direction = TransferDirection.RECEIVED,
                status = TransferStatus.COMPLETED,
                timestampLabel = "Today",
                destinationUri = "content://downloads/public_downloads/1",
                isSimulated = false,
            ),
            TransferRecord(
                id = "r2",
                fileName = "sent_note.txt",
                sizeBytes = 512L,
                deviceId = "d1",
                deviceName = "MacBook Air",
                direction = TransferDirection.SENT,
                status = TransferStatus.COMPLETED,
                timestampLabel = "Today",
                destinationUri = null,
                isSimulated = false,
            ),
        )

        composeRule.setContent {
            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                HistoryScreen(
                    records = records,
                    onClearHistory = { cleared = true },
                )
            }
        }

        composeRule.onNodeWithText("received_doc.pdf").assertIsDisplayed()
        composeRule.onNodeWithText("Open").assertIsDisplayed()
        composeRule.onNodeWithText("Clear").performClick()
        composeRule.onNodeWithText("Clear transfer history?").assertIsDisplayed()
        composeRule.onNodeWithText("This clears your transfer log only. Files saved on your device will not be deleted.").assertIsDisplayed()
        composeRule.onAllNodesWithText("Clear").onLast().performClick()
        assertTrue(cleared)
    }
}
