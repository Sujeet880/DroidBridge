import DroidBridgeWiFi
import SwiftUI

public struct WiFiPairingSheet: View {
    @ObservedObject var wifiManager: WiFiManager
    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var showManualDetails = false
    @State private var copiedDetails = false
    @State private var isQRExpanded = false

    public init(wifiManager: WiFiManager) {
        self.wifiManager = wifiManager
    }

    private var qrDisplaySize: CGFloat {
        isQRExpanded ? 480 : 320
    }

    private var quietZonePadding: CGFloat {
        isQRExpanded ? 20 : 16
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                HStack(alignment: .top) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Pair Phone over Wi-Fi")
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text("Scan this code with DroidBridge on your phone while on the same Wi-Fi network.")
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
            }
            .padding(DroidBridgeSpacing.lg)
        }
        .frame(width: isQRExpanded ? 580 : 460)
        .frame(maxHeight: 760)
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
        VStack(alignment: .center, spacing: DroidBridgeSpacing.md) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(Color.white)
                    .frame(
                        width: qrDisplaySize + quietZonePadding * 2,
                        height: qrDisplaySize + quietZonePadding * 2
                    )

                if let qrImage = wifiManager.activePairingQRImage {
                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: qrDisplaySize, height: qrDisplaySize)
                } else {
                    VStack(spacing: 8) {
                        Image(systemName: wifiManager.isEnabled ? "qrcode" : "wifi.slash")
                            .font(.system(size: 36))
                            .foregroundStyle(Color.gray)
                        Text(wifiManager.isEnabled ? "Code expired" : "Wi-Fi off")
                            .font(.callout)
                            .foregroundStyle(Color.gray)
                    }
                }
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel("Pairing QR Code")

            HStack(spacing: DroidBridgeSpacing.xs) {
                Circle()
                    .fill(statusColor)
                    .frame(width: 8, height: 8)

                if wifiManager.inviteSecondsRemaining > 0 {
                    Text("\(statusSummaryText) • Expires in \(wifiManager.inviteSecondsRemaining)s")
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                        .monospacedDigit()
                } else if let err = wifiManager.statusErrorMessage {
                    Text(err)
                        .font(.caption)
                        .foregroundStyle(palette.warning)
                        .fixedSize(horizontal: false, vertical: true)
                } else {
                    Text(statusSummaryText)
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }

                Spacer()

                Button {
                    withAnimation(.easeInOut(duration: 0.15)) {
                        isQRExpanded.toggle()
                    }
                } label: {
                    Label(
                        isQRExpanded ? "Compact QR" : "Expand QR",
                        systemImage: isQRExpanded ? "arrow.down.right.and.arrow.up.left" : "arrow.up.left.and.arrow.down.right"
                    )
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(wifiManager.activePairingQRImage == nil)

                Button("Generate New Code") {
                    Task { await wifiManager.beginPairingWindow() }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(!wifiManager.isEnabled)
            }

            if let payload = wifiManager.activePairingPayload {
                DisclosureGroup("Manual Connection Details", isExpanded: $showManualDetails) {
                    HStack {
                        Text("Address")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(palette.secondaryText)
                            .frame(width: 60, alignment: .leading)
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
                    .padding(.top, DroidBridgeSpacing.xxs)
                }
                .font(.caption.weight(.medium))
                .foregroundStyle(palette.secondaryText)
                .frame(maxWidth: .infinity, alignment: .leading)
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

    private var statusColor: Color {
        switch wifiManager.serverState {
        case .listening:
            return palette.success
        case .starting:
            return palette.warning
        case .failed:
            return palette.error
        case .stopped:
            return wifiManager.isEnabled ? palette.warning : palette.tertiaryText
        }
    }

    private var statusSummaryText: String {
        switch wifiManager.serverState {
        case .listening:
            return "Ready to Pair"
        case .starting:
            return "Starting Wi-Fi Service…"
        case .failed:
            return "Wi-Fi Unavailable"
        case .stopped:
            return wifiManager.isEnabled ? "Starting…" : "Wi-Fi Pairing Off"
        }
    }
}
