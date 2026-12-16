import AppKit
import DroidBridgeWiFi
import SwiftUI

public enum DroidBridgeSettingsCategory: String, CaseIterable, Identifiable {
    case general = "General"
    case appearance = "Appearance"
    case devices = "Devices"
    case storage = "Storage"
    case transfers = "Transfers"
    case notifications = "Notifications"
    case privacy = "Privacy"
    case about = "About"

    public var id: String { rawValue }

    var symbolName: String {
        switch self {
        case .general: return "gearshape"
        case .appearance: return "paintbrush"
        case .devices: return "iphone.and.arrow.forward"
        case .storage: return "folder.badge.person.crop"
        case .transfers: return "arrow.up.arrow.down.circle"
        case .notifications: return "bell.badge"
        case .privacy: return "hand.raised"
        case .about: return "info.circle"
        }
    }
}

public struct SettingsView: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var queue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    @ObservedObject private var textBridgeStore: TextBridgeStore
    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss

    private let isModalSheet: Bool
    @State private var selectedCategory: DroidBridgeSettingsCategory = .general
    @State private var cacheSizeDisplay: String = ""
    @State private var notificationStatus: String = "Checking…"
    @State private var showingWiFiPairingSheet = false
    @State private var showingRenameSheet = false
    @State private var renameDraft: String = ""
    @State private var devicePendingUnpair: TrustedDeviceSummary?

    public init(viewModel: AppViewModel, isModalSheet: Bool = false) {
        self.viewModel = viewModel
        self._queue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
        self._textBridgeStore = ObservedObject(wrappedValue: viewModel.wifiManager.textBridgeStore)
        self.isModalSheet = isModalSheet
    }

    public var body: some View {
        HStack(spacing: 0) {
            sidebarView

            Rectangle()
                .fill(palette.border)
                .frame(width: 1)

            VStack(spacing: 0) {
                detailHeader
                Rectangle()
                    .fill(palette.border)
                    .frame(height: 1)

                ScrollView {
                    VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                        detailBody
                    }
                    .padding(DroidBridgeSpacing.lg)
                    .frame(maxWidth: .infinity, alignment: .topLeading)
                }
            }
            .background(palette.background)
        }
        .frame(width: 680, height: 500)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .onAppear {
            cacheSizeDisplay = viewModel.cacheUsageSummary()
            Task {
                notificationStatus = await wifiManager.notificationAuthorizationSummary()
            }
        }
        .sheet(isPresented: $showingWiFiPairingSheet) {
            WiFiPairingSheet(wifiManager: wifiManager)
                .environment(\.dbPalette, palette)
                .preferredColorScheme(viewModel.appearancePreference.preferredColorScheme)
        }
        .sheet(isPresented: $showingRenameSheet) {
            renameDeviceSheet
        }
        .alert(
            "Unpair Device?",
            isPresented: Binding(
                get: { devicePendingUnpair != nil },
                set: { if !$0 { devicePendingUnpair = nil } }
            ),
            presenting: devicePendingUnpair
        ) { peer in
            Button("Cancel", role: .cancel) { devicePendingUnpair = nil }
            Button("Unpair", role: .destructive) {
                wifiManager.revokeDevice(peer)
                devicePendingUnpair = nil
            }
        } message: { peer in
            Text("Revokes wireless pairing and shared folder access for \(peer.name). Original files on your Mac and phone are never deleted.")
        }
    }

    private var sidebarView: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.tertiaryText)
                .padding(.horizontal, DroidBridgeSpacing.sm)
                .padding(.top, DroidBridgeSpacing.md)
                .padding(.bottom, DroidBridgeSpacing.xxs)

            ForEach(DroidBridgeSettingsCategory.allCases) { category in
                let isSelected = selectedCategory == category
                Button {
                    selectedCategory = category
                } label: {
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Image(systemName: category.symbolName)
                            .font(.callout)
                            .foregroundStyle(isSelected ? palette.primaryAccent : palette.secondaryText)
                            .frame(width: 18)
                        Text(category.rawValue)
                            .font(.callout.weight(isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected ? palette.primaryText : palette.secondaryText)
                        Spacer()
                    }
                    .padding(.horizontal, DroidBridgeSpacing.sm)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(isSelected ? palette.selectedSurface : Color.clear)
                    )
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Spacer()
        }
        .padding(.horizontal, DroidBridgeSpacing.xs)
        .frame(width: 168)
        .background(palette.navigationSurface)
    }

    private var detailHeader: some View {
        HStack {
            Text(selectedCategory.rawValue)
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.primaryText)
            Spacer()
            if isModalSheet {
                Button("Done") { dismiss() }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.lg)
        .padding(.vertical, DroidBridgeSpacing.sm)
        .background(palette.surface)
    }

    @ViewBuilder
    private var detailBody: some View {
        switch selectedCategory {
        case .general:
            generalSection
        case .appearance:
            appearanceSection
        case .devices:
            devicesSection
        case .storage:
            storageSection
        case .transfers:
            transfersSection
        case .notifications:
            notificationsSection
        case .privacy:
            privacySection
        case .about:
            aboutSection
        }
    }

    private var generalSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Mac Identity") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(wifiManager.hostDisplayName)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("Shown to your phone during Wi-Fi pairing and transfers.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Button("Rename…") {
                        renameDraft = wifiManager.hostDisplayName
                        showingRenameSheet = true
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }
            }

            settingsCard("Startup Folder") {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    VStack(alignment: .leading, spacing: 2) {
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
                    Button("Choose…") { chooseDefaultFolder() }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    if viewModel.defaultLocalDirectoryURL != LocalBrowserService.defaultDirectory() {
                        Button("Home") { viewModel.resetDefaultLocalDirectoryToHome() }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }
            }

            settingsCard("Wireless Connection") {
                Toggle("Enable Wi-Fi Pairing & Transfers", isOn: Binding(
                    get: { wifiManager.isEnabled },
                    set: { enabled in Task { await wifiManager.setEnabled(enabled) } }
                ))
                .toggleStyle(.switch)
                .font(.callout)
                .foregroundStyle(palette.primaryText)
                Text("USB/MTP transfers remain available regardless of Wi-Fi state.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
        }
    }

    private var appearanceSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Theme") {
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
                Text("Dark is DroidBridge's flagship Concept 02 Liquid Glass theme. System follows macOS.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            settingsCard("File Browser Defaults") {
                HStack(spacing: DroidBridgeSpacing.md) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Mac Pane")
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
                        Text("Phone Pane")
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

                Divider().overlay(palette.border)

                HStack {
                    Text("Grid Thumbnail Size")
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                    Picker("Grid Tile Size", selection: Binding(
                        get: { nearestGridPreset(viewModel.gridTileSize) },
                        set: { viewModel.setGridTileSize($0) }
                    )) {
                        Text("Compact").tag(100.0)
                        Text("Standard").tag(118.0)
                        Text("Large").tag(144.0)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 220)
                }
            }
        }
    }

    private var devicesSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Trusted Phones") {
                HStack {
                    Text("Pair once with a QR code to enable trusted wireless reconnect.")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Button("Pair New Phone…") {
                        showingWiFiPairingSheet = true
                    }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .disabled(!wifiManager.isEnabled)
                }

                if wifiManager.trustedDevices.isEmpty {
                    Text("No trusted phones paired yet.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                } else {
                    ForEach(wifiManager.trustedDevices) { device in
                        let state = wifiManager.peerConnectionState(for: device.pairId)
                        HStack(spacing: DroidBridgeSpacing.sm) {
                            Circle()
                                .fill(stateColor(state))
                                .frame(width: 8, height: 8)
                            VStack(alignment: .leading, spacing: 1) {
                                Text(device.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(palette.primaryText)
                                Text(stateLabel(state))
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            }
                            Spacer()
                            Button("Unpair") {
                                devicePendingUnpair = device
                            }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        }
                        .padding(.vertical, 3)
                    }
                }
            }
        }
    }

    private var storageSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            if wifiManager.trustedDevices.isEmpty {
                settingsCard("Authorized Shared Folders") {
                    Text("Pair a phone first to share specific Mac folders or view folders shared by your phone.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
            } else {
                ForEach(wifiManager.trustedDevices) { device in
                    settingsCard(device.name) {
                        HStack {
                            Text("Mac Folders Shared with \(device.name)")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryText)
                            Spacer()
                            Button("Share Mac Folder…") {
                                pickAndAuthorizeMacFolder(for: device.pairId)
                            }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        }

                        let macGrants = wifiManager.macGrants(for: device.pairId)
                        if macGrants.isEmpty {
                            Text("No Mac folders shared.")
                                .font(.caption)
                                .foregroundStyle(palette.tertiaryText)
                        } else {
                            ForEach(macGrants) { grant in
                                HStack(spacing: DroidBridgeSpacing.xs) {
                                    Image(systemName: "folder.fill")
                                        .font(.caption)
                                        .foregroundStyle(palette.mutedGold)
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

                        Divider().overlay(palette.border)

                        let phoneGrants = wifiManager.androidGrants(for: device.pairId)
                        Text("Phone Folders Shared with This Mac: \(phoneGrants.isEmpty ? "None synced yet" : phoneGrants.map(\.name).joined(separator: ", "))")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            }
        }
    }

    private var transfersSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Receiving & Conflict Protection") {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Default Save Folder")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text(viewModel.defaultLocalDirectoryURL.path)
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                    }
                    Spacer()
                    Button("Choose…") { chooseDefaultFolder() }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }
                Divider().overlay(palette.border)
                Text("Duplicate filenames always prompt with Keep Both, Skip, or Cancel so existing files are never silently overwritten.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            settingsCard("Transfer History") {
                HStack {
                    Text("\(queue.history.count) recent transfer record(s) stored locally.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Button("Clear History") {
                        queue.clearHistory()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(queue.history.isEmpty)
                }
            }
        }
    }

    private var notificationsSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("macOS Notification Permission") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("System Status: \(notificationStatus)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Alerts never display private Text Bridge message contents.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    if notificationStatus == "Not Requested" {
                        Button("Enable…") {
                            wifiManager.requestNotificationAuthorization()
                            Task { notificationStatus = await wifiManager.notificationAuthorizationSummary() }
                        }
                        .buttonStyle(DroidBridgePrimaryButtonStyle())
                    } else if notificationStatus == "Denied in System Settings" {
                        Button("System Settings…") {
                            wifiManager.openSystemNotificationSettings()
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }
            }

            settingsCard("Alert Preferences") {
                Toggle("Incoming Wireless File Offers (when inactive)", isOn: Binding(
                    get: { wifiManager.notifyIncomingFiles },
                    set: { wifiManager.notifyIncomingFiles = $0 }
                ))
                .toggleStyle(.switch)
                .font(.callout)
                .foregroundStyle(palette.primaryText)

                Toggle("Incoming Text Bridge Messages", isOn: Binding(
                    get: { wifiManager.notifyIncomingText },
                    set: { wifiManager.notifyIncomingText = $0 }
                ))
                .toggleStyle(.switch)
                .font(.callout)
                .foregroundStyle(palette.primaryText)
            }
        }
    }

    private var privacySection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Caches & In-Memory Data") {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Thumbnails & Quick Look Previews")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("Cached usage: \(cacheSizeDisplay.isEmpty ? "0 KB" : cacheSizeDisplay)")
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

                Divider().overlay(palette.border)

                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Text Bridge Memory")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                        Text("\(textBridgeStore.messages.count) in-memory item(s) • Never written to disk")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                    Spacer()
                    Button("Clear Text") {
                        textBridgeStore.clearAll()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(textBridgeStore.messages.isEmpty)
                }
            }

            settingsCard("Security & Access Boundaries") {
                Text("• Only explicitly shared folders are accessible over Wi-Fi; Full Disk Access is never required.\n• Trusted device credentials are stored in macOS Keychain with fail-closed verification.\n• Text Bridge never monitors or replaces your Mac clipboard automatically.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var aboutSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            settingsCard("Application") {
                HStack(spacing: DroidBridgeSpacing.md) {
                    if let icon = appIconImage() {
                        Image(nsImage: icon)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 52, height: 52)
                    } else {
                        Image(systemName: "arrow.left.arrow.right.square.fill")
                            .font(.system(size: 38))
                            .foregroundStyle(palette.primaryAccent)
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text("DroidBridge for macOS")
                            .font(.headline)
                            .foregroundStyle(palette.primaryText)
                        Text("Version \(viewModel.applicationVersionSummary)")
                            .font(.callout)
                            .foregroundStyle(palette.secondaryText)
                        Text("USB/MTP + Pinned Wi-Fi File Transfer, Remote Browsing & Text Bridge")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryText)
                    }
                    Spacer()
                }
            }

            settingsCard("Open Source Components") {
                Text("Bundled native libraries: libmtp (LGPL-2.1-or-later), libusb (LGPL-2.1-or-later), and SwiftNIO / Swift Crypto / Swift Certificates (Apache-2.0).")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
    }

    private var renameDeviceSheet: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            Text("Rename This Mac")
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            TextField("Mac display name", text: $renameDraft)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Reset Default") {
                    wifiManager.setHostDisplayName("")
                    showingRenameSheet = false
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                Spacer()
                Button("Cancel") { showingRenameSheet = false }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                Button("Save") {
                    wifiManager.setHostDisplayName(renameDraft)
                    showingRenameSheet = false
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(renameDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 340)
        .background(palette.background)
        .environment(\.dbPalette, palette)
    }

    private func settingsCard<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            Text(title)
                .font(.headline)
                .foregroundStyle(palette.primaryText)
            content()
        }
        .padding(DroidBridgeSpacing.md)
        .frame(maxWidth: .infinity, alignment: .leading)
        .liquidGlassSurface(cornerRadius: DroidBridgeRadius.panel, elevated: false)
    }

    private func stateColor(_ state: WiFiPeerConnectionState) -> Color {
        switch state {
        case .connected: return palette.success
        case .temporarilyUnavailable: return palette.warning
        case .authRejected: return palette.error
        case .notPaired, .disconnected, .unavailable: return palette.tertiaryText
        }
    }

    private func stateLabel(_ state: WiFiPeerConnectionState) -> String {
        switch state {
        case .connected: return "Connected"
        case .temporarilyUnavailable: return "Temporarily Unavailable"
        case .disconnected: return "Disconnected"
        case .unavailable: return "Unavailable"
        case .notPaired: return "Not Paired"
        case .authRejected: return "Authentication Rejected"
        }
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
