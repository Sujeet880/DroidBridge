import AppKit
import DroidBridgeTransfer
import SwiftUI

public struct ContentView: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.colorScheme) private var colorScheme
    @State private var showingSettingsSheet = false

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
                onOpenSettings: { showingSettingsSheet = true }
            )

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            HSplitView {
                LocalMacPane(viewModel: viewModel)
                    .frame(minWidth: 340, maxWidth: .infinity, maxHeight: .infinity)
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
        .frame(minWidth: 880, minHeight: 560)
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

private struct TopActionHeader: View {
    @ObservedObject var viewModel: AppViewModel
    let onOpenSettings: () -> Void
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            DeviceConnectionHeaderBadge(status: viewModel.connectionStatus)

            Spacer(minLength: DroidBridgeSpacing.md)

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button {
                    Task { await viewModel.uploadSelectedLocalFile() }
                } label: {
                    Label("Send Files", systemImage: "arrow.right")
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(!viewModel.canUpload)
                .help("Send selected Mac file to your phone")
                .accessibilityLabel("Send selected file to phone")

                Button {
                    Task { await viewModel.downloadSelectedRemoteFile() }
                } label: {
                    Label("Save to Mac", systemImage: "arrow.left")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(!viewModel.canDownload)
                .help("Save selected phone file to your Mac")
                .accessibilityLabel("Save selected file to Mac")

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

private struct LocalMacPane: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dbPalette) private var palette

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(
                title: "Mac",
                subtitle: viewModel.localDirectory.path,
                canGoUp: viewModel.localDirectory.path != "/",
                onUp: { Task { await viewModel.navigateLocalUp() } },
                onRefresh: { Task { await viewModel.refreshLocal() } },
                extraControl: AnyView(
                    Button("Choose…") {
                        chooseFolder()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .accessibilityLabel("Choose Mac folder")
                )
            )
            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            if let err = viewModel.localErrorMessage {
                PaneNoticeView(
                    icon: "exclamationmark.triangle",
                    tone: .warning,
                    title: "Cannot Open Folder",
                    message: err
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
                    message: "This folder has no visible files."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(viewModel.localItems) { item in
                            SelectableBrowserRow(
                                name: item.name,
                                isDirectory: item.isDirectory,
                                size: item.size,
                                isSelected: viewModel.selectedLocalItemID == item.id
                            )
                            .onTapGesture(count: 2) {
                                if item.isDirectory {
                                    Task { await viewModel.openLocalItem(item) }
                                }
                            }
                            .onTapGesture {
                                viewModel.selectedLocalItemID = item.id
                            }
                        }
                    }
                    .padding(DroidBridgeSpacing.xs)
                }
                .background(palette.surface)
            }
        }
        .background(palette.surface)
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

private struct RemoteAndroidPane: View {
    @ObservedObject var viewModel: AppViewModel
    @Environment(\.dbPalette) private var palette

    private var subtitle: String {
        if let storage = viewModel.currentStorage {
            let total = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.totalBytes), countStyle: .file)
            let free = ByteCountFormatter.string(fromByteCount: Int64(clamping: storage.freeBytes), countStyle: .file)
            let folderPath = viewModel.remoteBreadcrumb.isEmpty
                ? "/"
                : "/" + viewModel.remoteBreadcrumb.map(\.name).joined(separator: "/")
            return "\(storage.name) • \(free) free of \(total) • \(folderPath)"
        }
        return "Connect your phone via USB"
    }

    var body: some View {
        VStack(spacing: 0) {
            PaneHeader(
                title: "Phone",
                subtitle: subtitle,
                canGoUp: !viewModel.remoteBreadcrumb.isEmpty && !viewModel.transferPhase.isActive,
                onUp: { Task { await viewModel.navigateRemoteUp() } },
                onRefresh: { Task { await viewModel.refreshRemote() } },
                extraControl: storageMenu
            )
            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            if viewModel.needsRecovery {
                PaneNoticeView(
                    icon: "arrow.triangle.2.circlepath",
                    tone: .warning,
                    title: "Connection Reset Required",
                    message: "Your previous download was cancelled mid-transfer. Reset the connection to keep browsing.",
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
                    message: "This folder on your phone is empty."
                )
            } else {
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(viewModel.remoteItems, id: \.id) { item in
                            SelectableBrowserRow(
                                name: item.name,
                                isDirectory: item.isDirectory,
                                size: item.size,
                                isSelected: viewModel.selectedRemoteItemID == item.id
                            )
                            .onTapGesture(count: 2) {
                                if item.isDirectory {
                                    Task { await viewModel.openRemoteItem(item) }
                                }
                            }
                            .onTapGesture {
                                viewModel.selectedRemoteItemID = item.id
                            }
                        }
                    }
                    .padding(DroidBridgeSpacing.xs)
                }
                .background(palette.surface)
            }
        }
        .background(palette.surface)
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
        )
    }
}

private struct PaneHeader: View {
    let title: String
    let subtitle: String
    let canGoUp: Bool
    let onUp: () -> Void
    let onRefresh: () -> Void
    let extraControl: AnyView?
    @Environment(\.dbPalette) private var palette

    var body: some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
            Spacer(minLength: DroidBridgeSpacing.xs)
            if let extraControl {
                extraControl
            }
            Button(action: onUp) {
                Image(systemName: "chevron.up")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .disabled(!canGoUp)
            .help("Go to parent folder")
            .accessibilityLabel("\(title) parent folder")

            Button(action: onRefresh) {
                Image(systemName: "arrow.clockwise")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help("Refresh \(title) folder")
            .accessibilityLabel("Refresh \(title) folder")
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, DroidBridgeSpacing.xs)
        .background(palette.elevatedSurface)
    }
}

private struct SelectableBrowserRow: View {
    let name: String
    let isDirectory: Bool
    let size: UInt64
    let isSelected: Bool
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
                .fill(isSelected ? palette.selectedSurface : Color.clear)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .stroke(isSelected ? palette.primaryAccent.opacity(0.45) : Color.clear, lineWidth: 1)
        )
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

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
                Image(systemName: "checkmark.circle.fill")
                    .foregroundStyle(palette.success)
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
