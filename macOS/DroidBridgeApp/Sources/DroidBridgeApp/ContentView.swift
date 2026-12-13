import AppKit
import DroidBridgeTransfer
import SwiftUI
import UniformTypeIdentifiers

public struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingSettingsSheet = false
    @State private var showingMacSidebar = true

    public init(viewModel: AppViewModel) {
        self.viewModel = viewModel
    }

    private var palette: DroidBridgePalette {
        DroidBridgePalette.forColorScheme(colorScheme)
    }

    public var body: some View {
        VStack(spacing: 0) {
            TopActionHeader(
                viewModel: viewModel,
                showingSidebar: $showingMacSidebar,
                onOpenSettings: { showingSettingsSheet = true }
            )

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            HSplitView {
                LocalMacPane(viewModel: viewModel, showingSidebar: showingMacSidebar)
                    .frame(minWidth: showingMacSidebar ? 430 : 320, maxWidth: .infinity, maxHeight: .infinity)
                RemoteAndroidPane(viewModel: viewModel)
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(palette.background)

            if viewModel.transferPresentation != nil || viewModel.lastCompletedNotice != nil || viewModel.needsRecovery {
                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)
                TransferFooterBar(viewModel: viewModel)
            }
        }
        .frame(minWidth: 920, minHeight: 580)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .environment(\.dbPalette, palette)
        .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        .onChange(of: viewModel.appearancePreference) { _, _ in
            viewModel.applyAppearanceToWindows()
        }
        .sheet(isPresented: $showingSettingsSheet) {
            SettingsView(viewModel: viewModel, isModalSheet: true)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .task {
            await viewModel.startup()
        }
    }
}

// MARK: - Top Header

private struct TopActionHeader: View {
    @ObservedObject var viewModel: AppViewModel
    @Binding var showingSidebar: Bool
    let onOpenSettings: () -> Void
    @Environment(\.dbPalette) private var palette

    private var sendTitle: String {
        let count = viewModel.selectedLocalItems.count
        return count > 1 ? "Send \(count) Items" : "Send Files"
    }

    private var receiveTitle: String {
        let count = viewModel.selectedRemoteItems.count
        return count > 1 ? "Save \(count) Items" : "Save to Mac"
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

            DeviceConnectionHeaderBadge(status: viewModel.connectionStatus)

            Spacer(minLength: DroidBridgeSpacing.md)

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button {
                    Task { await viewModel.uploadSelectedLocalItems() }
                } label: {
                    Label(sendTitle, systemImage: "arrow.right")
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(!viewModel.canUpload)
                .help("Copy selected Mac files or folders to your phone")
                .accessibilityLabel(sendTitle)

                Button {
                    Task { await viewModel.downloadSelectedRemoteItems() }
                } label: {
                    Label(receiveTitle, systemImage: "arrow.left")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(!viewModel.canDownload)
                .help("Copy selected phone files or folders to your Mac")
                .accessibilityLabel(receiveTitle)

                if viewModel.needsRecovery {
                    Button {
                        Task { await viewModel.recoverSession() }
                    } label: {
                        Label("Recover Connection", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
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

private struct DeviceConnectionHeaderBadge: View {
    let status: ConnectionStatus
    @Environment(\.dbPalette) private var palette

    private var indicatorColor: Color {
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
        HStack(spacing: DroidBridgeSpacing.xs) {
            Image(systemName: "iphone")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(status.isReady ? palette.primaryAccent : palette.secondaryText)

            VStack(alignment: .leading, spacing: 1) {
                Text(status.deviceDisplayName)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)

                HStack(spacing: 5) {
                    Circle()
                        .fill(indicatorColor)
                        .frame(width: 7, height: 7)
                    Text(status.label)
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(status.deviceDisplayName), \(status.label)")
    }
}

// MARK: - Mac Pane

private struct LocalMacPane: View {
    @ObservedObject var viewModel: AppViewModel
    let showingSidebar: Bool
    @Environment(\.dbPalette) private var palette
    @State private var isPaneDropTargeted = false
    @State private var targetedFolderID: URL?

    private var isDropAllowed: Bool {
        viewModel.connectionStatus.isReady && !viewModel.transferPhase.isActive
    }

    var body: some View {
        HStack(spacing: 0) {
            if showingSidebar {
                MacLocationsSidebar(viewModel: viewModel, onChooseFolder: chooseFolder)
                Rectangle()
                    .fill(palette.border)
                    .frame(width: 1)
            }

            VStack(spacing: 0) {
                NavigationToolbarHeader(
                    title: "Mac",
                    isFocused: viewModel.focusedPane == .mac,
                    selectionCount: viewModel.localSelection.count,
                    canGoBack: viewModel.canGoLocalBack,
                    canGoForward: viewModel.canGoLocalForward,
                    canGoUp: viewModel.canGoLocalUp,
                    canGoHome: true,
                    canRefresh: true,
                    onBack: { Task { await viewModel.navigateLocalBack() } },
                    onForward: { Task { await viewModel.navigateLocalForward() } },
                    onUp: { Task { await viewModel.navigateLocalUp() } },
                    onHome: { Task { await viewModel.navigateLocalHome() } },
                    onRefresh: { Task { await viewModel.refreshLocal() } },
                    extraControl: AnyView(
                        Button("Choose Folder…") {
                            chooseFolder()
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        .help("Open a Mac folder via Finder picker")
                        .accessibilityLabel("Choose Mac folder")
                    )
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
                    .onDrop(
                        of: [.droidBridgeRemoteBatch],
                        delegate: LocalPaneDropDelegate(
                            targetFolderURL: nil,
                            isAllowed: isDropAllowed,
                            onTargetChanged: { targeted in
                                isPaneDropTargeted = targeted
                            },
                            onDropPayload: { payload in
                                await viewModel.handleRemoteDropToLocal(payload: payload, targetFolderURL: nil)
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
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(viewModel.localItems) { item in
                        let isSelected = viewModel.localSelection.selectedIDs.contains(item.id)
                        let isFolderTarget = item.isDirectory && targetedFolderID == item.id

                        SelectableBrowserRow(
                            name: item.name,
                            isDirectory: item.isDirectory,
                            size: item.size,
                            isSelected: isSelected,
                            isDropTargeted: isFolderTarget
                        )
                        .onTapGesture(count: 2) {
                            viewModel.focusedPane = .mac
                            if item.isDirectory {
                                Task { await viewModel.openLocalItem(item) }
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
                            if item.isDirectory {
                                Button("Open Folder") {
                                    Task { await viewModel.openLocalItem(item) }
                                }
                            }
                            Button("Send to Phone") {
                                if !isSelected {
                                    viewModel.handleLocalRowClick(item, commandPressed: false, shiftPressed: false)
                                }
                                Task { await viewModel.uploadSelectedLocalItems() }
                            }
                            .disabled(!viewModel.connectionStatus.isReady || viewModel.transferPhase.isActive)
                        }
                        .onDrag {
                            viewModel.focusedPane = .mac
                            let urls = viewModel.localDragURLs(startingFrom: item)
                            return makeLocalDragItemProvider(for: urls)
                        }
                        .onDrop(
                            of: [.droidBridgeRemoteBatch],
                            delegate: LocalPaneDropDelegate(
                                targetFolderURL: item.isDirectory ? item.url : nil,
                                isAllowed: isDropAllowed && item.isDirectory,
                                onTargetChanged: { targeted in
                                    guard item.isDirectory else { return }
                                    if targeted {
                                        targetedFolderID = item.id
                                    } else if targetedFolderID == item.id {
                                        targetedFolderID = nil
                                    }
                                },
                                onDropPayload: { payload in
                                    await viewModel.handleRemoteDropToLocal(
                                        payload: payload,
                                        targetFolderURL: item.isDirectory ? item.url : nil
                                    )
                                }
                            )
                        )
                    }
                }
                .padding(DroidBridgeSpacing.xs)
            }
            .background(isPaneDropTargeted && targetedFolderID == nil ? palette.selectedSurface.opacity(0.35) : palette.surface)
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
    let onChooseFolder: () -> Void
    @Environment(\.dbPalette) private var palette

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
        .frame(width: 158)
        .background(palette.navigationSurface)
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
    @Environment(\.dbPalette) private var palette
    @State private var isPaneDropTargeted = false
    @State private var targetedFolderID: RemoteItemID?

    private var isDropAllowed: Bool {
        viewModel.connectionStatus.isReady &&
        !viewModel.transferPhase.isActive &&
        viewModel.selectedStorageID != nil
    }

    private var storageCaption: String {
        guard let storage = viewModel.currentStorage else {
            return "Connect your phone via USB"
        }
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.totalBytes), countStyle: .file)
        let free = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.freeBytes), countStyle: .file)
        return "\(storage.name) • \(free) free of \(total)"
    }

    var body: some View {
        VStack(spacing: 0) {
            NavigationToolbarHeader(
                title: "Phone",
                subtitle: storageCaption,
                isFocused: viewModel.focusedPane == .android,
                selectionCount: viewModel.remoteSelection.count,
                canGoBack: viewModel.canGoRemoteBack,
                canGoForward: viewModel.canGoRemoteForward,
                canGoUp: viewModel.canGoRemoteUp,
                canGoHome: viewModel.canGoRemoteHome,
                canRefresh: viewModel.connectionStatus.isReady && !viewModel.transferPhase.isActive,
                onBack: { Task { await viewModel.navigateRemoteBack() } },
                onForward: { Task { await viewModel.navigateRemoteForward() } },
                onUp: { Task { await viewModel.navigateRemoteUp() } },
                onHome: { Task { await viewModel.navigateRemoteToRoot() } },
                onRefresh: { Task { await viewModel.refreshRemote() } },
                extraControl: storageMenu
            )

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            if viewModel.connectionStatus.isReady && !viewModel.remoteBreadcrumbs.isEmpty {
                RemoteBreadcrumbBar(segments: viewModel.remoteBreadcrumbs) { segment in
                    Task { await viewModel.navigateRemote(toBreadcrumbIndex: segment.index) }
                }

                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)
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
        .onTapGesture {
            viewModel.focusedPane = .android
        }
    }

    @ViewBuilder
    private var remoteContentBody: some View {
        if viewModel.needsRecovery {
            PaneNoticeView(
                icon: "arrow.triangle.2.circlepath",
                tone: .warning,
                title: "Connection Reset Required",
                message: "Your previous transfer was cancelled mid-stream. Reset the connection to keep browsing.",
                actionTitle: "Recover Connection",
                action: { Task { await viewModel.recoverSession() } }
            )
        } else if case .disconnected = viewModel.connectionStatus {
            PaneNoticeView(
                icon: "cable.connector.slash",
                tone: .neutral,
                title: "Phone Not Connected",
                message: "Connect your Android phone with a USB cable, unlock it, and choose File Transfer.",
                actionTitle: "Check Again",
                action: { Task { await viewModel.connectToDeviceIfAvailable() } }
            )
        } else if case .lockedOrStorageUnavailable(let msg) = viewModel.connectionStatus {
            PaneNoticeView(
                icon: "lock.iphone",
                tone: .warning,
                title: "Unlock Your Phone",
                message: msg,
                actionTitle: "Try Again",
                action: { Task { await viewModel.connectToDeviceIfAvailable() } }
            )
        } else if case .error(let msg) = viewModel.connectionStatus {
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
        } else {
            ScrollView {
                LazyVStack(spacing: 2) {
                    ForEach(viewModel.remoteItems, id: \.id) { item in
                        let isSelected = viewModel.remoteSelection.selectedIDs.contains(item.id)
                        let isFolderTarget = item.isDirectory && targetedFolderID == item.id

                        SelectableBrowserRow(
                            name: item.name,
                            isDirectory: item.isDirectory,
                            size: item.size,
                            isSelected: isSelected,
                            isDropTargeted: isFolderTarget
                        )
                        .onTapGesture(count: 2) {
                            viewModel.focusedPane = .android
                            if item.isDirectory {
                                Task { await viewModel.openRemoteItem(item) }
                            }
                        }
                        .onTapGesture {
                            let flags = NSEvent.modifierFlags
                            viewModel.handleRemoteRowClick(
                                item,
                                commandPressed: flags.contains(.command),
                                shiftPressed: flags.contains(.shift)
                            )
                        }
                        .contextMenu {
                            if item.isDirectory {
                                Button("Open Folder") {
                                    Task { await viewModel.openRemoteItem(item) }
                                }
                            }
                            Button("Save to Mac") {
                                if !isSelected {
                                    viewModel.handleRemoteRowClick(item, commandPressed: false, shiftPressed: false)
                                }
                                Task { await viewModel.downloadSelectedRemoteItems() }
                            }
                            .disabled(!viewModel.connectionStatus.isReady || viewModel.transferPhase.isActive)
                        }
                        .onDrag {
                            viewModel.focusedPane = .android
                            guard let payload = viewModel.remoteDragPayload(startingFrom: item) else {
                                return NSItemProvider()
                            }
                            return makeRemoteDragItemProvider(for: payload)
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
                }
                .padding(DroidBridgeSpacing.xs)
            }
            .background(isPaneDropTargeted && targetedFolderID == nil ? palette.selectedSurface.opacity(0.35) : palette.surface)
        }
    }

    private var storageMenu: AnyView? {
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
}

// MARK: - Shared Pane Toolbars & Breadcrumbs

private struct NavigationToolbarHeader: View {
    let title: String
    var subtitle: String? = nil
    let isFocused: Bool
    let selectionCount: Int
    let canGoBack: Bool
    let canGoForward: Bool
    let canGoUp: Bool
    let canGoHome: Bool
    let canRefresh: Bool
    let onBack: () -> Void
    let onForward: () -> Void
    let onUp: () -> Void
    let onHome: () -> Void
    let onRefresh: () -> Void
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

                if let extraControl {
                    extraControl
                }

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

// MARK: - Rows & Drag-and-Drop Helpers

private struct SelectableBrowserRow: View {
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let isSelected: Bool
    var isDropTargeted: Bool = false
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            Image(systemName: isDirectory ? "folder.fill" : "doc")
                .font(.system(size: 14, weight: .regular))
                .foregroundStyle(isDirectory ? palette.primaryAccent : palette.secondaryText)
                .frame(width: 18)

            Text(name)
                .font(.body)
                .foregroundStyle(palette.primaryText)
                .lineLimit(1)
                .truncationMode(.middle)

            Spacer(minLength: DroidBridgeSpacing.xs)

            if !isDirectory {
                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: size), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.xs)
        .padding(.vertical, 6)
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

private func makeRemoteDragItemProvider(for payload: RemoteDragBatchPayload) -> NSItemProvider {
    let provider = NSItemProvider()
    let data = (try? JSONEncoder().encode(payload)) ?? Data()
    provider.registerDataRepresentation(
        forTypeIdentifier: UTType.droidBridgeRemoteBatch.identifier,
        visibility: .ownProcess
    ) { completion in
        completion(data, nil)
        return nil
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
private func loadRemoteDropPayload(from info: DropInfo) async -> RemoteDragBatchPayload? {
    let providers = info.itemProviders(for: [.droidBridgeRemoteBatch])
    guard let first = providers.first,
          let data = await loadDataRepresentation(from: first, typeIdentifier: UTType.droidBridgeRemoteBatch.identifier) else {
        return nil
    }
    return try? JSONDecoder().decode(RemoteDragBatchPayload.self, from: data)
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

private struct LocalPaneDropDelegate: DropDelegate {
    let targetFolderURL: URL?
    let isAllowed: Bool
    let onTargetChanged: @MainActor (Bool) -> Void
    let onDropPayload: @MainActor (RemoteDragBatchPayload) async -> Bool

    func validateDrop(info: DropInfo) -> Bool {
        guard isAllowed else { return false }
        return info.hasItemsConforming(to: [.droidBridgeRemoteBatch])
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
            guard let payload = await loadRemoteDropPayload(from: info) else { return }
            _ = await onDropPayload(payload)
        }
        return true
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
    @Environment(\.dbPalette) private var palette

    private var isFailurePhase: Bool {
        if case .failed = viewModel.transferPhase { return true }
        return false
    }

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            if let info = viewModel.transferPresentation {
                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Text("\(info.direction.rawValue): \(info.fileName)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)

                        Spacer(minLength: DroidBridgeSpacing.xs)

                        Text(statusLabel(for: info.phase))
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(badgeColor(for: info.phase))

                        Text(metricsText(for: info))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }

                    DroidBridgeLinearProgressView(fractionCompleted: info.fractionCompleted)

                    if info.phase == .cancelling {
                        Text("Waiting for phone to finish cancelling…")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            } else if let notice = viewModel.lastCompletedNotice {
                Image(systemName: isFailurePhase ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                    .foregroundStyle(isFailurePhase ? palette.error : palette.success)
                Text(notice)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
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

    private func metricsText(for info: ActiveTransferPresentation) -> String {
        let transferred = ByteCountFormatter.string(fromByteCount: Int64(clamping: info.bytesTransferred), countStyle: .file)
        let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: info.totalBytes), countStyle: .file)
        if info.mebibytesPerSecond > 0.01 {
            return String(format: "%@ / %@ • %.2f MiB/s", transferred, total, info.mebibytesPerSecond)
        }
        return "\(transferred) / \(total)"
    }

    private func badgeColor(for phase: AppTransferPhase) -> Color {
        switch phase {
        case .ready:
            return palette.success
        case .transferring:
            return palette.primaryAccent
        case .cancellationRequested, .cancelling, .recoveryRequired:
            return palette.warning
        case .cancelled, .disconnected:
            return palette.secondaryText
        case .failed:
            return palette.error
        }
    }
}
