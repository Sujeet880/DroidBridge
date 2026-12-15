import AppKit
import DroidBridgeWiFi
import SwiftUI

public struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var queue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    private let isModalSheet: Bool
    @State private var cacheSizeDisplay: String = ""
    @State private var showingWiFiPairingSheet = false

    public init(viewModel: AppViewModel, isModalSheet: Bool = false) {
        self.viewModel = viewModel
        self._queue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self.isModalSheet = isModalSheet
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Settings")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Preferences for DroidBridge on this Mac.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                if isModalSheet {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
                }
            }

            // 1. Appearance
            settingsSection("Appearance") {
                Picker("Appearance", selection: Binding(
                    get: { viewModel.appearancePreference },
                    set: { viewModel.setAppearancePreference($0) }
                )) {
                    ForEach(AppearancePreference.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Appearance mode")

                Text("Dark is DroidBridge's flagship theme. System follows macOS.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            // 2. Browsing & Default Views
            settingsSection("File Browser") {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Default Mac Folder")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text(viewModel.defaultLocalDirectoryURL.path)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(viewModel.defaultLocalDirectoryURL.path)
                    }
                    Spacer()
                    Button("Choose…") {
                        chooseDefaultFolder()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())

                    if viewModel.defaultLocalDirectoryURL != LocalBrowserService.defaultDirectory() {
                        Button("Home") {
                            viewModel.resetDefaultLocalDirectoryToHome()
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }

                Divider()
                    .overlay(palette.border)

                HStack(spacing: DroidBridgeSpacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mac View")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        Picker("Mac View", selection: Binding(
                            get: { viewModel.localViewMode },
                            set: { viewModel.setLocalViewMode($0) }
                        )) {
                            ForEach(PaneViewMode.allCases, id: \.rawValue) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }

                    VStack(alignment: .leading, spacing: 4) {
                        Text("Phone View")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(palette.secondaryText)
                        Picker("Phone View", selection: Binding(
                            get: { viewModel.remoteViewMode },
                            set: { viewModel.setRemoteViewMode($0) }
                        )) {
                            ForEach(PaneViewMode.allCases, id: \.rawValue) { mode in
                                Text(mode.title).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .labelsHidden()
                    }
                }

                HStack {
                    Text("Grid Thumbnail Size")
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Picker("Grid Size", selection: Binding(
                        get: { nearestGridPreset(viewModel.gridTileSize) },
                        set: { viewModel.setGridTileSize($0) }
                    )) {
                        Text("Small").tag(100.0)
                        Text("Medium").tag(118.0)
                        Text("Large").tag(144.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 190)
                }
            }

            // 3. Caches & Transfer History
            settingsSection("Storage & History") {
                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Thumbnails & Previews Cache")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("\(cacheSizeDisplay) used on disk (bounded automatically)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Button("Clear Caches") {
                        viewModel.clearThumbnailAndPreviewCaches()
                        cacheSizeDisplay = viewModel.cacheUsageSummary()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }

                Divider()
                    .overlay(palette.border)

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Transfer History")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("\(queue.history.count) recent entries retained (max 100)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Button("Clear History") {
                        queue.clearHistory()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(queue.history.isEmpty)
                }
            }

            // 4. Wi-Fi Pairing & Trusted Devices
            settingsSection("Wi-Fi Pairing") {
                Toggle("Enable local Wi-Fi pairing service", isOn: Binding(
                    get: { wifiManager.isEnabled },
                    set: { enabled in Task { await wifiManager.setEnabled(enabled) } }
                ))
                .toggleStyle(.checkbox)
                .font(.callout)
                .foregroundStyle(palette.primaryText)

                HStack {
                    VStack(alignment: .leading, spacing: 1) {
                        Text("Trusted Phones")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text(wifiManager.trustedDevices.isEmpty ? "No phones paired yet." : "\(wifiManager.trustedDevices.count) trusted device(s)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Button("Pair Phone…") {
                        showingWiFiPairingSheet = true
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!wifiManager.isEnabled)
                }

                if !wifiManager.trustedDevices.isEmpty {
                    Divider()
                        .overlay(palette.border)
                    ForEach(wifiManager.trustedDevices) { device in
                        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                            HStack {
                                Text(device.name)
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(palette.primaryText)
                                Spacer()
                                Button("Share Mac Folder…") {
                                    pickAndAuthorizeMacFolder(for: device.pairId)
                                }
                                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                                Button("Revoke") {
                                    wifiManager.revokeDevice(device)
                                }
                                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                            }

                            let grants = wifiManager.macGrants(for: device.pairId)
                            if grants.isEmpty {
                                Text("No Mac folders shared with \(device.name).")
                                    .font(.caption2)
                                    .foregroundStyle(palette.tertiaryText)
                            } else {
                                ForEach(grants) { grant in
                                    HStack(spacing: DroidBridgeSpacing.xs) {
                                        Image(systemName: "folder")
                                            .font(.caption)
                                            .foregroundStyle(palette.primaryAccent)
                                        Text(grant.name)
                                            .font(.caption)
                                            .foregroundStyle(palette.primaryText)
                                            .lineLimit(1)
                                        Spacer()
                                        Toggle("Write", isOn: Binding(
                                            get: { grant.access == .readWrite },
                                            set: { wifiManager.setMacGrantAccess(grantId: grant.grantId, pairId: device.pairId, access: $0 ? .readWrite : .readOnly) }
                                        ))
                                        .toggleStyle(.checkbox)
                                        .font(.caption2)

                                        Toggle("Delete", isOn: Binding(
                                            get: { grant.allowDelete },
                                            set: { wifiManager.setMacGrantAllowDelete(grantId: grant.grantId, pairId: device.pairId, allowDelete: $0) }
                                        ))
                                        .toggleStyle(.checkbox)
                                        .font(.caption2)
                                        .disabled(grant.access != .readWrite)

                                        Button("Remove") {
                                            wifiManager.revokeMacGrant(grantId: grant.grantId, pairId: device.pairId)
                                        }
                                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                                    }
                                }
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }

            // 5. About DroidBridge
            HStack(spacing: DroidBridgeSpacing.sm) {
                if let icon = appIconImage() {
                    Image(nsImage: icon)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: 34, height: 34)
                } else {
                    Image(systemName: "arrow.left.arrow.right.square.fill")
                        .font(.system(size: 24))
                        .foregroundStyle(palette.primaryAccent)
                }

                VStack(alignment: .leading, spacing: 1) {
                    Text("DroidBridge")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Version \(viewModel.applicationVersionSummary)")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
            }
            .padding(.top, DroidBridgeSpacing.xxs)
            }
            .padding(DroidBridgeSpacing.lg)
        }
        .frame(width: 480, height: 610)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .onAppear {
            cacheSizeDisplay = viewModel.cacheUsageSummary()
        }
        .sheet(isPresented: $showingWiFiPairingSheet) {
            WiFiPairingSheet(wifiManager: wifiManager)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
    }

    private func settingsSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            content()
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    private func chooseDefaultFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.directoryURL = viewModel.defaultLocalDirectoryURL
        panel.prompt = "Set Default"
        if panel.runModal() == .OK, let url = panel.url {
            viewModel.setDefaultLocalDirectory(url)
        }
    }

    private func pickAndAuthorizeMacFolder(for pairId: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Share Folder"
        if panel.runModal() == .OK, let url = panel.url {
            _ = try? wifiManager.authorizeMacFolder(pairId: pairId, folderURL: url, access: .readOnly)
        }
    }

    private func nearestGridPreset(_ size: Double) -> Double {
        let presets = [100.0, 118.0, 144.0]
        return presets.min(by: { abs($0 - size) < abs($1 - size) }) ?? 118.0
    }

    private func appIconImage() -> NSImage? {
        if let url = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let loaded = NSImage(contentsOf: url) {
            return loaded
        }
        let app: NSApplication? = NSApp
        return app?.applicationIconImage
    }
}
