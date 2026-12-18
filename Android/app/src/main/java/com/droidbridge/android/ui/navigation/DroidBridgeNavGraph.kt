package com.droidbridge.android.ui.navigation

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.TextButton
import androidx.compose.ui.Alignment
import androidx.compose.ui.unit.dp
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.MoreVert
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.NavigationBarItemDefaults
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.material3.TopAppBarDefaults
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.vector.ImageVector
import com.droidbridge.android.ui.components.LiquidGlassSurface
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import androidx.lifecycle.compose.collectAsStateWithLifecycle
import androidx.lifecycle.viewmodel.compose.viewModel
import androidx.navigation.NavDestination.Companion.hierarchy
import androidx.navigation.NavGraph.Companion.findStartDestination
import androidx.navigation.compose.NavHost
import androidx.navigation.compose.composable
import androidx.navigation.compose.currentBackStackEntryAsState
import androidx.navigation.compose.rememberNavController
import com.droidbridge.android.data.AppContainer
import com.droidbridge.android.ui.BrowseMacViewModel
import com.droidbridge.android.ui.DevicesViewModel
import com.droidbridge.android.ui.DroidBridgeViewModelFactory
import com.droidbridge.android.ui.HistoryViewModel
import com.droidbridge.android.ui.HomeViewModel
import com.droidbridge.android.ui.SettingsViewModel
import com.droidbridge.android.ui.screens.BrowseMacScreen
import com.droidbridge.android.ui.screens.DevicesScreen
import com.droidbridge.android.ui.screens.HistoryScreen
import com.droidbridge.android.ui.screens.HomeScreen
import com.droidbridge.android.ui.screens.IncomingTransferOfferCard
import com.droidbridge.android.ui.screens.PhoneStorageAccessScreen
import com.droidbridge.android.ui.screens.QrPairingScreen
import com.droidbridge.android.ui.screens.SendFilesScreen
import com.droidbridge.android.ui.screens.SettingsScreen
import com.droidbridge.android.ui.screens.TextBridgeScreen
import com.droidbridge.android.ui.TextBridgeViewModel
import com.droidbridge.android.ui.theme.DroidBridgeTheme

sealed class DroidBridgeRoute(
    val route: String,
    val title: String,
    val icon: ImageVector? = null,
) {
    data object Home : DroidBridgeRoute("home", "Home", Icons.Outlined.Home)
    data object Devices : DroidBridgeRoute("devices", "Devices", Icons.Outlined.LaptopMac)
    data object History : DroidBridgeRoute("history", "History", Icons.Outlined.History)
    data object Settings : DroidBridgeRoute("settings", "Settings", Icons.Outlined.Settings)
    data object QrPairing : DroidBridgeRoute("qr_pairing", "Pair Mac")
    data object SendFiles : DroidBridgeRoute("send_files?autoPick={autoPick}", "Send Files") {
        fun createRoute(autoPick: Boolean): String = "send_files?autoPick=$autoPick"
    }
    data object BrowseMac : DroidBridgeRoute("browse_mac", "Browse Mac")
    data object PhoneStorageAccess : DroidBridgeRoute("phone_storage_access", "Phone Storage Access")
    data object TextBridge : DroidBridgeRoute("text_bridge", "Text Bridge")
}

object DeviceSelectionNavigationPolicy {
    fun shouldReturnHomeAfterSelection(initiatedFromHome: Boolean): Boolean = initiatedFromHome
}

private val bottomDestinations = listOf(
    DroidBridgeRoute.Home,
    DroidBridgeRoute.Devices,
    DroidBridgeRoute.History,
    DroidBridgeRoute.Settings,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DroidBridgeApp(container: AppContainer) {
    val navController = rememberNavController()
    val factory = DroidBridgeViewModelFactory(container)
    val navBackStackEntry by navController.currentBackStackEntryAsState()
    val currentDestination = navBackStackEntry?.destination
    var showHistoryMenu by remember { mutableStateOf(false) }
    var showHistoryClearDialog by remember { mutableStateOf(false) }
    var returnHomeAfterDeviceSelect by rememberSaveable { mutableStateOf(false) }
    val isSubScreen = currentDestination?.route == DroidBridgeRoute.QrPairing.route ||
        currentDestination?.route?.startsWith("send_files") == true ||
        currentDestination?.route == DroidBridgeRoute.BrowseMac.route ||
        currentDestination?.route == DroidBridgeRoute.PhoneStorageAccess.route ||
        currentDestination?.route == DroidBridgeRoute.TextBridge.route
    val colors = DroidBridgeTheme.colors
    val pendingOffers by container.wifiTransferCoordinator.pendingOffers.collectAsStateWithLifecycle()
    val offerError by container.wifiTransferCoordinator.offerErrorMessage.collectAsStateWithLifecycle()
    val safTreeUri by container.settingsRepository.safDestinationTreeUri.collectAsStateWithLifecycle()
    val lifecycleOwner = LocalLifecycleOwner.current
    val pendingShare by container.pendingShareBatch.collectAsStateWithLifecycle()
    val pendingSharedText by container.pendingSharedText.collectAsStateWithLifecycle()
    val pendingOpenTextBridge by container.pendingOpenTextBridge.collectAsStateWithLifecycle()

    LaunchedEffect(pendingShare) {
        if (pendingShare != null) {
            navController.navigate(DroidBridgeRoute.SendFiles.createRoute(autoPick = false)) {
                launchSingleTop = true
            }
        }
    }

    LaunchedEffect(pendingSharedText) {
        if (pendingSharedText != null) {
            navController.navigate(DroidBridgeRoute.TextBridge.route) {
                launchSingleTop = true
            }
        }
    }

    LaunchedEffect(pendingOpenTextBridge) {
        if (pendingOpenTextBridge && container.consumePendingOpenTextBridge()) {
            navController.navigate(DroidBridgeRoute.TextBridge.route) {
                launchSingleTop = true
            }
        }
    }

    DisposableEffect(lifecycleOwner, container) {
        val observer = LifecycleEventObserver { _, event ->
            when (event) {
                Lifecycle.Event.ON_START -> {
                    container.isAppInForeground = true
                    container.connectionSupervisor.onForegroundChanged(true)
                }
                Lifecycle.Event.ON_STOP -> {
                    container.isAppInForeground = false
                    container.connectionSupervisor.onForegroundChanged(false)
                }
                else -> Unit
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose {
            container.isAppInForeground = false
            lifecycleOwner.lifecycle.removeObserver(observer)
            container.connectionSupervisor.onForegroundChanged(false)
        }
    }

    val currentTitle = when (currentDestination?.route) {
        DroidBridgeRoute.Home.route -> "DroidBridge"
        DroidBridgeRoute.Devices.route -> "Devices"
        DroidBridgeRoute.History.route -> "History"
        DroidBridgeRoute.Settings.route -> "Settings"
        DroidBridgeRoute.QrPairing.route -> "Pair Mac"
        DroidBridgeRoute.BrowseMac.route -> "Browse Mac"
        DroidBridgeRoute.PhoneStorageAccess.route -> "Phone Storage Access"
        DroidBridgeRoute.TextBridge.route -> "Text Bridge"
        else -> if (currentDestination?.route?.startsWith("send_files") == true) "Send Files" else "DroidBridge"
    }

    fun navigateTopLevel(route: String) {
        navController.navigate(route) {
            popUpTo(navController.graph.findStartDestination().id) {
                saveState = true
            }
            launchSingleTop = true
            restoreState = true
        }
    }

    Scaffold(
        containerColor = colors.background,
        topBar = {
            TopAppBar(
                title = {
                    if (currentDestination?.route == DroidBridgeRoute.Home.route) {
                        androidx.compose.foundation.layout.Row(
                            verticalAlignment = androidx.compose.ui.Alignment.CenterVertically,
                            horizontalArrangement = androidx.compose.foundation.layout.Arrangement.spacedBy(10.dp),
                        ) {
                            com.droidbridge.android.ui.components.DroidBridgeBrandMark()
                            Text(
                                text = currentTitle,
                                style = MaterialTheme.typography.titleLarge,
                            )
                        }
                    } else {
                        Text(
                            text = currentTitle,
                            style = MaterialTheme.typography.titleLarge,
                        )
                    }
                },
                colors = TopAppBarDefaults.topAppBarColors(
                    containerColor = colors.background,
                    titleContentColor = colors.primaryText,
                    navigationIconContentColor = colors.primaryText,
                ),
                navigationIcon = {
                    if (isSubScreen) {
                        IconButton(onClick = { navController.popBackStack() }) {
                            Icon(
                                imageVector = Icons.AutoMirrored.Outlined.ArrowBack,
                                contentDescription = "Back",
                            )
                        }
                    }
                },
                actions = {
                    if (currentDestination?.route == DroidBridgeRoute.History.route) {
                        Box {
                            IconButton(onClick = { showHistoryMenu = true }) {
                                Icon(
                                    imageVector = Icons.Outlined.MoreVert,
                                    contentDescription = "History options",
                                    tint = colors.primaryText,
                                )
                            }
                            DropdownMenu(
                                expanded = showHistoryMenu,
                                onDismissRequest = { showHistoryMenu = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text("Clear History") },
                                    onClick = {
                                        showHistoryMenu = false
                                        showHistoryClearDialog = true
                                    },
                                )
                            }
                        }
                    }
                },
            )
        },
        bottomBar = {
            if (!isSubScreen) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .navigationBarsPadding()
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                ) {
                    LiquidGlassSurface(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 26.dp,
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 8.dp, vertical = 6.dp),
                            horizontalArrangement = Arrangement.SpaceEvenly,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            bottomDestinations.forEach { destination ->
                                val selected = currentDestination?.hierarchy?.any {
                                    it.route == destination.route
                                } == true
                                val tint = if (selected) colors.primaryAccent else colors.secondaryText
                                Box(
                                    modifier = Modifier
                                        .weight(1f)
                                        .heightIn(min = 52.dp)
                                        .clip(RoundedCornerShape(20.dp))
                                        .background(
                                            if (selected) colors.strongAccent.copy(alpha = 0.14f)
                                            else Color.Transparent,
                                        )
                                        .clickable {
                                            returnHomeAfterDeviceSelect = false
                                            navigateTopLevel(destination.route)
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(2.dp),
                                    ) {
                                        destination.icon?.let { icon ->
                                            Icon(
                                                imageVector = icon,
                                                contentDescription = destination.title,
                                                tint = tint,
                                                modifier = Modifier.size(22.dp),
                                            )
                                        }
                                        Text(
                                            text = destination.title,
                                            style = MaterialTheme.typography.labelSmall,
                                            color = tint,
                                            maxLines = 1,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        },
    ) { innerPadding ->
        NavHost(
            navController = navController,
            startDestination = DroidBridgeRoute.Home.route,
            modifier = Modifier.padding(innerPadding),
        ) {
            composable(DroidBridgeRoute.Home.route) {
                val vm: HomeViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                val devicesVm: DevicesViewModel = viewModel(factory = factory)
                HomeScreen(
                    uiState = uiState,
                    onAddDevice = {
                        navController.navigate(DroidBridgeRoute.QrPairing.route) {
                            launchSingleTop = true
                        }
                    },
                    onChangeDevice = {
                        returnHomeAfterDeviceSelect = true
                        navigateTopLevel(DroidBridgeRoute.Devices.route)
                    },
                    onReconnectDevice = { macId -> devicesVm.verifyTrustedDevice(macId) },
                    onCancelTransfer = vm::cancelTransfer,
                    onDismissTransfer = vm::dismissTransfer,
                    onSendFiles = {
                        navController.navigate(DroidBridgeRoute.SendFiles.createRoute(autoPick = true)) {
                            launchSingleTop = true
                        }
                    },
                    onBrowseMac = {
                        navController.navigate(DroidBridgeRoute.BrowseMac.route) {
                            launchSingleTop = true
                        }
                    },
                    onSharePhoneStorage = {
                        navController.navigate(DroidBridgeRoute.PhoneStorageAccess.route) {
                            launchSingleTop = true
                        }
                    },
                    onOpenTextBridge = {
                        navController.navigate(DroidBridgeRoute.TextBridge.route) {
                            launchSingleTop = true
                        }
                    },
                    onOpenHistory = { navigateTopLevel(DroidBridgeRoute.History.route) },
                    onSafFolderSelected = vm::onSafFolderSelected,
                    onAcceptOffer = vm::acceptOffer,
                    onRejectOffer = vm::rejectOffer,
                    onDismissOfferError = vm::dismissOfferError,
                )
            }

            composable(
                route = DroidBridgeRoute.SendFiles.route,
                arguments = listOf(
                    androidx.navigation.navArgument("autoPick") {
                        type = androidx.navigation.NavType.BoolType
                        defaultValue = false
                    },
                ),
            ) { backStackEntry ->
                val autoPickArg = backStackEntry.arguments?.getBoolean("autoPick") ?: false
                val vm: com.droidbridge.android.ui.SendFilesViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                val context = androidx.compose.ui.platform.LocalContext.current
                val incomingShare by container.pendingShareBatch.collectAsStateWithLifecycle()
                LaunchedEffect(incomingShare) {
                    if (incomingShare != null) {
                        vm.setResolvingShare(true)
                        container.consumePendingShareBatch()?.let { vm.applySharedBatch(it) }
                        vm.setResolvingShare(false)
                    }
                }
                SendFilesScreen(
                    uiState = uiState,
                    onUrisSelected = { uris -> vm.onUrisSelected(context.contentResolver, uris) },
                    onRemoveFile = vm::removeFile,
                    onClearFiles = vm::clearFiles,
                    onDismissError = vm::dismissError,
                    onChangeDevice = {
                        returnHomeAfterDeviceSelect = true
                        navigateTopLevel(DroidBridgeRoute.Devices.route)
                    },
                    onAddDevice = {
                        navController.navigate(DroidBridgeRoute.QrPairing.route) {
                            launchSingleTop = true
                        }
                    },
                    onSendFiles = {
                        if (vm.sendSelectedFiles()) {
                            navController.popBackStack()
                        }
                    },
                    autoOpenPicker = autoPickArg && incomingShare == null,
                )
            }

            composable(DroidBridgeRoute.Devices.route) {
                val vm: DevicesViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                DevicesScreen(
                    uiState = uiState,
                    onStartDiscovery = vm::startDiscovery,
                    onStopDiscovery = vm::stopDiscovery,
                    onOpenQrPairing = {
                        navController.navigate(DroidBridgeRoute.QrPairing.route) {
                            launchSingleTop = true
                        }
                    },
                    onSelectDevice = { deviceId ->
                        vm.selectDevice(deviceId)
                        if (DeviceSelectionNavigationPolicy.shouldReturnHomeAfterSelection(returnHomeAfterDeviceSelect)) {
                            returnHomeAfterDeviceSelect = false
                            navigateTopLevel(DroidBridgeRoute.Home.route)
                        }
                    },
                    onVerifyDevice = vm::verifyTrustedDevice,
                    onUnpairDevice = vm::unpairDevice,
                    onOpenStorageAccess = {
                        navController.navigate(DroidBridgeRoute.PhoneStorageAccess.route) {
                            launchSingleTop = true
                        }
                    },
                    onDismissStatusMessage = vm::dismissStatusMessage,
                )
            }

            composable(DroidBridgeRoute.QrPairing.route) {
                val vm: DevicesViewModel = viewModel(factory = factory)
                QrPairingScreen(
                    onPairWithQrJson = vm::pairWithQrJson,
                    onDone = { navController.popBackStack() },
                )
            }

            composable(DroidBridgeRoute.History.route) {
                val vm: HistoryViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                HistoryScreen(
                    records = uiState.records,
                    onClearHistory = vm::clearHistory,
                    showClearDialog = showHistoryClearDialog,
                    onDismissClearDialog = { showHistoryClearDialog = false },
                )
            }

            composable(DroidBridgeRoute.BrowseMac.route) {
                val vm: BrowseMacViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                BrowseMacScreen(
                    uiState = uiState,
                    onChangeDevice = {
                        returnHomeAfterDeviceSelect = true
                        navigateTopLevel(DroidBridgeRoute.Devices.route)
                    },
                    onSwitchDevice = vm::switchDevice,
                    onRefresh = vm::refreshCurrent,
                    onOpenGrant = vm::openGrant,
                    onOpenDirectory = vm::openDirectory,
                    onNavigateBreadcrumb = vm::navigateToBreadcrumb,
                    onNavigateUp = vm::navigateUp,
                    onLoadMore = vm::loadMore,
                    onDownloadFile = vm::downloadFile,
                    onUploadFile = vm::uploadFile,
                    onCreateFolder = vm::createFolder,
                    onSearchQueryChange = vm::updateSearchQuery,
                    onSetViewMode = vm::setViewMode,
                    onSetSortBy = vm::setSortBy,
                    onToggleSelection = vm::toggleSelection,
                    onSelectAllFiles = vm::selectAllFiles,
                    onClearSelection = vm::clearSelection,
                    onDownloadSelected = vm::downloadSelected,
                    onRenameEntry = vm::renameEntry,
                    onDeleteEntry = vm::deleteEntry,
                    onOpenPreview = vm::openPreview,
                    onDismissPreview = vm::dismissPreview,
                    onClearStatusMessage = vm::clearStatusMessage,
                )
            }

            composable(DroidBridgeRoute.PhoneStorageAccess.route) {
                val vm: SettingsViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                PhoneStorageAccessScreen(
                    uiState = uiState,
                    onAddFolderGrant = vm::addFolderGrant,
                    onToggleGrantAccess = vm::toggleGrantAccess,
                    onToggleGrantAllowDelete = vm::toggleGrantAllowDelete,
                    onRevokeFolderGrant = vm::revokeFolderGrant,
                    onRevokeAllForMac = vm::revokeAllGrantsForMac,
                    onRetryGrantSync = vm::retryGrantSync,
                    onAuthorizeSharedStorage = vm::authorizeSharedStorage,
                    onOpenDevices = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                )
            }

            composable(DroidBridgeRoute.TextBridge.route) {
                val vm: TextBridgeViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                val sharedText by container.pendingSharedText.collectAsStateWithLifecycle()
                DisposableEffect(container) {
                    container.setTextBridgeVisible(true)
                    onDispose {
                        container.setTextBridgeVisible(false)
                        container.setVisibleTextBridgePairId(null)
                    }
                }
                LaunchedEffect(uiState.selectedPairId) {
                    container.setVisibleTextBridgePairId(uiState.selectedPairId)
                }
                LaunchedEffect(sharedText) {
                    if (sharedText != null) {
                        val consumed = container.consumePendingSharedText()
                        if (consumed != null) {
                            vm.prefillSharedText(consumed)
                        }
                    }
                }
                TextBridgeScreen(
                    uiState = uiState,
                    onSelectMac = vm::selectMac,
                    onDraftChange = vm::updateDraftText,
                    onClearDraft = vm::clearDraft,
                    onSendText = vm::sendText,
                    onDeleteReceived = vm::deleteReceived,
                    onClearAllReceived = vm::clearAllReceived,
                    onOpenDevices = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                )
            }

            composable(DroidBridgeRoute.Settings.route) {
                val vm: SettingsViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                SettingsScreen(
                    uiState = uiState,
                    onSaveDeviceName = vm::updateLocalDeviceName,
                    onSelectThemeMode = vm::updateThemeMode,
                    onOpenDevices = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                    onSafFolderSelected = { uri -> vm.updateSafDestinationTreeUri(uri.toString()) },
                    onClearSafFolder = { vm.updateSafDestinationTreeUri(null) },
                    onOpenPhoneStorageAccess = {
                        navController.navigate(DroidBridgeRoute.PhoneStorageAccess.route) {
                            launchSingleTop = true
                        }
                    },
                    onToggleBackgroundAvailability = vm::setBackgroundAvailabilityEnabled,
                )
            }
        }
    }

    val activeOffer = pendingOffers.firstOrNull()
    if (activeOffer != null || offerError != null) {
        Dialog(
            onDismissRequest = {
                if (activeOffer == null && offerError != null) {
                    container.wifiTransferCoordinator.clearOfferError()
                }
            },
            properties = DialogProperties(
                dismissOnBackPress = activeOffer == null,
                dismissOnClickOutside = false,
                usePlatformDefaultWidth = false,
            ),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                offerError?.let { err ->
                    Surface(
                        shape = MaterialTheme.shapes.small,
                        color = colors.elevatedSurface,
                        border = BorderStroke(1.dp, colors.error),
                        modifier = Modifier.fillMaxWidth(),
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = err,
                                style = MaterialTheme.typography.bodySmall,
                                color = colors.error,
                                modifier = Modifier.weight(1f),
                            )
                            TextButton(onClick = { container.wifiTransferCoordinator.clearOfferError() }) {
                                Text("OK", color = colors.primaryAccent)
                            }
                        }
                    }
                }
                activeOffer?.let { offer ->
                    if (pendingOffers.size > 1) {
                        Surface(
                            shape = MaterialTheme.shapes.small,
                            color = colors.selectedSurface,
                            border = BorderStroke(1.dp, colors.primaryAccent.copy(alpha = 0.5f)),
                        ) {
                            Text(
                                text = "Incoming offer 1 of ${pendingOffers.size}",
                                style = MaterialTheme.typography.labelMedium,
                                color = colors.primaryAccent,
                                modifier = Modifier.padding(horizontal = 12.dp, vertical = 6.dp),
                            )
                        }
                    }
                    IncomingTransferOfferCard(
                        offer = offer.toUi(),
                        selectedSafTreeUri = safTreeUri,
                        onSafFolderSelected = { uri ->
                            container.settingsRepository.updateSafDestinationTreeUri(uri.toString())
                        },
                        onAccept = { mode -> container.wifiTransferCoordinator.acceptOffer(offer, mode, safTreeUri) },
                        onReject = { container.wifiTransferCoordinator.rejectOffer(offer) },
                    )
                }
            }
        }
    }
}
