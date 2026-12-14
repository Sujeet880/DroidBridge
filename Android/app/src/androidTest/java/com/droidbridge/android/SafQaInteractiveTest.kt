package com.droidbridge.android

import android.content.Context
import android.net.Uri
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.test.junit4.createComposeRule
import androidx.compose.ui.unit.dp
import androidx.test.core.app.ApplicationProvider
import androidx.test.ext.junit.runners.AndroidJUnit4
import androidx.test.platform.app.InstrumentationRegistry
import com.droidbridge.android.data.SettingsRepository
import com.droidbridge.android.model.ThemeMode
import com.droidbridge.android.transfer.ReceivingStorageManager
import com.droidbridge.android.transfer.SafTreeDestinationPublisher
import com.droidbridge.android.ui.screens.IncomingFileSummary
import com.droidbridge.android.ui.screens.IncomingTransferOfferCard
import com.droidbridge.android.ui.screens.IncomingTransferOfferUi
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import kotlinx.coroutines.launch
import org.junit.Rule
import org.junit.Test
import org.junit.runner.RunWith
import java.io.ByteArrayInputStream
import java.io.File

/**
 * Interactive ADB QA harness for SAF destination selection, persistence across
 * process restart, nested file publishing, and picker cancellation on API 26.
 * No-ops during standard `connectedDebugAndroidTest`; activated only when
 * `-e safQaMode hold` is passed to `am instrument`.
 */
@RunWith(AndroidJUnit4::class)
class SafQaInteractiveTest {

    @get:Rule
    val composeRule = createComposeRule()

    @Test
    fun runQa() {
        val mode = InstrumentationRegistry.getArguments().getString("safQaMode")
        if (mode != "hold") return

        val context = ApplicationProvider.getApplicationContext<Context>()
        val settings = SettingsRepository(context)
        val staging = File(context.cacheDir, "saf_qa_staging").apply { mkdirs() }

        composeRule.setContent {
            val scope = rememberCoroutineScope()
            var selectedTree by remember { mutableStateOf(settings.safDestinationTreeUri.value) }
            var publishStatus by remember {
                mutableStateOf(
                    if (selectedTree != null) "SAF_PERSISTED" else "Waiting for folder selection",
                )
            }

            DroidBridgeTheme(themeMode = ThemeMode.DARK) {
                Surface(color = DroidBridgeTheme.colors.background) {
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(16.dp),
                        verticalArrangement = Arrangement.spacedBy(16.dp),
                    ) {
                        IncomingTransferOfferCard(
                            offer = IncomingTransferOfferUi(
                                transferId = "qa-saf-1",
                                senderName = "QA MacBook Air",
                                files = listOf(IncomingFileSummary("DroidBridgeNested/saf_qa.txt", 3L)),
                            ),
                            selectedSafTreeUri = selectedTree,
                            onSafFolderSelected = { uri ->
                                settings.updateSafDestinationTreeUri(uri.toString())
                                selectedTree = uri.toString()
                                publishStatus = "SAF_GRANTED"
                            },
                            onAccept = {
                                val tree = selectedTree ?: return@IncomingTransferOfferCard
                                scope.launch {
                                    val publisher = SafTreeDestinationPublisher(
                                        context.contentResolver,
                                        Uri.parse(tree),
                                    )
                                    val mgr = ReceivingStorageManager(staging, publisher)
                                    val res = mgr.receiveAndPublish(
                                        input = ByteArrayInputStream("abc".toByteArray()),
                                        relativePath = listOf("DroidBridgeNested", "saf_qa.txt"),
                                        expectedSizeBytes = 3L,
                                        expectedSha256Hex = "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad",
                                        mimeType = "text/plain",
                                    )
                                    publishStatus = if (res.isSuccess) {
                                        "SAF_PUBLISHED_OK"
                                    } else {
                                        "SAF_PUBLISH_FAILED: ${res.exceptionOrNull()?.message}"
                                    }
                                }
                            },
                            onReject = { publishStatus = "SAF_REJECTED" },
                        )
                        Text(
                            text = publishStatus,
                            color = DroidBridgeTheme.colors.primaryText,
                        )
                    }
                }
            }
        }

        val stopFile = File("/sdcard/saf_qa_stop")
        val deadline = System.currentTimeMillis() + 60_000L
        while (!stopFile.exists() && System.currentTimeMillis() < deadline) {
            Thread.sleep(500L)
        }
    }
}
