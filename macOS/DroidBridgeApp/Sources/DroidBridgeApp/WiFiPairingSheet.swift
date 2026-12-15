import DroidBridgeWiFi
import SwiftUI

public struct WiFiPairingSheet: View {
    @ObservedObject var wifiManager: WiFiManager
    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var showManualDetails = false
    @State private var copiedDetails = false

    public init(wifiManager: WiFiManager) {
        self.wifiManager = wifiManager
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("Pair Phone over Wi-Fi")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Scan this temporary code with DroidBridge on Android while connected to the same Wi-Fi network.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button("Done") {
                    wifiManager.stopPairingWindow()
                    dismiss()
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .keyboardShortcut(.cancelAction)
            }

            if let pending = wifiManager.pendingApproval {
                approvalPromptCard(pending)
            }

            qrSectionCard

            if !wifiManager.trustedDevices.isEmpty {
                trustedDevicesSection
            }

            if !wifiManager.discoveredDevices.isEmpty {
                nearbyDiscoverySection
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 480)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .onAppear {
            Task { await wifiManager.beginPairingWindow() }
        }
        .onDisappear {
            wifiManager.stopPairingWindow()
        }
    }

    @ViewBuilder
    private func approvalPromptCard(_ pending: PendingPairApproval) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            HStack(spacing: DroidBridgeSpacing.xs) {
                Image(systemName: "checkmark.shield")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.warning)
                VStack(alignment: .leading, spacing: 1) {
                    Text("Confirm Pairing Request")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text("\"\(pending.phoneName)\" wants to pair with this Mac (\(wifiManager.approvalSecondsRemaining)s remaining).")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
            }

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button("Decline", role: .cancel) {
                    wifiManager.resolveApproval(accept: false)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

                Spacer()

                Button("Allow Pairing") {
                    wifiManager.resolveApproval(accept: true)
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.elevatedSurface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(palette.warning, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var qrSectionCard: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.sm) {
            HStack(spacing: DroidBridgeSpacing.md) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(Color.white)
                        .frame(width: 148, height: 148)

                    if let qrImage = wifiManager.activePairingQRImage {
                        Image(nsImage: qrImage)
                            .interpolation(.none)
                            .resizable()
                            .aspectRatio(contentMode: .fit)
                            .frame(width: 132, height: 132)
                    } else {
                        VStack(spacing: 6) {
                            Image(systemName: wifiManager.isEnabled ? "qrcode" : "wifi.slash")
                                .font(.system(size: 26))
                                .foregroundStyle(Color.gray)
                            Text(wifiManager.isEnabled ? "Code expired" : "Wi-Fi off")
                                .font(.caption)
                                .foregroundStyle(Color.gray)
                        }
                    }
                }
                .accessibilityLabel("Pairing QR Code")

                VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                    HStack(spacing: 6) {
                        Circle()
                            .fill(statusColor)
                            .frame(width: 8, height: 8)
                        Text(statusSummaryText)
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                    }

                    if wifiManager.inviteSecondsRemaining > 0 {
                        Text("Single-use code expires in \(wifiManager.inviteSecondsRemaining)s.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    } else if let err = wifiManager.statusErrorMessage {
                        Text(err)
                            .font(.caption)
                            .foregroundStyle(palette.warning)
                            .fixedSize(horizontal: false, vertical: true)
                    } else {
                        Text("Generate a fresh single-use code to pair a phone.")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                    }

                    Button("New Pairing Code") {
                        Task { await wifiManager.beginPairingWindow() }
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!wifiManager.isEnabled)
                }
                Spacer(minLength: 0)
            }

            if let payload = wifiManager.activePairingPayload {
                DisclosureGroup("Manual Pairing Fallback", isExpanded: $showManualDetails) {
                    VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                        HStack {
                            Text("Endpoint")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 70, alignment: .leading)
                            Text("\(payload.host):\(payload.port)")
                                .font(.caption)
                                .foregroundStyle(palette.primaryText)
                                .monospacedDigit()
                            Spacer()
                            Button(copiedDetails ? "Copied" : "Copy Pairing Code") {
                                if wifiManager.copyPairingPayloadJSONToPasteboard() {
                                    copiedDetails = true
                                    Task { @MainActor in
                                        try? await Task.sleep(nanoseconds: 2_000_000_000)
                                        copiedDetails = false
                                    }
                                }
                            }
                            .buttonStyle(DroidBridgeSecondaryButtonStyle())
                        }
                    }
                    .padding(.top, DroidBridgeSpacing.xxs)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.secondaryText)
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var trustedDevicesSection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            Text("Trusted Phones")
                .font(.headline)
                .foregroundStyle(palette.primaryText)

            VStack(spacing: 6) {
                ForEach(wifiManager.trustedDevices) { device in
                    HStack(spacing: DroidBridgeSpacing.xs) {
                        Image(systemName: "iphone")
                            .foregroundStyle(palette.primaryAccent)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(device.name)
                                .font(.callout.weight(.medium))
                                .foregroundStyle(palette.primaryText)
                            Text("Last seen \(TransferConflictInfo.friendlyDateString(device.lastSeenAt))")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                        }
                        Spacer()
                        Button("Revoke") {
                            wifiManager.revokeDevice(device)
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                    .padding(.horizontal, DroidBridgeSpacing.sm)
                    .padding(.vertical, 6)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(palette.elevatedSurface.opacity(0.6))
                    )
                }
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var nearbyDiscoverySection: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xxs) {
            Text("Nearby on Local Wi-Fi (\(wifiManager.discoveredDevices.count))")
                .font(.caption.weight(.semibold))
                .foregroundStyle(palette.secondaryText)
            ForEach(wifiManager.discoveredDevices.prefix(3)) { peer in
                HStack(spacing: 6) {
                    Image(systemName: "wifi")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                    Text(peer.displayName)
                        .font(.caption)
                        .foregroundStyle(palette.primaryText)
                    Spacer()
                }
            }
        }
        .padding(.horizontal, DroidBridgeSpacing.xs)
    }

    private var statusColor: Color {
        switch wifiManager.serverState {
        case .listening:
            return palette.success
        case .starting:
            return palette.warning
        case .failed:
            return palette.error
        case .stopped:
            return palette.secondaryText
        }
    }

    private var statusSummaryText: String {
        switch wifiManager.serverState {
        case .listening:
            return "Ready for Pairing"
        case .starting:
            return "Starting Wi-Fi Service…"
        case .failed:
            return "Wi-Fi Unavailable"
        case .stopped:
            return wifiManager.isEnabled ? "Starting…" : "Wi-Fi Pairing Off"
        }
    }
}
