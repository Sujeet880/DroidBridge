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
                        Text(headerTitle)
                            .font(.title3.weight(.semibold))
                            .foregroundStyle(palette.primaryText)
                        Text(headerSubtitle)
                            .font(.callout)
                            .foregroundStyle(palette.secondaryText)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Spacer()
                    if case .waiting = wifiManager.pairingSheetState {
                        Button("Done") {
                            wifiManager.stopPairingWindow()
                            dismiss()
                        }
                        .buttonStyle(DroidBridgePrimaryButtonStyle())
                        .keyboardShortcut(.cancelAction)
                    } else if case .success = wifiManager.pairingSheetState {
                        Button("Done") {
                            wifiManager.stopPairingWindow()
                            dismiss()
                        }
                        .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    }
                }

                switch wifiManager.pairingSheetState {
                case .waiting:
                    qrSectionCard
                case .approval(let pending):
                    approvalPromptCard(pending)
                case .success(let phoneName):
                    successConfirmationCard(phoneName: phoneName)
                }

                if case .waiting = wifiManager.pairingSheetState, !wifiManager.trustedDevices.isEmpty {
                    trustedDevicesSection
                }
            }
            .padding(DroidBridgeSpacing.lg)
        }
        .frame(width: sheetWidth)
        .frame(maxHeight: 760)
        .background(palette.background)
        .tint(palette.primaryAccent)
        .onAppear {
            Task { await wifiManager.beginPairingWindow() }
        }
        .onChange(of: wifiManager.shouldDismissPairingSheet) { _, shouldDismiss in
            if shouldDismiss {
                dismiss()
            }
        }
        .onDisappear {
            wifiManager.stopPairingWindow()
        }
    }

    private var sheetWidth: CGFloat {
        if case .waiting = wifiManager.pairingSheetState, isQRExpanded {
            return 580
        }
        return 460
    }

    private var headerTitle: String {
        switch wifiManager.pairingSheetState {
        case .waiting:
            return "Pair Phone over Wi-Fi"
        case .approval:
            return "Confirm Pairing Request"
        case .success:
            return "Connected"
        }
    }

    private var headerSubtitle: String {
        switch wifiManager.pairingSheetState {
        case .waiting:
            return "Scan this code with DroidBridge on your phone while on the same Wi-Fi network."
        case .approval:
            return "A device on your local Wi-Fi network requested access to pair with “\(wifiManager.hostDisplayName)”."
        case .success(let phoneName):
            return "“\(phoneName)” is now connected and trusted."
        }
    }

    @ViewBuilder
    private func approvalPromptCard(_ pending: PendingPairApproval) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
                Image(systemName: "iphone.radiowaves.left.and.right")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(palette.primaryAccent)
                    .frame(width: 40, height: 40)
                    .background(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .fill(palette.selectedSurface)
                    )

                VStack(alignment: .leading, spacing: 4) {
                    Text(pending.phoneName)
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("Allow this phone to pair and reconnect securely with your Mac over local Wi-Fi. You can revoke access anytime in Settings.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                    Text("Waiting for confirmation • \(wifiManager.approvalSecondsRemaining)s remaining")
                        .font(.caption)
                        .foregroundStyle(palette.warning)
                        .monospacedDigit()
                        .padding(.top, 2)
                }
            }

            Divider()
                .overlay(palette.border)

            HStack(spacing: DroidBridgeSpacing.xs) {
                Button("Decline", role: .cancel) {
                    wifiManager.resolveApproval(accept: false)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Allow Pairing") {
                    wifiManager.resolveApproval(accept: true)
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(palette.primaryAccent.opacity(0.6), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private func successConfirmationCard(phoneName: String) -> some View {
        VStack(spacing: DroidBridgeSpacing.sm) {
            Image(systemName: "checkmark.circle.fill")
                .font(.system(size: 44, weight: .semibold))
                .foregroundStyle(palette.success)

            Text("Connected")
                .font(.title3.weight(.semibold))
                .foregroundStyle(palette.primaryText)

            Text("“\(phoneName)” has been paired and added to Trusted Phones.")
                .font(.callout)
                .foregroundStyle(palette.secondaryText)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, DroidBridgeSpacing.xl)
        .padding(.horizontal, DroidBridgeSpacing.lg)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.surface)
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                        .stroke(palette.success.opacity(0.6), lineWidth: 1)
                )
        )
    }

    @ViewBuilder
    private var qrSectionCard: some View {
        VStack(alignment: .center, spacing: DroidBridgeSpacing.md) {
            if let qrImage = wifiManager.activePairingQRImage {
                ZStack {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white)
                        .frame(
                            width: qrDisplaySize + quietZonePadding * 2,
                            height: qrDisplaySize + quietZonePadding * 2
                        )

                    Image(nsImage: qrImage)
                        .interpolation(.none)
                        .resizable()
                        .aspectRatio(contentMode: .fit)
                        .frame(width: qrDisplaySize, height: qrDisplaySize)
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

                    Button("Generate New Code") {
                        Task { await wifiManager.beginPairingWindow() }
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .disabled(!wifiManager.isEnabled)
                }
            } else {
                VStack(spacing: DroidBridgeSpacing.sm) {
                    Image(systemName: wifiManager.isEnabled ? "qrcode.viewfinder" : "wifi.slash")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(wifiManager.statusErrorMessage == nil ? palette.secondaryText : palette.warning)

                    Text(wifiManager.statusErrorMessage ?? (wifiManager.isEnabled ? "Ready to generate a fresh pairing code." : "Wi-Fi pairing is disabled in Settings."))
                        .font(.callout)
                        .foregroundStyle(palette.primaryText)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, DroidBridgeSpacing.md)

                    Button("Generate New Code") {
                        Task { await wifiManager.beginPairingWindow() }
                    }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .disabled(!wifiManager.isEnabled)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, DroidBridgeSpacing.lg)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.elevatedSurface)
                )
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
