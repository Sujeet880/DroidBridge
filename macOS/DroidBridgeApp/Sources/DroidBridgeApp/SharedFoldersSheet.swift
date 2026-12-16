import AppKit
import DroidBridgeWiFi
import SwiftUI

struct SharedFoldersSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var wifiManager: WiFiManager
    let embedded: Bool
    let onOpenedPhoneFolder: (() -> Void)?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dbPalette) private var palette

    @State private var selectedPairId: UUID?
    @State private var sharingError: String?

    init(
        viewModel: AppViewModel,
        wifiManager: WiFiManager,
        embedded: Bool = false,
        onOpenedPhoneFolder: (() -> Void)? = nil
    ) {
        self.viewModel = viewModel
        self.wifiManager = wifiManager
        self.embedded = embedded
        self.onOpenedPhoneFolder = onOpenedPhoneFolder
    }

    private var activeDevice: TrustedDeviceSummary? {
        if let selectedPairId,
           let match = wifiManager.trustedDevices.first(where: { $0.pairId == selectedPairId }) {
            return match
        }
        if let resolved = viewModel.activeWiFiTargetPairID,
           let match = wifiManager.trustedDevices.first(where: { $0.pairId == resolved }) {
            return match
        }
        return wifiManager.preferredReachablePeer() ?? wifiManager.trustedDevices.first
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            headerView

            if !wifiManager.isEnabled {
                statusBanner(
                    icon: "wifi.slash",
                    title: "Wi-Fi Pairing Is Disabled",
                    message: "Turn on Wi-Fi Pairing & Transfers in Settings to share folders wirelessly.",
                    color: palette.warning
                )
            } else if wifiManager.trustedDevices.isEmpty {
                statusBanner(
                    icon: "iphone.slash",
                    title: "No Paired Phone",
                    message: "Pair an Android phone over Wi-Fi first, then choose which folders to share.",
                    color: palette.secondaryText
                )
            } else if let device = activeDevice {
                if wifiManager.trustedDevices.count > 1 {
                    Picker("Device", selection: Binding(
                        get: { device.pairId },
                        set: { selectedPairId = $0 }
                    )) {
                        ForEach(wifiManager.trustedDevices, id: \.pairId) { peer in
                            Text(peer.name).tag(peer.pairId)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(maxWidth: 280)
                }

                ScrollView {
                    VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                        myMacSection(for: device)
                        myPhoneSection(for: device)
                    }
                }
            }

            if let sharingError {
                Text(sharingError)
                    .font(.caption)
                    .foregroundStyle(palette.error)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(
            minWidth: embedded ? nil : 560,
            maxWidth: .infinity,
            minHeight: embedded ? nil : 520,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(palette.background)
        .onAppear {
            selectedPairId = viewModel.activeWiFiTargetPairID ?? wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
        }
    }

    private var headerView: some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Shared Folders")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                if let device = activeDevice {
                    let connected = wifiManager.isPeerRecentlyReachable(device.pairId)
                    HStack(spacing: 6) {
                        Circle()
                            .fill(connected ? palette.success : palette.tertiaryText)
                            .frame(width: 7, height: 7)
                        Text(connected ? "\(device.name) • Connected" : "\(device.name) • Disconnected")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }
                }
            }
            Spacer()
            if !embedded {
                Button("Done") { dismiss() }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder
    private func myMacSection(for device: TrustedDeviceSummary) -> some View {
        let grants = wifiManager.macGrants(for: device.pairId)
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("My Mac")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text("Folders shared with \(device.name). Removing sharing never deletes your files.")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
                Spacer()
                Button("Share a Folder…") {
                    pickAndShareMacFolder(for: device.pairId)
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
            }

            if grants.isEmpty {
                emptyRow(
                    icon: "folder.badge.plus",
                    title: "No Mac Folders Shared",
                    subtitle: "Choose a folder to let \(device.name) browse it wirelessly (Read-Only by default)."
                )
            } else {
                VStack(spacing: DroidBridgeSpacing.xs) {
                    ForEach(grants, id: \.grantId) { grant in
                        macGrantRow(grant, device: device)
                    }
                }
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
        )
    }

    @ViewBuilder
    private func macGrantRow(_ grant: LocalFolderGrantRecord, device: TrustedDeviceSummary) -> some View {
        HStack(spacing: DroidBridgeSpacing.sm) {
            Image(systemName: "folder.fill")
                .foregroundStyle(palette.primaryAccent)
            VStack(alignment: .leading, spacing: 2) {
                Text(grant.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text("Shared with \(device.name) • \(accessLabel(access: grant.access.rawValue, allowDelete: grant.allowDelete))")
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            Toggle("Write", isOn: Binding(
                get: { grant.access == .readWrite },
                set: { canWrite in
                    sharingError = nil
                    wifiManager.setMacGrantAccess(
                        grantId: grant.grantId,
                        pairId: device.pairId,
                        access: canWrite ? .readWrite : .readOnly
                    )
                }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)

            Toggle("Delete", isOn: Binding(
                get: { grant.allowDelete },
                set: { canDelete in
                    sharingError = nil
                    wifiManager.setMacGrantAllowDelete(
                        grantId: grant.grantId,
                        pairId: device.pairId,
                        allowDelete: canDelete
                    )
                }
            ))
            .toggleStyle(.checkbox)
            .font(.caption)
            .disabled(grant.access != .readWrite)

            Button("Remove") {
                sharingError = nil
                wifiManager.revokeMacGrant(grantId: grant.grantId, pairId: device.pairId)
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help("Remove sharing (original files on Mac are preserved)")
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.elevatedSurface)
        )
    }

    @ViewBuilder
    private func myPhoneSection(for device: TrustedDeviceSummary) -> some View {
        let peerState = wifiManager.peerConnectionState(for: device.pairId)
        let hasSynced = wifiManager.hasSyncedAndroidGrants(for: device.pairId)
        let androidGrants = wifiManager.androidGrants(for: device.pairId)
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text("My Phone")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Text("Folders shared from \(device.name) for wireless browsing.")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }

            if peerState == .disconnected && androidGrants.isEmpty {
                emptyRow(
                    icon: "wifi.exclamationmark",
                    title: "Phone Disconnected",
                    subtitle: "Open DroidBridge on \(device.name) over Wi-Fi to view its shared folders."
                )
            } else if peerState == .temporarilyUnavailable && androidGrants.isEmpty {
                emptyRow(
                    icon: "arrow.triangle.2.circlepath",
                    title: "\(device.name) Temporarily Unavailable",
                    subtitle: "DroidBridge on your phone may be in the background. Return to DroidBridge on your phone to sync folders."
                )
            } else if !hasSynced && androidGrants.isEmpty {
                emptyRow(
                    icon: "clock.arrow.2.circlepath",
                    title: "Waiting for Phone Folders…",
                    subtitle: "Connected to \(device.name). Waiting for shared-folder list from DroidBridge on your phone."
                )
            } else if androidGrants.isEmpty {
                emptyRow(
                    icon: "iphone",
                    title: "No Phone Folders Shared Yet",
                    subtitle: "On \(device.name), open DroidBridge → Phone Storage Access → Add Folder. Authorized folders appear here automatically."
                )
            } else {
                VStack(spacing: DroidBridgeSpacing.xs) {
                    ForEach(androidGrants, id: \.grantId) { grant in
                        HStack(spacing: DroidBridgeSpacing.sm) {
                            Image(systemName: "folder.fill")
                                .foregroundStyle(palette.primaryAccent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(grant.name)
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(palette.primaryText)
                                    .lineLimit(1)
                                Text("\(accessLabel(access: grant.access, allowDelete: grant.allowDelete))\(grant.resolvedScope == "shared_storage" ? " • Full Shared Storage" : "")")
                                    .font(.caption2)
                                    .foregroundStyle(palette.secondaryText)
                            }
                            Spacer()
                            Button("Open") {
                                Task {
                                    await viewModel.openWiFiRemoteGrant(grantId: grant.grantId, pairId: device.pairId)
                                    if embedded {
                                        onOpenedPhoneFolder?()
                                    } else {
                                        dismiss()
                                    }
                                }
                            }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        }
                        .padding(.horizontal, DroidBridgeSpacing.sm)
                        .padding(.vertical, 6)
                        .background(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                .fill(palette.elevatedSurface)
                        )
                    }
                }
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
        )
    }

    @ViewBuilder
    private func emptyRow(icon: String, title: String, subtitle: String) -> some View {
        HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(palette.tertiaryText)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(palette.primaryText)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer()
        }
        .padding(DroidBridgeSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.elevatedSurface)
        )
    }

    @ViewBuilder
    private func statusBanner(icon: String, title: String, message: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text(message)
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
        )
    }

    private func accessLabel(access: String, allowDelete: Bool) -> String {
        if access == "read_write" {
            return allowDelete ? "Read, Write & Delete" : "Read & Write"
        }
        return "Read-Only"
    }

    private func pickAndShareMacFolder(for pairId: UUID) {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.prompt = "Share Folder"
        panel.message = "Choose a Mac folder to share wirelessly (Read-Only by default)."
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do {
            sharingError = nil
            _ = try wifiManager.authorizeMacFolder(pairId: pairId, folderURL: url, access: .readOnly)
        } catch {
            sharingError = UserFacingErrorMapper.message(for: error)
        }
    }
}
