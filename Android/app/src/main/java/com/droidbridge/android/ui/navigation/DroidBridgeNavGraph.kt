package com.droidbridge.android.ui.navigation

import androidx.compose.foundation.layout.padding
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.outlined.ArrowBack
import androidx.compose.material.icons.outlined.FolderOpen
import androidx.compose.material.icons.outlined.History
import androidx.compose.material.icons.outlined.Home
import androidx.compose.material.icons.outlined.LaptopMac
import androidx.compose.material.icons.outlined.Settings
import androidx.compose.material.icons.outlined.UploadFile
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.NavigationBar
import androidx.compose.material3.NavigationBarItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.vector.ImageVector
import androidx.compose.ui.platform.LocalContext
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
import com.droidbridge.android.ui.SendFilesViewModel
import com.droidbridge.android.ui.SettingsViewModel
import com.droidbridge.android.ui.screens.BrowseMacScreen
import com.droidbridge.android.ui.screens.DevicesScreen
import com.droidbridge.android.ui.screens.HistoryScreen
import com.droidbridge.android.ui.screens.HomeScreen
import com.droidbridge.android.ui.screens.QrPairingScreen
import com.droidbridge.android.ui.screens.SendFilesScreen
import com.droidbridge.android.ui.screens.SettingsScreen

sealed class DroidBridgeRoute(
    val route: String,
    val title: String,
    val icon: ImageVector? = null,
) {
    data object Home : DroidBridgeRoute("home", "Home", Icons.Outlined.Home)
    data object Devices : DroidBridgeRoute("devices", "Devices", Icons.Outlined.LaptopMac)
    data object SendFiles : DroidBridgeRoute("send", "Send", Icons.Outlined.UploadFile)
    data object BrowseMac : DroidBridgeRoute("browse", "Browse", Icons.Outlined.FolderOpen)
    data object History : DroidBridgeRoute("history", "History", Icons.Outlined.History)
    data object Settings : DroidBridgeRoute("settings", "Settings")
    data object QrPairing : DroidBridgeRoute("qr_pairing", "Pair MacBook")
}

private val bottomDestinations = listOf(
    DroidBridgeRoute.Home,
    DroidBridgeRoute.Devices,
    DroidBridgeRoute.SendFiles,
    DroidBridgeRoute.BrowseMac,
    DroidBridgeRoute.History,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun DroidBridgeApp(container: AppContainer) {
    val navController = rememberNavController()
    val factory = DroidBridgeViewModelFactory(container)
    val navBackStackEntry by navController.currentBackStackEntryAsState()
    val currentDestination = navBackStackEntry?.destination
    val isSubScreen = currentDestination?.route == DroidBridgeRoute.Settings.route ||
        currentDestination?.route == DroidBridgeRoute.QrPairing.route

    val currentTitle = when (currentDestination?.route) {
        DroidBridgeRoute.Home.route -> "DroidBridge"
        DroidBridgeRoute.Devices.route -> "My Devices"
        DroidBridgeRoute.SendFiles.route -> "Send Files"
        DroidBridgeRoute.BrowseMac.route -> "Browse Mac"
        DroidBridgeRoute.History.route -> "Transfer History"
        DroidBridgeRoute.Settings.route -> "Settings"
        DroidBridgeRoute.QrPairing.route -> "Pair MacBook"
        else -> "DroidBridge"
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
        topBar = {
            TopAppBar(
                title = { Text(currentTitle) },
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
                    if (!isSubScreen) {
                        IconButton(
                            onClick = {
                                navController.navigate(DroidBridgeRoute.Settings.route) {
                                    launchSingleTop = true
                                }
                            },
                        ) {
                            Icon(
                                imageVector = Icons.Outlined.Settings,
                                contentDescription = "Settings",
                            )
                        }
                    }
                },
            )
        },
        bottomBar = {
            if (!isSubScreen) {
                NavigationBar {
                    bottomDestinations.forEach { destination ->
                        val selected = currentDestination?.hierarchy?.any {
                            it.route == destination.route
                        } == true
                        NavigationBarItem(
                            selected = selected,
                            onClick = { navigateTopLevel(destination.route) },
                            icon = {
                                destination.icon?.let { icon ->
                                    Icon(imageVector = icon, contentDescription = destination.title)
                                }
                            },
                            label = { Text(destination.title) },
                        )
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
                HomeScreen(
                    uiState = uiState,
                    onChangeDevice = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                    onSendFiles = { navigateTopLevel(DroidBridgeRoute.SendFiles.route) },
                    onBrowseMac = { navigateTopLevel(DroidBridgeRoute.BrowseMac.route) },
                    onCancelTransfer = vm::cancelTransfer,
                    onDismissTransfer = vm::dismissTransfer,
                    onRestoreSampleTransfers = vm::restoreSampleTransfers,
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
                    onSelectDevice = vm::selectDevice,
                    onVerifyDevice = vm::verifyTrustedDevice,
                    onUnpairDevice = vm::unpairDevice,
                    onDismissStatusMessage = vm::dismissStatusMessage,
                    onCycleConnectionState = vm::cycleConnectionState,
                    onClearDevices = vm::clearAllDevices,
                    onRestoreSampleDevices = vm::restoreSampleDevices,
                )
            }

            composable(DroidBridgeRoute.QrPairing.route) {
                val vm: DevicesViewModel = viewModel(factory = factory)
                QrPairingScreen(
                    onPairWithQrJson = vm::pairWithQrJson,
                    onDone = { navController.popBackStack() },
                )
            }

            composable(DroidBridgeRoute.SendFiles.route) {
                val vm: SendFilesViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                val contentResolver = LocalContext.current.contentResolver
                SendFilesScreen(
                    uiState = uiState,
                    onUrisSelected = { uris -> vm.onUrisSelected(contentResolver, uris) },
                    onRemoveFile = vm::removeFile,
                    onClearFiles = vm::clearFiles,
                    onDismissError = vm::dismissError,
                    onChangeDevice = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                )
            }

            composable(DroidBridgeRoute.BrowseMac.route) {
                val vm: BrowseMacViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                BrowseMacScreen(
                    uiState = uiState,
                    onChangeDevice = { navigateTopLevel(DroidBridgeRoute.Devices.route) },
                )
            }

            composable(DroidBridgeRoute.History.route) {
                val vm: HistoryViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                HistoryScreen(
                    records = uiState.records,
                    isDemoModeEnabled = uiState.isDemoModeEnabled,
                    onClearHistory = vm::clearHistory,
                    onRestoreSampleHistory = vm::restoreSampleHistory,
                )
            }

            composable(DroidBridgeRoute.Settings.route) {
                val vm: SettingsViewModel = viewModel(factory = factory)
                val uiState by vm.uiState.collectAsStateWithLifecycle()
                SettingsScreen(
                    uiState = uiState,
                    onSaveDeviceName = vm::updateLocalDeviceName,
                    onSelectThemeMode = vm::updateThemeMode,
                )
            }
        }
    }
}
