import AppKit
import DroidBridgeTransfer
import DroidBridgeWiFi
import SwiftUI
import UniformTypeIdentifiers

public struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var quickLook: QuickLookCoordinator
    @ObservedObject private var transferQueue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    @ObservedObject private var textBridgeStore: TextBridgeStore
    @Environment(\.colorScheme) private var colorScheme
    @State private var notificationPairId: UUID?
    @State private var showingSettingsSheet = false
    @State private var showingTransfersSheet = false
    @State private var showingWiFiPairingSheet = false
    @State private var showingSharedFoldersSheet = false
    @State private var showingTextBridgeSheet = false
    @State private var showingMacSidebar = true

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
        self._quickLook = ObservedObject(wrappedValue: viewModel.quickLook)
        self._transferQueue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self._textBridgeStore = ObservedObject(wrappedValue: viewModel.wifiManager.textBridgeStore)
    }

    private var palette: DroidBridgePalette {
        DroidBridgePalette.forColorScheme(colorScheme)
    }

    private var unsupportedMetadataBinding: Binding<PreviewMetadata?> {
        Binding(
            get: {
                if case .unsupported(let metadata) = quickLook.preparationState {
                    return metadata
                }
                return nil
            },
            set: { newValue in
                if newValue == nil {
                    quickLook.dismissNotice()
                }
            }
        )
    }

    private var largePreviewConfirmationBinding: Binding<RemoteItem?> {
        Binding(
            get: {
                if case .needsConfirmation(let item) = quickLook.preparationState {
                    return item
                }
                return nil
            },
            set: { newValue in
                if newValue == nil {
                    quickLook.dismissNotice()
                }
            }
        )
    }

    public var body: some View {
        VStack(spacing: 0) {
            TopActionHeader(
                viewModel: viewModel,
                showingSidebar: $showingMacSidebar,
                onOpenTransfers: { showingTransfersSheet = true },
                onOpenWiFiPairing: { showingWiFiPairingSheet = true },
                onOpenTextBridge: { showingTextBridgeSheet = true },
                onOpenSettings: { showingSettingsSheet = true }
            )

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            HSplitView {
                LocalMacPane(
                    viewModel: viewModel,
                    showingSidebar: showingMacSidebar,
                    onOpenSharedFolders: { showingSharedFoldersSheet = true },
                    onOpenTextBridge: { showingTextBridgeSheet = true },
                    onOpenTransfers: { showingTransfersSheet = true }
                )
                .frame(minWidth: showingMacSidebar ? 490 : 350, maxWidth: .infinity, maxHeight: .infinity)
                RemoteAndroidPane(
                    viewModel: viewModel,
                    onOpenSharedFolders: { showingSharedFoldersSheet = true }
                )
                .frame(minWidth: 360, maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(palette.background)

            if shouldShowPreviewBar {
                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)
                PreviewPreparationBar(quickLook: quickLook)
            }

            if viewModel.transferPresentation != nil || !wifiManager.activeWiFiTransfers.isEmpty || viewModel.lastCompletedNotice != nil || viewModel.needsRecovery {
                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)
                TransferFooterBar(
                    viewModel: viewModel,
                    onOpenTransfers: { showingTransfersSheet = true }
                )
            }
        }
        .background(
            QuickLookResponderAnchor(coordinator: quickLook)
                .frame(width: 0, height: 0)
        )
        .frame(minWidth: 960, minHeight: 600)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .environment(\.dbPalette, palette)
        .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        .onAppear {
            quickLook.installKeyboardMonitor(
                onSpacePressed: {
                    guard viewModel.activeFileDialog == nil, viewModel.pendingConflictPrompt == nil else { return }
                    viewModel.previewFocusedSelection()
                },
                onReturnPressed: {
                    guard viewModel.activeFileDialog == nil, viewModel.pendingConflictPrompt == nil, !quickLook.isPanelVisible else { return }
                    viewModel.promptRenameSelected()
                }
            )
            wifiManager.onOpenTextBridgeFromNotification = { pairId, _ in
                notificationPairId = pairId
                showingTextBridgeSheet = true
            }
        }
        .onChange(of: viewModel.appearancePreference) { _, _ in
            viewModel.applyAppearanceToWindows()
        }
        .sheet(isPresented: $showingSettingsSheet) {
            SettingsView(viewModel: viewModel, isModalSheet: true)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(isPresented: $showingTransfersSheet) {
            TransfersPanelSheet(viewModel: viewModel)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(isPresented: $showingWiFiPairingSheet) {
            WiFiPairingSheet(wifiManager: wifiManager)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(isPresented: $showingSharedFoldersSheet) {
            SharedFoldersSheet(viewModel: viewModel, wifiManager: wifiManager)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(isPresented: $showingTextBridgeSheet) {
            TextBridgeSheet(
                viewModel: viewModel,
                wifiManager: wifiManager,
                store: textBridgeStore,
                preferredPairId: notificationPairId
            )
            .environment(\.dbPalette, palette)
            .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(item: $wifiManager.pendingIncomingOffer) { offer in
            IncomingWiFiOfferSheet(
                offer: offer,
                initialDestination: viewModel.localDirectory
            ) { accept, chosenDir in
                wifiManager.resolveIncomingOffer(
                    offer: offer,
                    accept: accept,
                    destinationDirectory: chosenDir,
                    duplicateStrategy: .keepBoth
                )
            }
            .id(offer.id)
            .environment(\.dbPalette, palette)
            .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(item: unsupportedMetadataBinding) { metadata in
            UnsupportedPreviewSheet(metadata: metadata, icon: "doc.questionmark") {
                quickLook.dismissNotice()
            }
            .environment(\.dbPalette, palette)
            .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(item: activeSheetDialogBinding) { dialog in
            FileDialogSheetHost(dialog: dialog, viewModel: viewModel)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(item: $viewModel.pendingConflictPrompt) { conflict in
            TransferConflictDialog(conflict: conflict) { action, applyToAll in
                viewModel.resolveActiveConflict(action: action, applyToAll: applyToAll)
            }
            .id(conflict.id)
            .environment(\.dbPalette, palette)
            .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .alert(
            "Move to Trash?",
            isPresented: Binding(
                get: {
                    if case .confirmDeleteLocal = viewModel.activeFileDialog { return true }
                    return false
                },
                set: { if !$0 { viewModel.activeFileDialog = nil } }
            )
        ) {
            Button("Move to Trash", role: .destructive) {
                if case .confirmDeleteLocal(let items) = viewModel.activeFileDialog {
                    Task { await viewModel.deleteLocalItems(items) }
                }
            }
            Button("Cancel", role: .cancel) {
                viewModel.activeFileDialog = nil
            }
        } message: {
            if case .confirmDeleteLocal(let items) = viewModel.activeFileDialog {
                let targetLabel = items.count == 1 ? "\"\(items[0].name)\"" : "\(items.count) selected items"
                Text("Move \(targetLabel) on your Mac to the Trash? You can restore items from the Trash in Finder.")
            }
        }
        .alert(
            "Permanently Delete from Phone?",
            isPresented: Binding(
                get: {
                    if case .confirmDeleteRemote = viewModel.activeFileDialog { return true }
                    return false
                },
                set: { if !$0 { viewModel.activeFileDialog = nil } }
            )
        ) {
            Button("Delete Permanently", role: .destructive) {
                if case .confirmDeleteRemote(let items) = viewModel.activeFileDialog {
                    Task { await viewModel.deleteRemoteItems(items) }
                }
            }
            Button("Cancel", role: .cancel) {
                viewModel.activeFileDialog = nil
            }
        } message: {
            if case .confirmDeleteRemote(let items) = viewModel.activeFileDialog {
                let targetLabel = items.count == 1 ? "\"\(items[0].name)\"" : "\(items.count) selected items"
                let hasFolder = items.contains(where: \.isDirectory)
                if hasFolder {
                    Text("Permanently delete \(targetLabel) (including all contents inside selected folders) from your phone? Items deleted on Android cannot be recovered from Trash.")
                } else {
                    Text("Permanently delete \(targetLabel) from your phone? Items deleted on Android cannot be recovered from Trash.")
                }
            }
        }
        .alert(
            "Download Preview from Phone?",
            isPresented: Binding(
                get: { largePreviewConfirmationBinding.wrappedValue != nil },
                set: { if !$0 { quickLook.dismissNotice() } }
            ),
            presenting: largePreviewConfirmationBinding.wrappedValue
        ) { item in
            Button("Download & Preview") {
                viewModel.previewRemoteItem(item, allowLargeDownload: true)
            }
            Button("Cancel", role: .cancel) {
                quickLook.dismissNotice()
            }
        } message: { item in
            let sizeText = ByteCountFormatter.string(fromByteCount: Int64(clamping: item.size), countStyle: .file)
            Text("\"\(item.name)\" is \(sizeText). DroidBridge will download a temporary copy to preview it without modifying your files.")
        }
        .task {
            await viewModel.startup()
        }
    }

    private var activeSheetDialogBinding: Binding<AppViewModel.ActiveFileActionDialog?> {
        Binding(
            get: {
                switch viewModel.activeFileDialog {
                case .newFolder, .renameLocal, .renameRemote, .fileInfo:
                    return viewModel.activeFileDialog
                case .confirmDeleteLocal, .confirmDeleteRemote, nil:
                    return nil
                }
            },
            set: { newValue in
                if newValue == nil {
                    viewModel.activeFileDialog = nil
                    viewModel.fileDialogError = nil
                }
            }
        )
    }

    private var shouldShowPreviewBar: Bool {
        switch quickLook.preparationState {
        case .preparing, .failed:
            return true
        case .idle, .needsConfirmation, .unsupported:
            return false
        }
    }
}

extension PreviewMetadata: Identifiable {
    public var id: String { "\(sourceDescription):\(name):\(sizeBytes)" }
}

// MARK: - Top Header

private struct TopActionHeader: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var transferQueue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    @ObservedObject private var textBridgeStore: TextBridgeStore
    @Binding var showingSidebar: Bool
    let onOpenTransfers: () -> Void
    let onOpenWiFiPairing: () -> Void
    let onOpenTextBridge: () -> Void
    let onOpenSettings: () -> Void
    @Environment(\.dbPalette) private var palette

    init(
        viewModel: AppViewModel,
        showingSidebar: Binding<Bool>,
        onOpenTransfers: @escaping () -> Void,
        onOpenWiFiPairing: @escaping () -> Void,
        onOpenTextBridge: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self._transferQueue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self._textBridgeStore = ObservedObject(wrappedValue: viewModel.wifiManager.textBridgeStore)
        self._showingSidebar = showingSidebar
        self.onOpenTransfers = onOpenTransfers
        self.onOpenWiFiPairing = onOpenWiFiPairing
        self.onOpenTextBridge = onOpenTextBridge
        self.onOpenSettings = onOpenSettings
    }

    private var sendTitle: String {
        let count = viewModel.selectedLocalItems.count
        return count > 1 ? "Send \(count) Items" : "Send Files"
    }

    private var receiveTitle: String {
        let count = viewModel.selectedRemoteItems.count
        return count > 1 ? "Save \(count) Items" : "Save to Mac"
    }

    private var activeQueueCount: Int {
        (transferQueue.activeItem == nil ? 0 : 1) + transferQueue.pendingItems.count + wifiManager.activeWiFiTransfers.count
    }

    private var selectedDeviceMenuLabel: String {
        if case .wifi = viewModel.selectedTransport,
           let pid = viewModel.resolvedWiFiTargetPairID,
           let peer = wifiManager.trustedDevices.first(where: { $0.pairId == pid }) {
            return peer.name
        }
        return "USB"
    }

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            Button {
                showingSidebar.toggle()
            } label: {
                Image(systemName: "sidebar.left")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help(showingSidebar ? "Hide Mac Locations sidebar" : "Show Mac Locations sidebar")
            .accessibilityLabel(showingSidebar ? "Hide Mac sidebar" : "Show Mac sidebar")

            let resolvedPeer = viewModel.resolvedWiFiTargetPairID.flatMap { pid in
                wifiManager.trustedDevices.first(where: { $0.pairId == pid })
            }
            let serverListening: Bool = {
                if case .listening = wifiManager.serverState { return true }
                return false
            }()
            let peerState = wifiManager.peerConnectionState(for: resolvedPeer?.pairId)
            let usbConnected = viewModel.isUSBConnected
            let wifiConnected = viewModel.isWiFiConnected
            let selectedPeerConnected = peerState.isConnected
            let wifiDotColor: Color = switch peerState {
            case .connected: palette.success
            case .temporarilyUnavailable: palette.warning
            case .authRejected: palette.error
            case .notPaired, .disconnected, .unavailable: wifiConnected ? palette.success : palette.tertiaryText
            }
            let wifiLabel: String = {
                guard wifiManager.isEnabled else { return "Wi-Fi Off" }
                switch peerState {
                case .notPaired: return "Not Paired"
                case .connected: return "Connected (Wi-Fi)"
                case .temporarilyUnavailable: return "Temporarily Unavailable"
                case .disconnected: return serverListening ? "Disconnected" : "Starting…"
                case .unavailable: return "Unavailable"
                case .authRejected: return "Authentication Rejected"
                }
            }()

            TransportSegmentedControl(
                isWiFiSelected: viewModel.isUsingWiFiTransport,
                usbDotColor: usbConnected ? palette.success : palette.tertiaryText,
                wifiDotColor: wifiDotColor,
                isLockedDuringTransfer: viewModel.isAnyTransferActive,
                onSelectUSB: { viewModel.selectTransport(.usb, byUser: true) },
                onSelectWiFi: { viewModel.selectTransport(.wifi(viewModel.activeWiFiTargetPairID), byUser: true) }
            )

            DeviceConnectionHeaderBadge(
                status: viewModel.connectionStatus,
                isWiFiMode: viewModel.isUsingWiFiTransport,
                wifiPeerName: resolvedPeer?.name,
                wifiAvailableLabel: wifiLabel,
                wifiIndicatorColor: wifiDotColor,
                usbReady: usbConnected,
                wifiConnected: selectedPeerConnected
            )

            Spacer(minLength: DroidBridgeSpacing.md)

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button(action: onOpenWiFiPairing) {
                    HStack(spacing: 4) {
                        Image(systemName: wifiManager.isEnabled ? "wifi" : "wifi.slash")
                            .foregroundStyle(wifiManager.trustedDevices.isEmpty ? palette.primaryText : palette.success)
                        Text(wifiManager.trustedDevices.isEmpty ? "Wi-Fi Pair" : "Wi-Fi (\(wifiManager.trustedDevices.count))")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .help("Pair or manage trusted Android devices over Wi-Fi")
                .accessibilityLabel("Wi-Fi Pairing")

                if wifiManager.isEnabled {
                    Button(action: onOpenTextBridge) {
                        HStack(spacing: 4) {
                            Image(systemName: "text.bubble")
                                .foregroundStyle(textBridgeStore.unreadCount > 0 ? palette.primaryAccent : palette.primaryText)
                            Text(textBridgeStore.unreadCount > 0 ? "Text (\(textBridgeStore.unreadCount))" : "Text Bridge")
                                .lineLimit(1)
                        }
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .help("Send and receive text snippets wirelessly")
                    .accessibilityLabel("Text Bridge")
                }

                Button(action: onOpenTransfers) {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down.circle")
                        Text(activeQueueCount > 0 ? "Transfers (\(activeQueueCount))" : "Transfers")
                            .lineLimit(1)
                    }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .fixedSize(horizontal: true, vertical: false)
                .help("View transfer queue and history")
                .accessibilityLabel("Transfers")

                let uploadIsPrimary = viewModel.canUpload && (viewModel.focusedPane == .mac || !viewModel.canDownload)
                let downloadIsPrimary = viewModel.canDownload && (viewModel.focusedPane == .android || !viewModel.canUpload)

                Group {
                    if uploadIsPrimary {
                        Button {
                            Task { await viewModel.uploadSelectedLocalItems() }
                        } label: {
                            Label(sendTitle, systemImage: "arrow.right")
                                .lineLimit(1)
                        }
                        .buttonStyle(DroidBridgePrimaryButtonStyle())
                    } else {
                        Button {
                            Task { await viewModel.uploadSelectedLocalItems() }
                        } label: {
                            Label(sendTitle, systemImage: "arrow.right")
                                .lineLimit(1)
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!viewModel.canUpload)
                .help("Copy selected Mac files or folders to your phone")
                .accessibilityLabel(sendTitle)

                Group {
                    if downloadIsPrimary {
                        Button {
                            Task { await viewModel.downloadSelectedRemoteItems() }
                        } label: {
                            Label(receiveTitle, systemImage: "arrow.left")
                                .lineLimit(1)
                        }
                        .buttonStyle(DroidBridgePrimaryButtonStyle())
                    } else {
                        Button {
                            Task { await viewModel.downloadSelectedRemoteItems() }
                        } label: {
                            Label(receiveTitle, systemImage: "arrow.left")
                                .lineLimit(1)
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }
                .fixedSize(horizontal: true, vertical: false)
                .disabled(!viewModel.canDownload)
                .help("Copy selected phone files or folders to your Mac")
                .accessibilityLabel(receiveTitle)

                if viewModel.needsRecovery {
                    Button {
                        Task { await viewModel.recoverSession() }
                    } label: {
                        Label("Recover", systemImage: "arrow.triangle.2.circlepath")
                            .lineLimit(1)
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityLabel("Recover phone connection")
                }

                Button {
                    Task {
                        await viewModel.refreshLocal()
                        await viewModel.connectToDeviceIfAvailable()
                    }
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(viewModel.transferPhase.isActive)
                .help("Refresh Mac and phone folders")
                .accessibilityLabel("Refresh")

                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .help("Appearance and preferences")
                .accessibilityLabel("Settings")
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.md)
        .padding(.vertical, DroidBridgeSpacing.sm)
        .background(palette.navigationSurface)
    }
}

private struct TransportSegmentedControl: View {
    let isWiFiSelected: Bool
    let usbDotColor: Color
    let wifiDotColor: Color
    let isLockedDuringTransfer: Bool
    let onSelectUSB: () -> Void
    let onSelectWiFi: () -> Void
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: 2) {
            segmentButton(
                title: "USB",
                systemImage: "cable.connector",
                dotColor: usbDotColor,
                selected: !isWiFiSelected,
                action: onSelectUSB
            )
            segmentButton(
                title: "Wi-Fi",
                systemImage: "wifi",
                dotColor: wifiDotColor,
                selected: isWiFiSelected,
                action: onSelectWiFi
            )
        }
        .padding(3)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
        )
        .disabled(isLockedDuringTransfer)
        .opacity(isLockedDuringTransfer ? 0.65 : 1.0)
        .help(isLockedDuringTransfer ? "Finish or cancel the active transfer before switching connection mode" : "Switch between USB and Wi-Fi transfer")
    }

    private func segmentButton(
        title: String,
        systemImage: String,
        dotColor: Color,
        selected: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                ZStack {
                    if selected {
                        Circle()
                            .fill(palette.onPrimary.opacity(0.9))
                            .frame(width: 9, height: 9)
                    }
                    Circle()
                        .fill(dotColor)
                        .frame(width: 6.5, height: 6.5)
                }
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .semibold))
                Text(title)
                    .font(.callout.weight(selected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, 4)
            .foregroundStyle(selected ? palette.onPrimary : palette.primaryText)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control - 2, style: .continuous)
                    .fill(selected ? palette.primaryAccent : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("\(title) mode")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct DeviceConnectionHeaderBadge: View {
    let status: ConnectionStatus
    var isWiFiMode: Bool = false
    var wifiPeerName: String? = nil
    var wifiAvailableLabel: String = ""
    var wifiIndicatorColor: Color = .gray
    var usbReady: Bool = false
    var wifiConnected: Bool = false
    @Environment(\.dbPalette) private var palette

    private var indicatorColor: Color {
        if isWiFiMode {
            return wifiIndicatorColor
        }
        switch status {
        case .connected:
            return palette.success
        case .searching:
            return palette.primaryAccent
        case .lockedOrStorageUnavailable, .recoveryRequired:
            return palette.warning
        case .disconnected:
            return palette.tertiaryText
        case .error:
            return palette.error
        }
    }

    var body: some View {
        let displayTitle = isWiFiMode ? (wifiPeerName ?? "No Paired Phone") : status.deviceDisplayName
        let displaySubtitle = isWiFiMode ? wifiAvailableLabel : status.label
        let iconName = isWiFiMode ? "iphone.radiowaves.left.and.right" : "iphone"
        let activeIcon = (isWiFiMode && wifiConnected) || (!isWiFiMode && usbReady)

        HStack(spacing: DroidBridgeSpacing.xs) {
            Image(systemName: iconName)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(activeIcon ? palette.primaryAccent : palette.secondaryText)

            VStack(alignment: .leading, spacing: 1) {
                Text(displayTitle)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 7, height: 7)
                    Text(displaySubtitle)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(displayTitle), \(displaySubtitle)")
    }
}

// MARK: - Mac Pane

private struct LocalMacPane: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var thumbnailService: ThumbnailService
    let showingSidebar: Bool
    let onOpenSharedFolders: () -> Void
    let onOpenTextBridge: () -> Void
    let onOpenTransfers: () -> Void
    @Environment(\.dbPalette) private var palette
    @State private var isPaneDropTargeted = false
    @State private var targetedFolderID: URL?

    init(
        viewModel: AppViewModel,
        showingSidebar: Bool,
        onOpenSharedFolders: @escaping () -> Void = {},
        onOpenTextBridge: @escaping () -> Void = {},
        onOpenTransfers: @escaping () -> Void = {}
    ) {
        self.viewModel = viewModel
        self._thumbnailService = ObservedObject(wrappedValue: viewModel.thumbnailService)
        self.showingSidebar = showingSidebar
        self.onOpenSharedFolders = onOpenSharedFolders
        self.onOpenTextBridge = onOpenTextBridge
        self.onOpenTransfers = onOpenTransfers
    }

    private var isDropAllowed: Bool {
        viewModel.isRemoteBrowserReady && !viewModel.transferPhase.isActive
    }

    var body: some View {
        HStack(spacing: 0) {
            if showingSidebar {
                MacLocationsSidebar(
                    viewModel: viewModel,
                    onChooseFolder: chooseFolder,
                    onOpenSharedFolders: onOpenSharedFolders,
                    onOpenTextBridge: onOpenTextBridge,
                    onOpenTransfers: onOpenTransfers
                )
                Rectangle()
                    .fill(palette.border)
                    .frame(width: 1)
            }

            VStack(spacing: 0) {
                NavigationToolbarHeader(
                    title: "Mac",
                    isFocused: viewModel.focusedPane == .mac,
                    selectionCount: viewModel.localSelection.count,
                    viewMode: Binding(
                        get: { viewModel.localViewMode },
                        set: { viewModel.setLocalViewMode($0) }
                    ),
                    canGoBack: viewModel.canGoLocalBack,
                    canGoForward: viewModel.canGoLocalForward,
                    canGoUp: viewModel.canGoLocalUp,
                    canGoHome: true,
                    canRefresh: true,
                    canNewFolder: viewModel.canCreateFolder(in: .mac),
                    onBack: { Task { await viewModel.navigateLocalBack() } },
                    onForward: { Task { await viewModel.navigateLocalForward() } },
                    onUp: { Task { await viewModel.navigateLocalUp() } },
                    onHome: { Task { await viewModel.navigateLocalHome() } },
                    onRefresh: { Task { await viewModel.refreshLocal() } },
                    onNewFolder: { viewModel.promptNewFolder(in: .mac) },
                    extraControl: nil
                )

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                LocalBreadcrumbBar(
                    segments: viewModel.localBreadcrumbs,
                    fullPath: viewModel.localDirectory.path
                ) { segment in
                    Task { await viewModel.navigateLocal(to: segment.url) }
                }

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                PaneSearchFilterSortBar(
                    searchQuery: $viewModel.localSearchQuery,
                    filter: $viewModel.localFilter,
                    sort: $viewModel.localSort,
                    viewMode: viewModel.localViewMode,
                    gridTileSize: Binding(
                        get: { viewModel.gridTileSize },
                        set: { viewModel.setGridTileSize($0) }
                    ),
                    displayedCount: viewModel.displayedLocalItems.count,
                    totalCount: viewModel.localItems.count
                )

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                macContentBody
                    .overlay(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                            .stroke(
                                isPaneDropTargeted && targetedFolderID == nil
                                    ? palette.primaryAccent
                                    : Color.clear,
                                lineWidth: 2
                            )
                            .padding(2)
                    )
                    .overlay(
                        LocalRemoteDropOverlay(
                            coordinator: viewModel.finderPromiseCoordinator,
                            isAllowed: isDropAllowed,
                            onTargetChanged: { isTargeted, hoveredFolderURL in
                                if !isTargeted {
                                    isPaneDropTargeted = false
                                    targetedFolderID = nil
                                } else if let hoveredFolderURL {
                                    isPaneDropTargeted = true
                                    targetedFolderID = hoveredFolderURL.standardizedFileURL.resolvingSymlinksInPath()
                                } else {
                                    isPaneDropTargeted = true
                                    targetedFolderID = nil
                                }
                            },
                            onDropPayload: { payload, targetFolderURL in
                                await viewModel.handleRemoteDropToLocal(payload: payload, targetFolderURL: targetFolderURL)
                            }
                        )
                    )
            }
        }
        .background(palette.surface)
        .onTapGesture {
            viewModel.focusedPane = .mac
        }
    }

    @ViewBuilder
    private var macContentBody: some View {
        let items = viewModel.displayedLocalItems
        if let err = viewModel.localErrorMessage {
            PaneNoticeView(
                icon: viewModel.isLocalPermissionDenied ? "lock.shield" : "exclamationmark.triangle",
                tone: .warning,
                title: viewModel.isLocalPermissionDenied ? "Permission Required" : "Cannot Open Folder",
                message: err,
                actionTitle: viewModel.isLocalPermissionDenied ? "Choose Accessible Folder…" : "Go to Home",
                action: {
                    if viewModel.isLocalPermissionDenied {
                        chooseFolder()
                    } else {
                        Task { await viewModel.navigateLocalHome() }
                    }
                }
            )
        } else if viewModel.isLoadingLocal && viewModel.localItems.isEmpty {
            ProgressView("Loading Mac files…")
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.surface)
        } else if viewModel.localItems.isEmpty {
            PaneNoticeView(
                icon: "folder",
                tone: .neutral,
                title: "Empty Folder",
                message: isDropAllowed ? "This folder is empty. Drop phone files here to save them." : "This folder has no visible files."
            )
        } else if items.isEmpty {
            PaneNoticeView(
                icon: "magnifyingglass",
                tone: .neutral,
                title: "No Matching Items",
                message: "No files or folders match your current search or filter.",
                actionTitle: "Clear Search & Filter",
                action: {
                    viewModel.localSearchQuery = ""
                    viewModel.localFilter = .all
                }
            )
        } else {
            ScrollView {
                if viewModel.localViewMode == .grid {
                    let tileSize = CGFloat(viewModel.gridTileSize)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize + 24), spacing: DroidBridgeSpacing.sm)],
                        spacing: DroidBridgeSpacing.sm
                    ) {
                        ForEach(items) { item in
                            localItemView(item, isGrid: true, tileWidth: tileSize)
                        }
                    }
                    .padding(DroidBridgeSpacing.sm)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(items) { item in
                            localItemView(item, isGrid: false, tileWidth: 0)
                        }
                    }
                    .padding(DroidBridgeSpacing.xs)
                }
            }
            .background(isPaneDropTargeted && targetedFolderID == nil ? palette.selectedSurface.opacity(0.35) : palette.surface)
            .contextMenu {
                Button("New Folder…") {
                    viewModel.promptNewFolder(in: .mac)
                }
                .disabled(!viewModel.canCreateFolder(in: .mac))

                Button("Paste") {
                    Task { await viewModel.paste(into: .mac) }
                }
                .disabled(!viewModel.canPaste(into: .mac))

                Divider()

                Button("Refresh") {
                    Task { await viewModel.refreshLocal() }
                }
            }
        }
    }

    @ViewBuilder
    private func localItemView(_ item: LocalFileItem, isGrid: Bool, tileWidth: CGFloat) -> some View {
        let isSelected = viewModel.localSelection.selectedIDs.contains(item.id)
        let isFolderTarget = item.isDirectory && targetedFolderID == item.id
        let thumb = viewModel.localThumbnailImage(for: item)
        let fallbackIcon = sfSymbol(forCategory: FileTypeClassifier.category(for: item), isDirectory: item.isDirectory)

        Group {
            if isGrid {
                SelectableGridTile(
                    name: item.name,
                    isDirectory: item.isDirectory,
                    size: item.size,
                    modifiedAt: item.modifiedAt,
                    thumbnail: thumb,
                    fallbackSymbol: fallbackIcon,
                    tileWidth: tileWidth,
                    isSelected: isSelected,
                    isDropTargeted: isFolderTarget
                )
            } else {
                SelectableBrowserRow(
                    name: item.name,
                    isDirectory: item.isDirectory,
                    size: item.size,
                    modifiedAt: item.modifiedAt,
                    thumbnail: thumb,
                    fallbackSymbol: fallbackIcon,
                    isSelected: isSelected,
                    isDropTargeted: isFolderTarget
                )
            }
        }
        .onAppear {
            if !item.isDirectory {
                viewModel.requestLocalThumbnail(for: item)
            }
        }
        .onTapGesture(count: 2) {
            viewModel.focusedPane = .mac
            if item.isDirectory {
                Task { await viewModel.openLocalItem(item) }
            } else {
                viewModel.handleLocalRowClick(item, commandPressed: false, shiftPressed: false)
                viewModel.previewLocalItem(item)
            }
        }
        .onTapGesture {
            let flags = NSEvent.modifierFlags
            viewModel.handleLocalRowClick(
                item,
                commandPressed: flags.contains(.command),
                shiftPressed: flags.contains(.shift)
            )
        }
        .contextMenu {
            let effectiveItems: [LocalFileItem] = isSelected && !viewModel.selectedLocalItems.isEmpty
                ? viewModel.selectedLocalItems
                : [item]
            if item.isDirectory {
                Button("Open Folder") {
                    Task { await viewModel.openLocalItem(item) }
                }
                if viewModel.wifiManager.isEnabled && !viewModel.wifiManager.trustedDevices.isEmpty && effectiveItems.count == 1 {
                    Button("Share with Phone (Read-Only)") {
                        _ = viewModel.shareMacFolderWithPhone(item)
                    }
                }
            } else if PreviewSupportClassifier.isSupported(
                fileName: item.name,
                isDirectory: item.isDirectory,
                contentType: item.contentType
            ) {
                Button("Preview") {
                    viewModel.handleLocalRowClick(item, commandPressed: false, shiftPressed: false)
                    viewModel.previewLocalItem(item)
                }
            }

            Divider()

            Button("Send to Phone") {
                if !isSelected {
                    viewModel.handleLocalRowClick(item, commandPressed: false, shiftPressed: false)
                }
                Task { await viewModel.uploadSelectedLocalItems() }
            }
            .disabled(!viewModel.canSendLocalToActiveTarget)

            Button(effectiveItems.count > 1 ? "Copy \(effectiveItems.count) Items" : "Copy") {
                viewModel.focusedPane = .mac
                viewModel.copyLocalItems(effectiveItems)
            }

            if item.isDirectory && viewModel.canPaste(into: .mac) {
                Button("Paste into \"\(item.name)\"") {
                    Task { await viewModel.paste(into: .mac, targetLocalDir: item.url) }
                }
            }

            if effectiveItems.count == 1 {
                Button("Rename…") {
                    viewModel.promptRename(localItem: item)
                }
            }

            Button("New Folder…") {
                viewModel.promptNewFolder(in: .mac)
            }

            if effectiveItems.count == 1 {
                Button("Get Info") {
                    viewModel.showInfo(forLocal: item)
                }
            }

            Divider()

            Button(effectiveItems.count > 1 ? "Move \(effectiveItems.count) Items to Trash" : "Move to Trash", role: .destructive) {
                viewModel.promptDelete(localItems: effectiveItems)
            }
        }
        .onDrag {
            viewModel.focusedPane = .mac
            let urls = viewModel.localDragURLs(startingFrom: item)
            return makeLocalDragItemProvider(for: urls)
        }
        .background {
            if item.isDirectory {
                LocalFolderDropMarkerOverlay(
                    coordinator: viewModel.finderPromiseCoordinator,
                    folderURL: item.url
                )
            }
        }
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = viewModel.localDirectory
        panel.prompt = "Select Folder"
        if panel.runModal() == .OK, let url = panel.url {
            Task { await viewModel.navigateLocal(to: url) }
        }
    }
}

private struct MacLocationsSidebar: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var wifiManager: WiFiManager
    @ObservedObject private var textBridgeStore: TextBridgeStore
    @ObservedObject private var transferQueue: TransferQueueCoordinator
    let onChooseFolder: () -> Void
    let onOpenSharedFolders: () -> Void
    let onOpenTextBridge: () -> Void
    let onOpenTransfers: () -> Void
    @Environment(\.dbPalette) private var palette

    init(
        viewModel: AppViewModel,
        onChooseFolder: @escaping () -> Void,
        onOpenSharedFolders: @escaping () -> Void,
        onOpenTextBridge: @escaping () -> Void,
        onOpenTransfers: @escaping () -> Void
    ) {
        self.viewModel = viewModel
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self._textBridgeStore = ObservedObject(wrappedValue: viewModel.wifiManager.textBridgeStore)
        self._transferQueue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self.onChooseFolder = onChooseFolder
        self.onOpenSharedFolders = onOpenSharedFolders
        self.onOpenTextBridge = onOpenTextBridge
        self.onOpenTransfers = onOpenTransfers
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
                    SidebarGroupView(
                        title: "Favorites",
                        locations: viewModel.favoriteLocations,
                        currentDirectory: viewModel.localDirectory
                    ) { url in
                        Task { await viewModel.navigateLocal(to: url) }
                    }

                    if !viewModel.mountedVolumeLocations.isEmpty {
                        SidebarGroupView(
                            title: "Locations",
                            locations: viewModel.mountedVolumeLocations,
                            currentDirectory: viewModel.localDirectory
                        ) { url in
                            Task { await viewModel.navigateLocal(to: url) }
                        }
                    }

                    if wifiManager.isEnabled {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("TOOLS")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.tertiaryText)
                                .padding(.horizontal, DroidBridgeSpacing.xs)
                                .padding(.top, DroidBridgeSpacing.xs)

                            sidebarActionRow(
                                title: "Text Bridge",
                                symbol: "text.bubble",
                                badge: textBridgeStore.unreadCount,
                                action: onOpenTextBridge
                            )
                            sidebarActionRow(
                                title: "Shared Folders",
                                symbol: "folder.badge.person.crop",
                                badge: viewModel.activeWiFiTargetPairID.map {
                                    wifiManager.macGrants(for: $0).count + wifiManager.androidGrants(for: $0).count
                                } ?? 0,
                                action: onOpenSharedFolders
                            )
                            sidebarActionRow(
                                title: "Transfers",
                                symbol: "arrow.up.arrow.down.circle",
                                badge: (transferQueue.activeItem == nil ? 0 : 1) + transferQueue.pendingItems.count + wifiManager.activeWiFiTransfers.count,
                                action: onOpenTransfers
                            )
                        }
                    }
                }
                .padding(.horizontal, DroidBridgeSpacing.xs)
                .padding(.vertical, DroidBridgeSpacing.sm)
            }

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            HStack {
                Button(action: onChooseFolder) {
                    Label("Go to Folder…", systemImage: "folder.badge.plus")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(palette.secondaryText)
                .help("Open any accessible folder on this Mac")
                Spacer()
            }
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, DroidBridgeSpacing.xs)
        }
        .frame(width: 152)
        .background(palette.navigationSurface)
    }

    @ViewBuilder
    private func sidebarActionRow(title: String, symbol: String, badge: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Image(systemName: symbol)
                    .font(.caption)
                    .foregroundStyle(badge > 0 ? palette.primaryAccent : palette.secondaryText)
                    .frame(width: 16)
                Text(title)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Spacer(minLength: 4)
                if badge > 0 {
                    Text("\(badge)")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(palette.primaryAccent)
                        .monospacedDigit()
                }
            }
            .padding(.horizontal, DroidBridgeSpacing.xs)
            .padding(.vertical, 5)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

private struct SidebarGroupView: View {
    let title: String
    let locations: [MacQuickLocation]
    let currentDirectory: URL
    let onSelect: (URL) -> Void
    @Environment(\.dbPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title.uppercased())
                .font(.caption2.weight(.semibold))
                .foregroundStyle(palette.tertiaryText)
                .padding(.horizontal, DroidBridgeSpacing.xs)
                .padding(.bottom, 2)

            ForEach(locations) { loc in
                let isCurrent = loc.url == currentDirectory
                Button {
                    onSelect(loc.url)
                } label: {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Image(systemName: loc.systemImage)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(isCurrent ? palette.primaryAccent : palette.secondaryText)
                            .frame(width: 16)
                        Text(loc.title)
                            .font(.callout)
                            .foregroundStyle(isCurrent ? palette.primaryText : palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.tail)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, DroidBridgeSpacing.xs)
                    .padding(.vertical, 5)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(isCurrent ? palette.selectedSurface : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(loc.title)
                .accessibilityAddTraits(isCurrent ? .isSelected : [])
            }
        }
    }
}

// MARK: - Android Pane

private struct RemoteAndroidPane: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var thumbnailService: ThumbnailService
    @ObservedObject private var wifiManager: WiFiManager
    let onOpenSharedFolders: () -> Void
    @Environment(\.dbPalette) private var palette
    @State private var isPaneDropTargeted = false
    @State private var targetedFolderID: RemoteItemID?
    @State private var showingPairingFromPane = false

    init(viewModel: AppViewModel, onOpenSharedFolders: @escaping () -> Void = {}) {
        self.viewModel = viewModel
        self.onOpenSharedFolders = onOpenSharedFolders
        self._thumbnailService = ObservedObject(wrappedValue: viewModel.thumbnailService)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
    }

    private var isDropAllowed: Bool {
        if viewModel.isUsingWiFiTransport {
            return viewModel.isWiFiBrowsingActive ? !viewModel.transferPhase.isActive : viewModel.canAcceptWiFiDropOrPaste
        }
        return viewModel.connectionStatus.isReady &&
            !viewModel.transferPhase.isActive &&
            viewModel.selectedStorageID != nil
    }

    private var storageCaption: String {
        guard let storage = viewModel.currentStorage else {
            return viewModel.isUsingWiFiTransport ? "No shared folders on phone" : "Connect your phone via USB"
        }
        if viewModel.isUsingWiFiTransport {
            return "\(storage.name) • Wi-Fi"
        }
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.totalBytes), countStyle: .file)
        let free = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.freeBytes), countStyle: .file)
        return "\(storage.name) • \(free) free of \(total)"
    }

    var body: some View {
        VStack(spacing: 0) {
            if !viewModel.isUsingWiFiTransport || viewModel.isWiFiBrowsingActive {
                NavigationToolbarHeader(
                    title: "Phone",
                    subtitle: storageCaption,
                    isFocused: viewModel.focusedPane == .android,
                    selectionCount: viewModel.remoteSelection.count,
                    viewMode: Binding(
                        get: { viewModel.remoteViewMode },
                        set: { viewModel.setRemoteViewMode($0) }
                    ),
                    canGoBack: viewModel.canGoRemoteBack,
                    canGoForward: viewModel.canGoRemoteForward,
                    canGoUp: viewModel.canGoRemoteUp,
                    canGoHome: viewModel.canGoRemoteHome,
                    canRefresh: !viewModel.transferPhase.isActive,
                    canNewFolder: viewModel.canCreateFolder(in: .android),
                    onBack: { Task { await viewModel.navigateRemoteBack() } },
                    onForward: { Task { await viewModel.navigateRemoteForward() } },
                    onUp: { Task { await viewModel.navigateRemoteUp() } },
                    onHome: { Task { await viewModel.navigateRemoteToRoot() } },
                    onRefresh: { Task { await viewModel.refreshRemote() } },
                    onNewFolder: { viewModel.promptNewFolder(in: .android) },
                    extraControl: storageMenu
                )

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                if viewModel.isRemoteBrowserReady && !viewModel.remoteBreadcrumbs.isEmpty {
                    RemoteBreadcrumbBar(segments: viewModel.remoteBreadcrumbs) { segment in
                        Task { await viewModel.navigateRemote(toBreadcrumbIndex: segment.index) }
                    }

                    Rectangle()
                        .fill(palette.border)
                        .frame(height: 1)
                }

                if viewModel.isRemoteBrowserReady {
                    PaneSearchFilterSortBar(
                        searchQuery: $viewModel.remoteSearchQuery,
                        filter: $viewModel.remoteFilter,
                        sort: $viewModel.remoteSort,
                        viewMode: viewModel.remoteViewMode,
                        gridTileSize: Binding(
                            get: { viewModel.gridTileSize },
                            set: { viewModel.setGridTileSize($0) }
                        ),
                        displayedCount: viewModel.displayedRemoteItems.count,
                        totalCount: viewModel.remoteItems.count
                    )

                    Rectangle()
                        .fill(palette.border)
                        .frame(height: 1)
                }
            }

            remoteContentBody
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(
                            isPaneDropTargeted && targetedFolderID == nil
                                ? palette.primaryAccent
                                : Color.clear,
                            lineWidth: 2
                        )
                        .padding(2)
                )
                .onDrop(
                    of: [.droidBridgeLocalBatch, .fileURL],
                    delegate: RemotePaneDropDelegate(
                        targetFolder: nil,
                        isAllowed: isDropAllowed,
                        onTargetChanged: { targeted in
                            isPaneDropTargeted = targeted
                        },
                        onDropURLs: { urls in
                            await viewModel.handleLocalDropToRemote(rawURLs: urls, targetFolder: nil)
                        }
                    )
                )
        }
        .background(palette.surface)
        .sheet(isPresented: $showingPairingFromPane) {
            WiFiPairingSheet(wifiManager: wifiManager)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .onChange(of: viewModel.gridTileSize) { _, _ in
            viewModel.requestVisibleRemoteThumbnails()
        }
        .onTapGesture {
            viewModel.focusedPane = .android
        }
    }

    @ViewBuilder
    private var remoteContentBody: some View {
        let items = viewModel.displayedRemoteItems
        if case .wifi = viewModel.selectedTransport, !viewModel.isWiFiBrowsingActive {
            wifiTargetPaneView(pairId: viewModel.resolvedWiFiTargetPairID)
        } else if !viewModel.isUsingWiFiTransport && viewModel.needsRecovery {
            PaneNoticeView(
                icon: "arrow.triangle.2.circlepath",
                tone: .warning,
                title: "Connection Reset Required",
                message: "Your previous transfer was cancelled mid-stream. Reset the connection to keep browsing.",
                actionTitle: "Recover Connection",
                action: { Task { await viewModel.recoverSession() } }
            )
        } else if !viewModel.isUsingWiFiTransport, case .disconnected = viewModel.connectionStatus {
            PaneNoticeView(
                icon: "cable.connector.slash",
                tone: .neutral,
                title: "Phone Not Connected",
                message: "Connect your Android phone with a USB cable, unlock it, and choose File Transfer.",
                actionTitle: "Check Again",
                action: { Task { await viewModel.checkConnectionNow() } }
            )
        } else if !viewModel.isUsingWiFiTransport, case .lockedOrStorageUnavailable(let msg) = viewModel.connectionStatus {
            PaneNoticeView(
                icon: "lock.iphone",
                tone: .warning,
                title: "Unlock Your Phone",
                message: msg,
                actionTitle: "Try Again",
                action: { Task { await viewModel.connectToDeviceIfAvailable() } }
            )
        } else if !viewModel.isUsingWiFiTransport, case .error(let msg) = viewModel.connectionStatus {
            PaneNoticeView(
                icon: "exclamationmark.triangle",
                tone: .error,
                title: "Couldn't Connect",
                message: msg,
                actionTitle: "Reconnect",
                action: { Task { await viewModel.connectToDeviceIfAvailable() } }
            )
        } else if viewModel.isLoadingRemote && viewModel.remoteItems.isEmpty {
            ProgressView("Loading phone files…")
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.surface)
        } else if let err = viewModel.remoteErrorMessage {
            PaneNoticeView(
                icon: "exclamationmark.triangle",
                tone: .warning,
                title: "Couldn't Load Folder",
                message: err,
                actionTitle: "Retry",
                action: { Task { await viewModel.refreshRemote() } }
            )
        } else if viewModel.remoteItems.isEmpty {
            PaneNoticeView(
                icon: "folder",
                tone: .neutral,
                title: "Empty Folder",
                message: isDropAllowed
                    ? "This folder on your phone is empty. Drop Mac or Finder files here to send them."
                    : "This folder on your phone is empty."
            )
        } else if items.isEmpty {
            PaneNoticeView(
                icon: "magnifyingglass",
                tone: .neutral,
                title: "No Matching Items",
                message: "No files or folders match your current search or filter.",
                actionTitle: "Clear Search & Filter",
                action: {
                    viewModel.remoteSearchQuery = ""
                    viewModel.remoteFilter = .all
                }
            )
        } else {
            ScrollView {
                if viewModel.remoteViewMode == .grid {
                    let tileSize = CGFloat(viewModel.gridTileSize)
                    LazyVGrid(
                        columns: [GridItem(.adaptive(minimum: tileSize, maximum: tileSize + 24), spacing: DroidBridgeSpacing.sm)],
                        spacing: DroidBridgeSpacing.sm
                    ) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            remoteItemView(item, index: index, isGrid: true, tileWidth: tileSize)
                        }
                    }
                    .padding(DroidBridgeSpacing.sm)
                } else {
                    LazyVStack(spacing: 2) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                            remoteItemView(item, index: index, isGrid: false, tileWidth: 0)
                        }
                    }
                    .padding(DroidBridgeSpacing.xs)
                }
            }
            .background(isPaneDropTargeted && targetedFolderID == nil ? palette.selectedSurface.opacity(0.35) : palette.surface)
            .contextMenu {
                Button("New Folder…") {
                    viewModel.promptNewFolder(in: .android)
                }
                .disabled(!viewModel.canCreateFolder(in: .android))

                Button("Paste") {
                    Task { await viewModel.paste(into: .android) }
                }
                .disabled(!viewModel.canPaste(into: .android))

                Divider()

                Button("Refresh") {
                    Task { await viewModel.refreshRemote() }
                }
                .disabled(!viewModel.connectionStatus.isReady || viewModel.transferPhase.isActive)
            }
        }
    }

    @ViewBuilder
    private func remoteItemView(_ item: RemoteItem, index: Int, isGrid: Bool, tileWidth: CGFloat) -> some View {
        let isSelected = viewModel.remoteSelection.selectedIDs.contains(item.id)
        let isFolderTarget = item.isDirectory && targetedFolderID == item.id
        let thumb = viewModel.remoteThumbnailImage(for: item)
        let fallbackIcon = sfSymbol(forCategory: FileTypeClassifier.category(for: item), isDirectory: item.isDirectory)

        Group {
            if isGrid {
                SelectableGridTile(
                    name: item.name,
                    isDirectory: item.isDirectory,
                    size: item.size,
                    modifiedAt: item.modifiedAt,
                    thumbnail: thumb,
                    fallbackSymbol: fallbackIcon,
                    tileWidth: tileWidth,
                    isSelected: isSelected,
                    isDropTargeted: isFolderTarget
                )
            } else {
                SelectableBrowserRow(
                    name: item.name,
                    isDirectory: item.isDirectory,
                    size: item.size,
                    modifiedAt: item.modifiedAt,
                    thumbnail: thumb,
                    fallbackSymbol: fallbackIcon,
                    isSelected: isSelected,
                    isDropTargeted: isFolderTarget
                )
            }
        }
        .onAppear {
            if !item.isDirectory {
                viewModel.requestRemoteThumbnail(for: item, atVisibleIndex: index)
            }
        }
        .overlay(
            RemotePromiseInteractionOverlay(
                item: item,
                isDragEnabled: viewModel.connectionStatus.isReady && !viewModel.needsRecovery && viewModel.transferPhase != .cancelling,
                onSingleClick: { cmd, shift in
                    viewModel.handleRemoteRowClick(item, commandPressed: cmd, shiftPressed: shift)
                },
                onDoubleClick: {
                    viewModel.focusedPane = .android
                    if item.isDirectory {
                        Task { await viewModel.openRemoteItem(item) }
                    } else {
                        viewModel.handleRemoteRowClick(item, commandPressed: false, shiftPressed: false)
                        viewModel.previewRemoteItem(item)
                    }
                },
                onStartDrag: { nsView, event, downPoint in
                    guard let payload = viewModel.remoteDragPayload(startingFrom: item) else { return }
                    let draggedItems = viewModel.remoteDragItems(startingFrom: item)
                    let origin = NSRect(x: downPoint.x - 20, y: downPoint.y - 20, width: 40, height: 40)
                    let draggingItems = viewModel.finderPromiseCoordinator.makeDraggingItems(
                        for: draggedItems,
                        payload: payload,
                        originFrame: origin
                    )
                    guard !draggingItems.isEmpty else { return }
                    viewModel.finderPromiseCoordinator.beginDragTracking(payload: payload)
                    nsView.beginDraggingSession(with: draggingItems, event: event, source: viewModel.finderPromiseCoordinator)
                    if viewModel.focusedPane != .android {
                        viewModel.focusedPane = .android
                    }
                }
            )
        )
        .contextMenu {
            let effectiveItems: [RemoteItem] = isSelected && !viewModel.selectedRemoteItems.isEmpty
                ? viewModel.selectedRemoteItems
                : [item]
            if item.isDirectory {
                Button("Open Folder") {
                    Task { await viewModel.openRemoteItem(item) }
                }
            } else if PreviewSupportClassifier.isSupported(
                fileName: item.name,
                isDirectory: item.isDirectory,
                mediaKind: item.mediaKind
            ) {
                Button("Preview") {
                    viewModel.handleRemoteRowClick(item, commandPressed: false, shiftPressed: false)
                    viewModel.previewRemoteItem(item)
                }
            }

            Divider()

            Button("Save to Mac") {
                if !isSelected {
                    viewModel.handleRemoteRowClick(item, commandPressed: false, shiftPressed: false)
                }
                Task { await viewModel.downloadSelectedRemoteItems() }
            }
            .disabled(!viewModel.isRemoteBrowserReady || viewModel.transferPhase.isActive)

            Button(effectiveItems.count > 1 ? "Copy \(effectiveItems.count) Items" : "Copy") {
                viewModel.focusedPane = .android
                viewModel.copyRemoteItems(effectiveItems)
            }
            .disabled(!viewModel.isRemoteBrowserReady)

            if item.isDirectory && viewModel.canPaste(into: .android) {
                Button("Paste into \"\(item.name)\"") {
                    Task { await viewModel.paste(into: .android, targetRemoteFolder: item) }
                }
            }

            if effectiveItems.count == 1 {
                Button("Rename…") {
                    viewModel.promptRename(remoteItem: item)
                }
                .disabled(!viewModel.isRemoteBrowserReady || viewModel.transferPhase.isActive)
            }

            Button("New Folder…") {
                viewModel.promptNewFolder(in: .android)
            }
            .disabled(!viewModel.canCreateFolder(in: .android))

            if effectiveItems.count == 1 {
                Button("Get Info") {
                    viewModel.showInfo(forRemote: item)
                }
                .disabled(!viewModel.isRemoteBrowserReady)
            }

            Divider()

            Button(effectiveItems.count > 1 ? "Delete \(effectiveItems.count) Items…" : "Delete…", role: .destructive) {
                viewModel.promptDelete(remoteItems: effectiveItems)
            }
            .disabled(!viewModel.isRemoteBrowserReady || viewModel.transferPhase.isActive)
        }
        .onDrop(
            of: [.droidBridgeLocalBatch, .fileURL],
            delegate: RemotePaneDropDelegate(
                targetFolder: item.isDirectory ? item : nil,
                isAllowed: isDropAllowed && item.isDirectory,
                onTargetChanged: { targeted in
                    guard item.isDirectory else { return }
                    if targeted {
                        targetedFolderID = item.id
                    } else if targetedFolderID == item.id {
                        targetedFolderID = nil
                    }
                },
                onDropURLs: { urls in
                    await viewModel.handleLocalDropToRemote(
                        rawURLs: urls,
                        targetFolder: item.isDirectory ? item : nil
                    )
                }
            )
        )
    }

    private var storageMenu: AnyView? {
        if viewModel.isUsingWiFiTransport {
            return AnyView(
                Menu {
                    ForEach(viewModel.storages, id: \.id) { storage in
                        Button {
                            Task { await viewModel.selectStorage(storage.id) }
                        } label: {
                            HStack {
                                Text(storage.name)
                                if storage.id == viewModel.selectedStorageID {
                                    Image(systemName: "checkmark")
                                }
                            }
                        }
                    }
                    if !viewModel.storages.isEmpty {
                        Divider()
                    }
                    Button("Manage Shared Folders…") {
                        onOpenSharedFolders()
                    }
                } label: {
                    Text(viewModel.currentStorage?.name ?? "Shared Folders")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .help("Switch authorized phone folder or manage shared folders")
            )
        }
        guard viewModel.storages.count > 1 else { return nil }
        return AnyView(
            Menu {
                ForEach(viewModel.storages, id: \.id) { storage in
                    Button(storage.name) {
                        Task { await viewModel.selectStorage(storage.id) }
                    }
                }
            } label: {
                Text(viewModel.currentStorage?.name ?? "Storage")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help("Switch Android storage volume")
        )
    }

    @ViewBuilder
    private func wifiTargetPaneView(pairId: UUID?) -> some View {
        let trustedPeer = pairId.flatMap { pid in wifiManager.trustedDevices.first(where: { $0.pairId == pid }) }
        let isServerListening: Bool = {
            if case .listening = wifiManager.serverState { return true }
            return false
        }()
        let peerState = wifiManager.peerConnectionState(for: trustedPeer?.pairId)
        let hasSyncedGrants = trustedPeer.map { wifiManager.hasSyncedAndroidGrants(for: $0.pairId) } ?? false

        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(spacing: DroidBridgeSpacing.sm) {
                Image(systemName: "wifi")
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(peerState == .connected ? palette.primaryAccent : (peerState == .temporarilyUnavailable ? palette.warning : palette.secondaryText))
                    .frame(width: 36, height: 36)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(trustedPeer != nil ? palette.selectedSurface : palette.surface)
                    )
                VStack(alignment: .leading, spacing: 2) {
                    if wifiManager.trustedDevices.count > 1 {
                        Menu {
                            ForEach(wifiManager.trustedDevices) { peer in
                                Button {
                                    viewModel.selectTransport(.wifi(peer.pairId), byUser: true)
                                } label: {
                                    HStack {
                                        Text(peer.name)
                                        if peer.pairId == trustedPeer?.pairId {
                                            Image(systemName: "checkmark")
                                        }
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(trustedPeer?.name ?? "Choose Phone")
                                    .font(.headline)
                                    .foregroundStyle(palette.primaryText)
                                Image(systemName: "chevron.up.chevron.down")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            }
                        }
                        .menuStyle(.borderlessButton)
                    } else {
                        Text(trustedPeer?.name ?? "Wi-Fi Transfer")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                    }

                    Text(
                        !wifiManager.isEnabled
                            ? "Wi-Fi transfers are turned off in Settings"
                            : wifiManager.statusErrorMessage != nil
                                ? wifiManager.statusErrorMessage!
                                : trustedPeer == nil
                                    ? "Pair a phone to send and receive files wirelessly"
                                    : peerState == .connected
                                        ? (hasSyncedGrants ? "Connected on local Wi-Fi" : "Connected • Syncing phone folders…")
                                        : peerState == .temporarilyUnavailable
                                            ? "Reconnecting — waiting for heartbeat from your phone…"
                                            : peerState == .unavailable
                                                ? "Unavailable — background receiving is turned off on your phone"
                                                : peerState == .authRejected
                                                    ? "Authentication rejected — pair this phone again"
                                                    : isServerListening
                                                        ? "Offline — open DroidBridge on your phone or tap Check Again"
                                                        : "Starting Wi-Fi service…"
                    )
                    .font(.callout)
                    .foregroundStyle(trustedPeer == nil || !wifiManager.isEnabled || peerState == .temporarilyUnavailable ? palette.warning : (peerState == .authRejected || wifiManager.statusErrorMessage != nil ? palette.error : palette.secondaryText))
                }
                Spacer()
                if trustedPeer != nil && peerState != .connected && wifiManager.isEnabled {
                    Button {
                        Task { await viewModel.checkConnectionNow() }
                    } label: {
                        HStack(spacing: 4) {
                            if wifiManager.isCheckingConnection {
                                ProgressView()
                                    .controlSize(.small)
                            }
                            Text(wifiManager.isCheckingConnection ? "Checking…" : "Check Again")
                        }
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(wifiManager.isCheckingConnection)
                }
                if trustedPeer != nil {
                    Button("Shared Folders…") {
                        onOpenSharedFolders()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }
                if viewModel.focusedPane == .android && trustedPeer != nil {
                    Text("Focused • ⌘V")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(palette.primaryAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            Capsule()
                                .fill(palette.selectedSurface)
                        )
                }
            }
            .padding(DroidBridgeSpacing.md)
            .liquidGlassSurface(cornerRadius: DroidBridgeRadius.panel, elevated: true)

            if let outcome = wifiManager.recentWiFiOutcome, wifiManager.activeWiFiTransfers.isEmpty {
                let outcomeIcon: String = {
                    if outcome.isError { return "exclamationmark.triangle.fill" }
                    switch outcome.state {
                    case .completed: return "checkmark.circle.fill"
                    case .rejected, .cancelled: return "xmark.circle.fill"
                    default: return "info.circle.fill"
                    }
                }()
                HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
                    Image(systemName: outcomeIcon)
                        .foregroundStyle(outcome.isError ? palette.error : (outcome.state == .completed ? palette.success : palette.warning))
                    VStack(alignment: .leading, spacing: 2) {
                        Text(outcome.title)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text(outcome.message)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    Button {
                        wifiManager.dismissRecentWiFiOutcome()
                    } label: {
                        Image(systemName: "xmark")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .accessibilityLabel("Dismiss transfer notice")
                }
                .padding(DroidBridgeSpacing.sm)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.elevatedSurface)
                        .overlay(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                .stroke(outcome.isError ? palette.error.opacity(0.5) : palette.border, lineWidth: 1)
                        )
                )
            }

            if trustedPeer == nil {
                PaneNoticeView(
                    icon: "qrcode.viewfinder",
                    tone: .neutral,
                    title: "No Phone Paired for Wi-Fi",
                    message: "Pair your Android phone once over Wi-Fi to send and receive files without a cable.",
                    actionTitle: "Pair Phone…",
                    action: { showingPairingFromPane = true }
                )
            } else {
                if !wifiManager.activeWiFiTransfers.isEmpty {
                    VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                        Text("ACTIVE WI-FI TRANSFERS")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                        ForEach(wifiManager.activeWiFiTransfers) { item in
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text("\(item.direction == .macToPhone ? "Send" : "Receive"): \(item.currentFileName)")
                                        .font(.callout.weight(.medium))
                                        .foregroundStyle(palette.primaryText)
                                        .lineLimit(1)
                                        .truncationMode(.middle)
                                    Spacer()
                                    Button("Cancel") {
                                        wifiManager.cancelWiFiTransfer(transferId: item.transferId)
                                    }
                                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                                }

                                if item.state == .pending {
                                    HStack(spacing: DroidBridgeSpacing.xs) {
                                        ProgressView()
                                            .controlSize(.small)
                                        Text("Waiting for \(item.peerName) to accept…")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(palette.warning)
                                        Spacer()
                                        Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                            .monospacedDigit()
                                    }
                                    if wifiManager.isWaitingForPhoneToCheckOffers(for: item) {
                                        Text("Keep DroidBridge open on \(item.peerName) on the same Wi-Fi network. If your phone app does not yet support wireless file transfers, check for an update or switch to USB.")
                                            .font(.caption)
                                            .foregroundStyle(palette.tertiaryText)
                                            .fixedSize(horizontal: false, vertical: true)
                                    }
                                } else {
                                    DroidBridgeLinearProgressView(fractionCompleted: item.fractionCompleted)
                                    HStack {
                                        let done = ByteCountFormatter.string(fromByteCount: item.bytesTransferred, countStyle: .file)
                                        let total = ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)
                                        Text("\(done) / \(total)")
                                            .font(.caption)
                                            .foregroundStyle(palette.secondaryText)
                                            .monospacedDigit()
                                        if item.totalFileCount > 1 {
                                            Text("• \(item.completedFileCount)/\(item.totalFileCount) files")
                                                .font(.caption)
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        if item.mebibytesPerSecond > 0.01 {
                                            Text(String(format: "• %.2f MiB/s", item.mebibytesPerSecond))
                                                .font(.caption)
                                                .foregroundStyle(palette.secondaryText)
                                        }
                                        Spacer()
                                        Text("Transferring")
                                            .font(.caption)
                                            .foregroundStyle(palette.primaryAccent)
                                    }
                                }
                            }
                            .padding(DroidBridgeSpacing.sm)
                            .background(
                                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                    .fill(palette.elevatedSurface)
                            )
                        }
                    }
                }

                VStack(spacing: DroidBridgeSpacing.sm) {
                    Image(systemName: isPaneDropTargeted ? "tray.and.arrow.down.fill" : "tray.and.arrow.down")
                        .font(.system(size: wifiManager.activeWiFiTransfers.isEmpty ? 30 : 22))
                        .foregroundStyle(palette.primaryAccent)
                    Text(
                        isPaneDropTargeted
                            ? "Drop to Send to \(trustedPeer?.name ?? "Phone")"
                            : "Drop Files or Folders to Send"
                    )
                    .font(wifiManager.activeWiFiTransfers.isEmpty ? .headline : .callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    Text("Drag from the Mac pane or Finder, paste with ⌘V, or select Mac items and click Send. Copies safely without moving originals.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: 380)

                    if viewModel.canUpload {
                        Button("Send \(viewModel.selectedLocalItems.count == 1 ? "Selected File" : "\(viewModel.selectedLocalItems.count) Items") via Wi-Fi") {
                            Task { await viewModel.uploadSelectedLocalItems() }
                        }
                        .buttonStyle(DroidBridgePrimaryButtonStyle())
                    }
                }
                .padding(DroidBridgeSpacing.lg)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .fill(isPaneDropTargeted ? palette.selectedSurface.opacity(0.65) : palette.elevatedSurface.opacity(0.55))
                        .overlay(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                                .strokeBorder(
                                    isPaneDropTargeted ? palette.primaryAccent : palette.border,
                                    style: StrokeStyle(lineWidth: isPaneDropTargeted ? 2 : 1, dash: isPaneDropTargeted ? [] : [6, 4])
                                )
                        )
                )
            }
        }
        .padding(DroidBridgeSpacing.md)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(palette.surface)
        .contentShape(Rectangle())
        .contextMenu {
            Button("Paste") {
                Task { await viewModel.paste(into: .android) }
            }
            .disabled(!viewModel.canPaste(into: .android))

            if viewModel.canUpload {
                Button("Send Selected Mac Items to Phone") {
                    Task { await viewModel.uploadSelectedLocalItems() }
                }
            }
        }
    }
}

// MARK: - Shared Toolbars, Search/Filter/Sort & Breadcrumbs

private struct NavigationToolbarHeader: View {
    let title: String
    var subtitle: String? = nil
    let isFocused: Bool
    let selectionCount: Int
    @Binding var viewMode: PaneViewMode
    let canGoBack: Bool
    let canGoForward: Bool
    let canGoUp: Bool
    let canGoHome: Bool
    let canRefresh: Bool
    let canNewFolder: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    let onUp: () -> Void
    let onHome: () -> Void
    let onRefresh: () -> Void
    let onNewFolder: () -> Void
    let extraControl: AnyView?
    @Environment(\.dbPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DroidBridgeSpacing.xs) {
                HStack(spacing: 4) {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!canGoBack)
                    .help("Back in \(title) history (⌘←)")
                    .accessibilityLabel("\(title) Back")

                    Button(action: onForward) {
                        Image(systemName: "chevron.right")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!canGoForward)
                    .help("Forward in \(title) history (⌘→)")
                    .accessibilityLabel("\(title) Forward")

                    Button(action: onUp) {
                        Image(systemName: "arrow.up")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!canGoUp)
                    .help("Open parent folder (⌘↑)")
                    .accessibilityLabel("\(title) Parent Folder")

                    Button(action: onHome) {
                        Image(systemName: "house")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!canGoHome)
                    .help(title == "Mac" ? "Go to Mac Home folder" : "Go to Phone storage root")
                    .accessibilityLabel("\(title) Home")
                }

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Text(title)
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)

                        if selectionCount > 0 {
                            Text("\(selectionCount) selected")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(palette.primaryAccent)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(
                                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                        .fill(palette.selectedSurface)
                                )
                        }
                    }

                    if let subtitle {
                        Text(subtitle)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                }

                Spacer(minLength: DroidBridgeSpacing.xs)

                ViewModeToggle(mode: $viewMode, paneTitle: title)

                if let extraControl {
                    extraControl
                }

                Button(action: onNewFolder) {
                    Image(systemName: "folder.badge.plus")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(!canNewFolder)
                .help("Create new folder in \(title) (⌘⇧N)")
                .accessibilityLabel("New \(title) folder")

                Button(action: onRefresh) {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(!canRefresh)
                .help("Refresh \(title) folder (⌘R)")
                .accessibilityLabel("Refresh \(title) folder")
            }
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, DroidBridgeSpacing.xs)
            .background(palette.elevatedSurface)

            Rectangle()
                .fill(isFocused ? palette.primaryAccent.opacity(0.65) : Color.clear)
                .frame(height: 1.5)
        }
    }
}

private struct ViewModeToggle: View {
    @Binding var mode: PaneViewMode
    let paneTitle: String
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: 2) {
            ForEach(PaneViewMode.allCases, id: \.rawValue) { candidate in
                let isSelected = (mode == candidate)
                Button {
                    mode = candidate
                } label: {
                    Image(systemName: candidate.systemImage)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(isSelected ? palette.onPrimary : palette.secondaryText)
                        .frame(width: 24, height: 22)
                        .background(
                            RoundedRectangle(cornerRadius: 4, style: .continuous)
                                .fill(isSelected ? palette.primaryAccent : Color.clear)
                        )
                }
                .buttonStyle(.plain)
                .help("\(paneTitle) \(candidate.title) View")
                .accessibilityLabel("\(paneTitle) \(candidate.title) View")
            }
        }
        .padding(2)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }
}

private struct PaneSearchFilterSortBar: View {
    @Binding var searchQuery: String
    @Binding var filter: FileTypeFilter
    @Binding var sort: PaneSortOption
    let viewMode: PaneViewMode
    @Binding var gridTileSize: Double
    let displayedCount: Int
    let totalCount: Int
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            HStack(spacing: 5) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 11))
                    .foregroundStyle(palette.secondaryText)

                TextField("Search folder…", text: $searchQuery)
                    .textFieldStyle(.plain)
                    .font(.caption)
                    .foregroundStyle(palette.primaryText)
                    .accessibilityLabel("Search current folder")

                if !searchQuery.isEmpty {
                    Button {
                        searchQuery = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 11))
                            .foregroundStyle(palette.secondaryText)
                    }
                    .buttonStyle(.plain)
                    .help("Clear search")
                    .accessibilityLabel("Clear search")
                }
            }
            .padding(.horizontal, 7)
            .padding(.vertical, 4)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                    .fill(palette.surface)
            )
            .overlay(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                    .stroke(palette.border, lineWidth: 1)
            )

            if !searchQuery.isEmpty || filter != .all {
                Text("\(displayedCount)/\(totalCount)")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
            }

            Menu {
                ForEach(FileTypeFilter.allCases) { candidate in
                    Button {
                        filter = candidate
                    } label: {
                        if filter == candidate {
                            Label(candidate.title, systemImage: "checkmark")
                        } else {
                            Label(candidate.title, systemImage: candidate.systemImage)
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: filter.systemImage)
                    if filter != .all {
                        Text(filter.title)
                    }
                }
                .font(.caption)
                .foregroundStyle(filter == .all ? palette.secondaryText : palette.primaryAccent)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(filter == .all ? palette.surface : palette.selectedSurface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Filter by file type")
            .accessibilityLabel("Filter by file type: \(filter.title)")

            Menu {
                ForEach(BrowserSortField.allCases) { field in
                    Button {
                        if sort.field == field {
                            sort.order = sort.order.toggled
                        } else {
                            sort = PaneSortOption(field: field, order: .ascending)
                        }
                    } label: {
                        if sort.field == field {
                            Label(
                                "\(field.title) (\(sort.order == .ascending ? "Asc" : "Desc"))",
                                systemImage: sort.order == .ascending ? "chevron.up" : "chevron.down"
                            )
                        } else {
                            Text(field.title)
                        }
                    }
                }
                if viewMode == .grid {
                    Divider()
                    Button("Small Grid (100 pt)") { gridTileSize = 100 }
                    Button("Medium Grid (118 pt)") { gridTileSize = 118 }
                    Button("Large Grid (144 pt)") { gridTileSize = 144 }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(sort.field.title)
                }
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
            }
            .menuStyle(.borderlessButton)
            .fixedSize()
            .help("Sort order and grid size options")
            .accessibilityLabel("Sort by \(sort.field.title)")
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, 5)
        .background(palette.navigationSurface)
    }
}

private struct LocalBreadcrumbBar: View {
    let segments: [LocalBreadcrumbSegment]
    let fullPath: String
    let onSelect: (LocalBreadcrumbSegment) -> Void
    @Environment(\.dbPalette) private var palette

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let isLast = index == segments.count - 1
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.tertiaryText)
                    }
                    Button {
                        onSelect(segment)
                    } label: {
                        Text(segment.title)
                            .font(.caption.weight(isLast ? .semibold : .regular))
                            .foregroundStyle(isLast ? palette.primaryText : palette.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isLast ? palette.selectedSurface.opacity(0.6) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isLast)
                }
            }
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, 5)
        }
        .background(palette.navigationSurface)
        .help(fullPath)
    }
}

private struct RemoteBreadcrumbBar: View {
    let segments: [RemoteBreadcrumbSegment]
    let onSelect: (RemoteBreadcrumbSegment) -> Void
    @Environment(\.dbPalette) private var palette

    private var fullPathLabel: String {
        segments.map(\.title).joined(separator: " › ")
    }

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(Array(segments.enumerated()), id: \.element.id) { index, segment in
                    let isLast = index == segments.count - 1
                    if index > 0 {
                        Image(systemName: "chevron.right")
                            .font(.system(size: 9, weight: .semibold))
                            .foregroundStyle(palette.tertiaryText)
                    }
                    Button {
                        onSelect(segment)
                    } label: {
                        Text(segment.title)
                            .font(.caption.weight(isLast ? .semibold : .regular))
                            .foregroundStyle(isLast ? palette.primaryText : palette.secondaryText)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(
                                RoundedRectangle(cornerRadius: 4, style: .continuous)
                                    .fill(isLast ? palette.selectedSurface.opacity(0.6) : Color.clear)
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(isLast)
                }
            }
            .padding(.horizontal, DroidBridgeSpacing.sm)
            .padding(.vertical, 5)
        }
        .background(palette.navigationSurface)
        .help(fullPathLabel)
    }
}

// MARK: - List Rows & Thumbnail Grid Tiles

private func sfSymbol(forCategory category: FileTypeFilter, isDirectory: Bool) -> String {
    if isDirectory { return "folder.fill" }
    switch category {
    case .photos: return "photo"
    case .videos: return "film"
    case .audio: return "music.note"
    case .documents: return "doc.text"
    case .folders: return "folder.fill"
    case .all: return "doc"
    }
}

private struct SelectableBrowserRow: View {
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let modifiedAt: Date?
    let thumbnail: NSImage?
    let fallbackSymbol: String
    let isSelected: Bool
    var isDropTargeted: Bool = false
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            Group {
                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 24, height: 24)
                        .background(palette.navigationSurface)
                        .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                } else {
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 14, weight: .regular))
                        .foregroundStyle(isDirectory ? palette.primaryAccent : palette.secondaryText)
                        .frame(width: 24, height: 24)
                }
            }

            Text(name)
                .font(.body)
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: DroidBridgeSpacing.xs)

            if !isDirectory {
                if let modifiedAt {
                    Text(modifiedAt, style: .date)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .frame(minWidth: 74, alignment: .trailing)
                }
                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
                    .frame(minWidth: 62, alignment: .trailing)
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.xs)
        .padding(.vertical, 5)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(isDropTargeted || isSelected ? palette.selectedSurface : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .stroke(
                    isDropTargeted
                        ? palette.primaryAccent
                        : (isSelected ? palette.primaryAccent.opacity(0.45) : Color.clear),
                    lineWidth: isDropTargeted ? 1.5 : 1
                )
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

private struct SelectableGridTile: View {
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let modifiedAt: Date?
    let thumbnail: NSImage?
    let fallbackSymbol: String
    let tileWidth: CGFloat
    let isSelected: Bool
    var isDropTargeted: Bool = false
    @Environment(\.dbPalette) private var palette

    private var previewHeight: CGFloat {
        max(72, tileWidth * 0.78)
    }

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                    .fill(palette.navigationSurface)

                if let thumbnail {
                    Image(nsImage: thumbnail)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .padding(4)
                } else {
                    Image(systemName: fallbackSymbol)
                        .font(.system(size: 32, weight: .regular))
                        .foregroundStyle(isDirectory ? palette.primaryAccent : palette.secondaryText)
                }
            }
            .frame(height: previewHeight)
            .clipShape(RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous))

            VStack(spacing: 2) {
                Text(name)
                    .font(.caption)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(2)
                    .truncationMode(.middle)
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity, minHeight: 28, alignment: .top)

                if !isDirectory {
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                } else {
                    Text("Folder")
                        .font(.caption2)
                        .foregroundStyle(palette.secondaryText)
                }
            }
        }
        .padding(DroidBridgeSpacing.xs)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(isDropTargeted || isSelected ? palette.selectedSurface : palette.elevatedSurface.opacity(0.65))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .stroke(
                    isDropTargeted || isSelected ? palette.primaryAccent : palette.border.opacity(0.6),
                    lineWidth: isDropTargeted || isSelected ? 1.5 : 1
                )
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

// MARK: - Drag-and-Drop Helpers

private func makeLocalDragItemProvider(for urls: [URL]) -> NSItemProvider {
    let provider = NSItemProvider()
    let data = (try? JSONEncoder().encode(LocalDragBatchPayload(urls: urls))) ?? Data()
    provider.registerDataRepresentation(
        forTypeIdentifier: UTType.droidBridgeLocalBatch.identifier,
        visibility: .ownProcess
    ) { completion in
        completion(data, nil)
        return nil
    }
    if let first = urls.first {
        provider.registerObject(first as NSURL, visibility: .all)
    }
    return provider
}

@MainActor
private func loadLocalDropURLs(from info: DropInfo) async -> [URL] {
    let batchProviders = info.itemProviders(for: [.droidBridgeLocalBatch])
    if let first = batchProviders.first,
       let data = await loadDataRepresentation(from: first, typeIdentifier: UTType.droidBridgeLocalBatch.identifier),
       let payload = try? JSONDecoder().decode(LocalDragBatchPayload.self, from: data) {
        return payload.urls
    }

    let fileProviders = info.itemProviders(for: [.fileURL])
    var collected: [URL] = []
    for provider in fileProviders {
        if let url = await loadFileURL(from: provider) {
            collected.append(url)
        }
    }
    return collected
}

@MainActor
private func loadDataRepresentation(from provider: NSItemProvider, typeIdentifier: String) async -> Data? {
    await withCheckedContinuation { continuation in
        provider.loadDataRepresentation(forTypeIdentifier: typeIdentifier) { data, _ in
            continuation.resume(returning: data)
        }
    }
}

@MainActor
private func loadFileURL(from provider: NSItemProvider) async -> URL? {
    await withCheckedContinuation { continuation in
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            if let url = item as? URL {
                continuation.resume(returning: url)
            } else if let nsurl = item as? NSURL {
                continuation.resume(returning: nsurl as URL)
            } else if let data = item as? Data {
                let parsed = URL(dataRepresentation: data, relativeTo: nil)
                continuation.resume(returning: parsed)
            } else if let text = item as? String, let parsed = URL(string: text) {
                continuation.resume(returning: parsed)
            } else {
                continuation.resume(returning: nil)
            }
        }
    }
}

private struct RemotePaneDropDelegate: DropDelegate {
    let targetFolder: RemoteItem?
    let isAllowed: Bool
    let onTargetChanged: @MainActor (Bool) -> Void
    let onDropURLs: @MainActor ([URL]) async -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        guard isAllowed else { return false }
        return info.hasItemsConforming(to: [.droidBridgeLocalBatch, .fileURL])
    }

    func dropEntered(info: DropInfo) {
        let valid = validateDrop(info: info)
        Task { @MainActor in onTargetChanged(valid) }
    }

    func dropExited(info: DropInfo) {
        Task { @MainActor in onTargetChanged(false) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        DropProposal(operation: validateDrop(info: info) ? .copy : .forbidden)
    }

    func performDrop(info: DropInfo) -> Bool {
        Task { @MainActor in onTargetChanged(false) }
        guard validateDrop(info: info) else { return false }
        Task { @MainActor in
            let urls = await loadLocalDropURLs(from: info)
            guard !urls.isEmpty else { return }
            _ = await onDropURLs(urls)
        }
        return true
    }
}

// MARK: - Preview Preparation Bar & Unsupported Sheet

private struct PreviewPreparationBar: View {
    @ObservedObject var quickLook: QuickLookCoordinator
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            switch quickLook.preparationState {
            case .preparing(let fileName, let bytes, let total, let fraction):
                Image(systemName: "eye")
                    .foregroundStyle(palette.primaryAccent)
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                    HStack {
                        Text("Preparing preview: \(fileName)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                        Spacer()
                        let curStr = ByteCountFormatter.string(fromByteCount: Int64(clamping: bytes), countStyle: .file)
                        let totStr = ByteCountFormatter.string(fromByteCount: Int64(clamping: total), countStyle: .file)
                        Text("\(curStr) / \(totStr)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    DroidBridgeLinearProgressView(fractionCompleted: fraction)
                }
                Button("Cancel") {
                    quickLook.cancelPreparation()
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

            case .failed(let message):
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.warning)
                Text(message)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                Button("Dismiss") {
                    quickLook.dismissNotice()
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

            default:
                EmptyView()
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.md)
        .padding(.vertical, DroidBridgeSpacing.xs)
        .background(palette.elevatedSurface)
    }
}

private struct UnsupportedPreviewSheet: View {
    let metadata: PreviewMetadata
    var icon: String = "doc.questionmark"
    let onDismiss: () -> Void
    @Environment(\.dbPalette) private var palette

    var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(spacing: DroidBridgeSpacing.sm) {
                Image(systemName: icon)
                    .font(.system(size: 28))
                    .foregroundStyle(palette.primaryAccent)
                VStack(alignment: .leading, spacing: 2) {
                    Text(metadata.name)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                    Text(metadata.reason)
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            Grid(alignment: .leading, horizontalSpacing: DroidBridgeSpacing.md, verticalSpacing: DroidBridgeSpacing.xs) {
                GridRow {
                    Text("Kind")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                    Text(metadata.kindDescription)
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                }
                GridRow {
                    Text("Size")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                    Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: metadata.sizeBytes), countStyle: .file))
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                        .monospacedDigit()
                }
                GridRow {
                    Text("Modified")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                    if let modified = metadata.modifiedAt {
                        Text(modified.formatted(date: .abbreviated, time: .shortened))
                            .font(.callout)
                            .foregroundStyle(palette.primaryText)
                    } else {
                        Text("Date unavailable")
                            .font(.callout)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
                GridRow {
                    Text("Location")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                    Text(metadata.sourceDescription)
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                }
            }

            HStack {
                Spacer()
                Button("Done", action: onDismiss)
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 400)
        .background(palette.background)
    }
}

private struct FileDialogSheetHost: View {
    let dialog: AppViewModel.ActiveFileActionDialog
    @ObservedObject var viewModel: AppViewModel

    var body: some View {
        switch dialog {
        case .newFolder(let pane):
            TextPromptSheet(
                title: pane == .mac ? "New Mac Folder" : "New Phone Folder",
                promptLabel: "Folder Name",
                initialText: "Untitled Folder",
                confirmTitle: "Create",
                errorMessage: viewModel.fileDialogError,
                onConfirm: { name in
                    _ = await viewModel.createFolder(named: name, in: pane)
                },
                onCancel: {
                    viewModel.activeFileDialog = nil
                    viewModel.fileDialogError = nil
                }
            )
        case .renameLocal(let item):
            TextPromptSheet(
                title: "Rename Item",
                promptLabel: "New Name",
                initialText: item.name,
                confirmTitle: "Rename",
                errorMessage: viewModel.fileDialogError,
                onConfirm: { name in
                    _ = await viewModel.renameLocalItem(item, to: name)
                },
                onCancel: {
                    viewModel.activeFileDialog = nil
                    viewModel.fileDialogError = nil
                }
            )
        case .renameRemote(let item):
            TextPromptSheet(
                title: "Rename on Phone",
                promptLabel: "New Name",
                initialText: item.name,
                confirmTitle: "Rename",
                errorMessage: viewModel.fileDialogError,
                onConfirm: { name in
                    _ = await viewModel.renameRemoteItem(item, to: name)
                },
                onCancel: {
                    viewModel.activeFileDialog = nil
                    viewModel.fileDialogError = nil
                }
            )
        case .fileInfo(let metadata):
            UnsupportedPreviewSheet(metadata: metadata, icon: "info.circle") {
                viewModel.activeFileDialog = nil
            }
        case .confirmDeleteLocal, .confirmDeleteRemote:
            EmptyView()
        }
    }
}

private struct TextPromptSheet: View {
    let title: String
    let promptLabel: String
    let confirmTitle: String
    let errorMessage: String?
    let onConfirm: @MainActor (String) async -> Void
    let onCancel: @MainActor () -> Void

    @State private var text: String
    @State private var isSubmitting = false
    @FocusState private var isFieldFocused: Bool
    @Environment(\.dbPalette) private var palette

    init(
        title: String,
        promptLabel: String,
        initialText: String,
        confirmTitle: String,
        errorMessage: String?,
        onConfirm: @escaping @MainActor (String) async -> Void,
        onCancel: @escaping @MainActor () -> Void
    ) {
        self.title = title
        self.promptLabel = promptLabel
        self.confirmTitle = confirmTitle
        self.errorMessage = errorMessage
        self.onConfirm = onConfirm
        self.onCancel = onCancel
        self._text = State(initialValue: initialText)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.primaryText)

            VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                Text(promptLabel)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(palette.secondaryText)

                TextField(promptLabel, text: $text)
                    .textFieldStyle(.plain)
                    .padding(.horizontal, DroidBridgeSpacing.sm)
                    .padding(.vertical, 7)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(palette.surface)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .stroke(palette.primaryAccent.opacity(isFieldFocused ? 0.8 : 0.35), lineWidth: 1)
                    )
                    .focused($isFieldFocused)
                    .onSubmit {
                        submit()
                    }
            }

            if let errorMessage {
                Text(errorMessage)
                    .font(.caption)
                    .foregroundStyle(palette.error)
            }

            HStack {
                Spacer()
                Button("Cancel", role: .cancel, action: onCancel)
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)

                Button(confirmTitle, action: submit)
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .disabled(text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSubmitting)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 360)
        .background(palette.background)
        .onAppear {
            isFieldFocused = true
        }
    }

    private func submit() {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, !isSubmitting else { return }
        isSubmitting = true
        Task {
            await onConfirm(trimmed)
            isSubmitting = false
        }
    }
}

// MARK: - Notices & Transfer Footer

private enum NoticeTone {
    case neutral
    case warning
    case error
}

private struct PaneNoticeView: View {
    let icon: String
    let tone: NoticeTone
    let title: String
    let message: String
    var actionTitle: String? = nil
    var action: (() -> Void)? = nil
    @Environment(\.dbPalette) private var palette

    private var iconColor: Color {
        switch tone {
        case .neutral:
            return palette.tertiaryText
        case .warning:
            return palette.warning
        case .error:
            return palette.error
        }
    }

    var body: some View {
        VStack(spacing: DroidBridgeSpacing.sm) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .regular))
                .foregroundStyle(iconColor)

            Text(title)
                .font(.headline)
                .foregroundStyle(palette.primaryText)

            Text(message)
                .font(.callout)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 320)

            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .padding(.top, DroidBridgeSpacing.xxs)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(palette.surface)
    }
}

private struct TransferFooterBar: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var queue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    let onOpenTransfers: () -> Void
    @Environment(\.dbPalette) private var palette

    init(viewModel: AppViewModel, onOpenTransfers: @escaping () -> Void) {
        self.viewModel = viewModel
        self._queue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self.onOpenTransfers = onOpenTransfers
    }

    private var isFailurePhase: Bool {
        if case .failed = viewModel.transferPhase { return true }
        return false
    }

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            if let info = viewModel.transferPresentation {
                let batch = queue.batchSummary
                let displayedPhase = viewModel.transferPhase == .awaitingConflictResolution ? .awaitingConflictResolution : info.phase
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Text("\(info.direction.rawValue): \(info.fileName)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        if let batch, batch.queuedCount > 0 {
                            Button("\(batch.queuedCount) queued") {
                                onOpenTransfers()
                            }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        }

                        Spacer(minLength: DroidBridgeSpacing.xs)

                        Text(statusLabel(for: displayedPhase))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(badgeColor(for: displayedPhase))

                        if displayedPhase != .awaitingConflictResolution {
                            Text(metricsText(for: info, eta: batch?.estimatedSecondsRemaining))
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }

                    DroidBridgeLinearProgressView(fractionCompleted: batch?.fractionCompleted ?? info.fractionCompleted)

                    if displayedPhase == .cancelling {
                        Text("Waiting for phone to finish cancelling…")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            } else if let wifiActive = wifiManager.activeWiFiTransfers.first {
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        let dirPrefix = wifiActive.direction == .macToPhone ? "Mac → \(wifiActive.peerName) (Wi-Fi)" : "\(wifiActive.peerName) → Mac (Wi-Fi)"
                        Text("\(dirPrefix): \(wifiActive.currentFileName)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Spacer(minLength: DroidBridgeSpacing.xs)
                        if wifiActive.state == .pending {
                            ProgressView()
                                .controlSize(.small)
                            Text("Waiting for phone")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.warning)
                            Text(ByteCountFormatter.string(fromByteCount: wifiActive.totalBytes, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        } else {
                            Text("Transferring")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.primaryAccent)
                            let done = ByteCountFormatter.string(fromByteCount: wifiActive.bytesTransferred, countStyle: .file)
                            let total = ByteCountFormatter.string(fromByteCount: wifiActive.totalBytes, countStyle: .file)
                            Text(wifiActive.mebibytesPerSecond > 0.01 ? String(format: "%@ / %@ • %.2f MiB/s", done, total, wifiActive.mebibytesPerSecond) : "\(done) / \(total)")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }
                    if wifiActive.state != .pending {
                        DroidBridgeLinearProgressView(fractionCompleted: wifiActive.fractionCompleted)
                    }
                }
            } else if let notice = viewModel.lastCompletedNotice {
                Image(systemName: isFailurePhase ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isFailurePhase ? palette.error : palette.success)
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
            } else if viewModel.needsRecovery {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(palette.warning)
                Text("Connection reset required before starting another transfer.")
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                Spacer()
            }

            if viewModel.canCancel {
                Button("Cancel") {
                    viewModel.cancelActiveTransfer()
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .accessibilityLabel("Cancel transfer")
            } else if viewModel.transferPresentation == nil, let wifiActive = wifiManager.activeWiFiTransfers.first {
                Button("Cancel") {
                    wifiManager.cancelWiFiTransfer(transferId: wifiActive.transferId)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .accessibilityLabel("Cancel Wi-Fi transfer")
            } else if viewModel.needsRecovery {
                Button("Recover Connection") {
                    Task { await viewModel.recoverSession() }
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .accessibilityLabel("Recover connection")
            } else if !viewModel.transferPhase.isActive {
                Button {
                    viewModel.dismissTransferBanner()
                } label: {
                    Image(systemName: "xmark")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .help("Dismiss")
                .accessibilityLabel("Dismiss transfer notice")
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.md)
        .padding(.vertical, DroidBridgeSpacing.sm)
        .background(palette.elevatedSurface)
    }

    private func statusLabel(for phase: AppTransferPhase) -> String {
        if phase == .cancellationRequested {
            return "Cancellation Requested"
        }
        if phase == .cancelling {
            return "Cancelling…"
        }
        return phase.displayTitle
    }

    private func metricsText(for info: ActiveTransferPresentation, eta: TimeInterval?) -> String {
        let transferred = ByteCountFormatter.string(fromByteCount: Int64(clamping: info.bytesTransferred), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: info.totalBytes), countStyle: .file)
        var parts = ["\(transferred) / \(total)"]
        if info.mebibytesPerSecond > 0.01 {
            parts.append(String(format: "%.2f MiB/s", info.mebibytesPerSecond))
        }
        if let eta, eta >= 1 {
            let secs = Int(eta.rounded())
            parts.append(secs < 60 ? "~\(secs)s left" : "~\(secs / 60)m left")
        }
        return parts.joined(separator: " • ")
    }

    private func badgeColor(for phase: AppTransferPhase) -> Color {
        switch phase {
        case .ready:
            return palette.success
        case .transferring:
            return palette.primaryAccent
        case .awaitingConflictResolution, .cancellationRequested, .cancelling, .recoveryRequired:
            return palette.warning
        case .cancelled, .disconnected:
            return palette.secondaryText
        case .failed:
            return palette.error
        }
    }
}

private struct TransferConflictDialog: View {
    let conflict: TransferConflictInfo
    let onResolve: (TransferConflictAction, Bool) -> Void
    @Environment(\.dbPalette) private var palette
    @State private var applyToAll = false

    var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
                Image(systemName: conflict.isDirectory ? "folder.badge.questionmark" : "doc.on.doc")
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(palette.warning)
                    .padding(.top, 2)

                VStack(alignment: .leading, spacing: 3) {
                    Text(conflict.dialogTitle)
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text(conflict.dialogMessage)
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }

            VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    Image(systemName: conflict.isDirectory ? "folder" : "doc")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.secondaryText)
                    Text(conflict.incomingName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(conflict.incomingName)
                }

                Divider()
                    .background(palette.border)

                conflictComparisonRow(
                    label: "Existing",
                    size: conflict.existingSize,
                    modifiedAt: conflict.existingModifiedAt
                )
                conflictComparisonRow(
                    label: "Incoming",
                    size: conflict.incomingSize,
                    modifiedAt: conflict.incomingModifiedAt
                )

                Divider()
                    .background(palette.border)

                HStack(alignment: .firstTextBaseline, spacing: DroidBridgeSpacing.sm) {
                    Text("Save new copy as")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(palette.secondaryText)
                        .frame(width: 108, alignment: .leading)

                    Text(conflict.proposedKeepBothName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(palette.primaryAccent)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .help(conflict.proposedKeepBothName)
                    Spacer(minLength: 0)
                }
            }
            .padding(DroidBridgeSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                    .fill(palette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                            .stroke(palette.border, lineWidth: 1)
                    )
            )

            if conflict.showsApplyToAllOption {
                Toggle("Apply to all conflicts in this transfer", isOn: $applyToAll)
                    .toggleStyle(.checkbox)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
            }

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button("Cancel", role: .cancel) {
                    onResolve(.cancel, false)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .keyboardShortcut(.escape, modifiers: [])

                Spacer()

                Button("Skip") {
                    onResolve(.skip, applyToAll)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

                Button("Keep Both") {
                    onResolve(.keepBoth, applyToAll)
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 440)
        .background(palette.background)
        .interactiveDismissDisabled()
    }

    @ViewBuilder
    private func conflictComparisonRow(label: String, size: UInt64?, modifiedAt: Date?) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: DroidBridgeSpacing.sm) {
            Text(label)
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryText)
                .frame(width: 108, alignment: .leading)

            Text(metadataSummary(size: size, modifiedAt: modifiedAt))
                .font(.callout)
                .foregroundStyle(palette.primaryText)
                .monospacedDigit()
                .lineLimit(1)
                .truncationMode(.tail)

            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }

    private func metadataSummary(size: UInt64?, modifiedAt: Date?) -> String {
        var parts: [String] = []
        if let size {
            parts.append(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
        } else if conflict.isDirectory {
            parts.append("Folder")
        }
        if let modifiedAt {
            parts.append(TransferConflictInfo.friendlyDateString(modifiedAt))
        }
        return parts.isEmpty ? "Details unavailable" : parts.joined(separator: " • ")
    }
}
