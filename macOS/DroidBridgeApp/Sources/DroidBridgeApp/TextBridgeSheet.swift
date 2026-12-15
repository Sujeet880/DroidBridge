import DroidBridgeWiFi
import SwiftUI

struct TextBridgeSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var wifiManager: WiFiManager
    @ObservedObject var store: TextBridgeStore
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dbPalette) private var palette

    @State private var selectedPairId: UUID?
    @State private var draftText: String = ""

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

    private var byteCount: Int {
        draftText.utf8.count
    }

    var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            headerView

            if !wifiManager.isEnabled {
                noticeBanner(
                    icon: "wifi.slash",
                    title: "Wi-Fi Is Disabled",
                    subtitle: "Enable Wi-Fi Pairing & Transfers in Settings to use Text Bridge.",
                    color: palette.warning
                )
            } else if wifiManager.trustedDevices.isEmpty {
                noticeBanner(
                    icon: "iphone.slash",
                    title: "No Paired Phone",
                    subtitle: "Pair an Android phone over Wi-Fi first to share text wirelessly.",
                    color: palette.secondaryText
                )
            } else if let device = activeDevice {
                deviceSelectorBar(for: device)
                composerSection(for: device)
                messagesSection(for: device)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 560, height: 560)
        .background(palette.background)
        .onAppear {
            selectedPairId = viewModel.activeWiFiTargetPairID ?? wifiManager.preferredReachablePeer()?.pairId ?? wifiManager.trustedDevices.first?.pairId
        }
    }

    private var headerView: some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text("Text Bridge")
                    .font(.title3.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text("In-memory only (max 20 items) • Pinned Wi-Fi delivery")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            Button("Done") { dismiss() }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)
        }
    }

    @ViewBuilder
    private func deviceSelectorBar(for device: TrustedDeviceSummary) -> some View {
        let connected = wifiManager.isPeerRecentlyReachable(device.pairId)
        HStack(spacing: DroidBridgeSpacing.sm) {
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
                .frame(maxWidth: 260)
            } else {
                Text(device.name)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(palette.primaryText)
            }
            HStack(spacing: 5) {
                Circle()
                    .fill(connected ? palette.success : palette.tertiaryText)
                    .frame(width: 7, height: 7)
                Text(connected ? "Connected" : "Disconnected")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
        }
    }

    @ViewBuilder
    private func composerSection(for device: TrustedDeviceSummary) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            TextEditor(text: $draftText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(6)
                .frame(height: 110)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.surface)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .stroke(palette.border, lineWidth: 1)
                )

            HStack(spacing: DroidBridgeSpacing.xs) {
                Text("\(byteCount) / \(TextBridgeStore.maxUTF8Bytes) bytes")
                    .font(.caption2)
                    .foregroundStyle(byteCount > TextBridgeStore.maxUTF8Bytes ? palette.error : palette.tertiaryText)

                Spacer()

                Button("Paste") {
                    if let pasted = store.pasteFromClipboard() {
                        draftText = pasted
                        store.lastErrorMessage = nil
                    }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

                Button("Send Text") {
                    if wifiManager.sendTextMessage(draftText, to: device.pairId) {
                        draftText = ""
                    }
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
            }

            if let err = store.lastErrorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.error)
            }
        }
    }

    @ViewBuilder
    private func messagesSection(for device: TrustedDeviceSummary) -> some View {
        let items = store.messages(for: device.pairId)
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            HStack {
                Text("Recent Messages (\(items.count))")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)
                Spacer()
                if !items.isEmpty {
                    Button("Clear All") {
                        store.clearMessages(for: device.pairId)
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }
            }

            if items.isEmpty {
                noticeBanner(
                    icon: "text.bubble",
                    title: "No Text Messages Yet",
                    subtitle: "Messages stay in memory only and are never written to disk or auto-copied.",
                    color: palette.tertiaryText
                )
            } else {
                ScrollView {
                    VStack(spacing: DroidBridgeSpacing.xs) {
                        ForEach(items) { msg in
                            messageRow(msg)
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private func messageRow(_ msg: TextBridgeMessage) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Text(msg.direction == .incoming ? msg.senderName : "Sent to Phone")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text("•")
                    .font(.caption2)
                    .foregroundStyle(palette.tertiaryText)
                Text(msg.timestamp.formatted(date: .omitted, time: .shortened))
                    .font(.caption2)
                    .foregroundStyle(palette.secondaryText)
                Spacer()
                Text(msg.deliveryState.label)
                    .font(.caption2)
                    .foregroundStyle(stateColor(msg.deliveryState))
                Button("Copy") {
                    store.copyToClipboard(msg.text)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                Button {
                    store.deleteMessage(id: msg.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .accessibilityLabel("Delete message")
            }

            Text(msg.text)
                .font(.callout)
                .foregroundStyle(palette.primaryText)
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(DroidBridgeSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.surface)
        )
    }

    private func stateColor(_ state: TextBridgeDeliveryState) -> Color {
        switch state {
        case .sending: return palette.secondaryText
        case .delivered: return palette.success
        case .failed: return palette.warning
        }
    }

    @ViewBuilder
    private func noticeBanner(icon: String, title: String, subtitle: String, color: Color) -> some View {
        HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
            Image(systemName: icon)
                .font(.title3)
                .foregroundStyle(color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                Text(subtitle)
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
}
