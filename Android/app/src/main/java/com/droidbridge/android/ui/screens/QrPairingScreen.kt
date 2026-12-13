package com.droidbridge.android.ui.screens

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.provider.Settings
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.camera.core.CameraSelector
import androidx.camera.core.ImageAnalysis
import androidx.camera.core.Preview
import androidx.camera.lifecycle.ProcessCameraProvider
import androidx.camera.view.PreviewView
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.outlined.CameraAlt
import androidx.compose.material.icons.outlined.CheckCircle
import androidx.compose.material.icons.outlined.ErrorOutline
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Icon
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.core.content.ContextCompat
import androidx.lifecycle.compose.LocalLifecycleOwner
import com.droidbridge.android.data.QrPairingOutcome
import com.droidbridge.android.network.protocol.ProtocolJsonParser
import com.droidbridge.android.ui.components.EmptyStateView
import com.droidbridge.android.ui.components.PrimaryActionButton
import com.droidbridge.android.ui.components.SecondaryActionButton
import com.droidbridge.android.ui.theme.DroidBridgeSpacing
import com.droidbridge.android.ui.theme.DroidBridgeTheme
import com.google.mlkit.vision.barcode.BarcodeScannerOptions
import com.google.mlkit.vision.barcode.BarcodeScanning
import com.google.mlkit.vision.barcode.common.Barcode
import com.google.mlkit.vision.common.InputImage
import kotlinx.coroutines.launch
import java.util.concurrent.Executors
import java.util.concurrent.atomic.AtomicBoolean

private sealed interface QrScanUiState {
    data object Scanning : QrScanUiState
    data class Pairing(val macName: String) : QrScanUiState
    data class Paired(val macName: String) : QrScanUiState
    data class Error(val message: String) : QrScanUiState
}

@androidx.annotation.OptIn(androidx.camera.core.ExperimentalGetImage::class)
@Composable
fun QrPairingScreen(
    onPairWithQrJson: suspend (String) -> QrPairingOutcome,
    onDone: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val context = LocalContext.current
    val lifecycleOwner = LocalLifecycleOwner.current
    val scope = rememberCoroutineScope()

    var hasCameraPermission by remember {
        mutableStateOf(
            ContextCompat.checkSelfPermission(context, Manifest.permission.CAMERA) ==
                PackageManager.PERMISSION_GRANTED,
        )
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        hasCameraPermission = granted
    }

    LaunchedEffect(Unit) {
        if (!hasCameraPermission) {
            permissionLauncher.launch(Manifest.permission.CAMERA)
        }
    }

    var scanState by remember { mutableStateOf<QrScanUiState>(QrScanUiState.Scanning) }
    val processingScan = remember { AtomicBoolean(false) }

    Column(
        modifier = modifier
            .fillMaxSize()
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        if (!hasCameraPermission) {
            EmptyStateView(
                icon = Icons.Outlined.CameraAlt,
                title = "Camera Permission Required",
                description = "Camera access is needed only to scan the DroidBridge pairing QR code displayed on your MacBook.",
                actionLabel = "Grant Camera Permission",
                onAction = { permissionLauncher.launch(Manifest.permission.CAMERA) },
            )
            SecondaryActionButton(
                label = "Open App Settings",
                onClick = {
                    val intent = Intent(
                        Settings.ACTION_APPLICATION_DETAILS_SETTINGS,
                        Uri.fromParts("package", context.packageName, null),
                    )
                    context.startActivity(intent)
                },
                modifier = Modifier.fillMaxWidth(),
            )
            return@Column
        }

        when (val state = scanState) {
            QrScanUiState.Scanning -> {
                Text(
                    text = "Scan your Mac's pairing code",
                    style = MaterialTheme.typography.titleMedium,
                    color = DroidBridgeTheme.colors.primaryText,
                )
                Text(
                    text = "Point your camera at the QR code shown in DroidBridge on your Mac.",
                    style = MaterialTheme.typography.bodySmall,
                    color = DroidBridgeTheme.colors.secondaryText,
                )

                val analysisExecutor = remember { Executors.newSingleThreadExecutor() }
                val scanner = remember {
                    BarcodeScanning.getClient(
                        BarcodeScannerOptions.Builder()
                            .setBarcodeFormats(Barcode.FORMAT_QR_CODE)
                            .build(),
                    )
                }

                DisposableEffect(Unit) {
                    onDispose {
                        runCatching {
                            ProcessCameraProvider.getInstance(context).get().unbindAll()
                        }
                        scanner.close()
                        analysisExecutor.shutdown()
                    }
                }

                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f)
                        .clip(RoundedCornerShape(16.dp)),
                    contentAlignment = Alignment.Center,
                ) {
                    AndroidView(
                        modifier = Modifier.fillMaxSize(),
                        factory = { ctx ->
                            val previewView = PreviewView(ctx)
                            val cameraProviderFuture = ProcessCameraProvider.getInstance(ctx)
                            cameraProviderFuture.addListener(
                                {
                                    val cameraProvider = runCatching { cameraProviderFuture.get() }.getOrNull()
                                        ?: return@addListener
                                    val preview = Preview.Builder().build().apply {
                                        surfaceProvider = previewView.surfaceProvider
                                    }
                                    val analysis = ImageAnalysis.Builder()
                                        .setBackpressureStrategy(ImageAnalysis.STRATEGY_KEEP_ONLY_LATEST)
                                        .build()
                                    analysis.setAnalyzer(analysisExecutor) { imageProxy ->
                                        val mediaImage = imageProxy.image
                                        if (mediaImage == null || processingScan.get()) {
                                            imageProxy.close()
                                            return@setAnalyzer
                                        }
                                        val inputImage = InputImage.fromMediaImage(
                                            mediaImage,
                                            imageProxy.imageInfo.rotationDegrees,
                                        )
                                        scanner.process(inputImage)
                                            .addOnSuccessListener { barcodes ->
                                                val rawValue = barcodes.firstOrNull()?.rawValue
                                                if (rawValue != null && processingScan.compareAndSet(false, true)) {
                                                    val parsedName = runCatching {
                                                        ProtocolJsonParser.parseQrPairingPayload(rawValue).name
                                                    }.getOrNull() ?: "MacBook"
                                                    scope.launch {
                                                        scanState = QrScanUiState.Pairing(parsedName)
                                                        when (val outcome = onPairWithQrJson(rawValue)) {
                                                            is QrPairingOutcome.Paired -> {
                                                                scanState = QrScanUiState.Paired(outcome.macName)
                                                            }
                                                            is QrPairingOutcome.Failed -> {
                                                                scanState = QrScanUiState.Error(outcome.message)
                                                            }
                                                        }
                                                    }
                                                }
                                            }
                                            .addOnCompleteListener {
                                                imageProxy.close()
                                            }
                                    }
                                    runCatching {
                                        cameraProvider.unbindAll()
                                        cameraProvider.bindToLifecycle(
                                            lifecycleOwner,
                                            CameraSelector.DEFAULT_BACK_CAMERA,
                                            preview,
                                            analysis,
                                        )
                                    }
                                },
                                ContextCompat.getMainExecutor(ctx),
                            )
                            previewView
                        },
                    )
                }

                SecondaryActionButton(
                    label = "Cancel",
                    onClick = onDone,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            is QrScanUiState.Pairing -> {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = MaterialTheme.shapes.large,
                    color = DroidBridgeTheme.colors.surface,
                ) {
                    Column(
                        modifier = Modifier.padding(DroidBridgeSpacing.section),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.component),
                    ) {
                        CircularProgressIndicator(color = DroidBridgeTheme.colors.primaryAccent)
                        Text(
                            text = "Connecting securely…",
                            style = MaterialTheme.typography.titleMedium,
                            color = DroidBridgeTheme.colors.primaryText,
                        )
                        Text(
                            text = "Approve pairing on ${state.macName}.",
                            style = MaterialTheme.typography.bodyMedium,
                            color = DroidBridgeTheme.colors.secondaryText,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }

            is QrScanUiState.Paired -> {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = MaterialTheme.shapes.large,
                    color = DroidBridgeTheme.colors.selectedSurface,
                ) {
                    Column(
                        modifier = Modifier.padding(DroidBridgeSpacing.section),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.CheckCircle,
                            contentDescription = null,
                            tint = DroidBridgeTheme.colors.success,
                        )
                        Text(
                            text = "Device connected",
                            style = MaterialTheme.typography.titleMedium,
                            color = DroidBridgeTheme.colors.primaryText,
                        )
                        Text(
                            text = state.macName,
                            style = MaterialTheme.typography.bodyMedium,
                            color = DroidBridgeTheme.colors.secondaryText,
                        )
                    }
                }
                Spacer(modifier = Modifier.height(DroidBridgeSpacing.compact))
                PrimaryActionButton(
                    label = "Done",
                    onClick = onDone,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            is QrScanUiState.Error -> {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = MaterialTheme.shapes.large,
                    color = DroidBridgeTheme.colors.surface,
                ) {
                    Column(
                        modifier = Modifier.padding(DroidBridgeSpacing.section),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(DroidBridgeSpacing.related),
                    ) {
                        Icon(
                            imageVector = Icons.Outlined.ErrorOutline,
                            contentDescription = null,
                            tint = DroidBridgeTheme.colors.error,
                        )
                        Text(
                            text = "Couldn't pair device",
                            style = MaterialTheme.typography.titleMedium,
                            color = DroidBridgeTheme.colors.primaryText,
                        )
                        Text(
                            text = state.message,
                            style = MaterialTheme.typography.bodyMedium,
                            color = DroidBridgeTheme.colors.secondaryText,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
                PrimaryActionButton(
                    label = "Scan Again",
                    onClick = {
                        processingScan.set(false)
                        scanState = QrScanUiState.Scanning
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                SecondaryActionButton(
                    label = "Cancel",
                    onClick = onDone,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}
