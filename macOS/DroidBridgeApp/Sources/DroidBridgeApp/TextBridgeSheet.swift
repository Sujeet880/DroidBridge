import DroidBridgeWiFi
import SwiftUI

struct TextBridgeSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject var wifiManager: WiFiManager
    @ObservedObject var store: TextBridgeStore
    let embedded: Bool
    let preferredPairId: UUID?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dbPalette) private var palette

    @State private var selectedPairId: UUID?
    @State private var draftText: String = ""

    init(
        viewModel: AppViewModel,
        wifiManager: WiFiManager,
        store: TextBridgeStore,
        embedded: Bool = false,
        preferredPairId: UUID? = nil
    ) {
        self.viewModel = viewModel
        self.wifiManager = wifiManager
        self.store = store
        self.embedded = embedded
        self.preferredPairId = preferredPairId
    }

    private var activeDevice: TrustedDeviceSummary? {
        if let selectedPairId,
           let match = wifiManager.trustedDevices.first(where: { $0.pairId == selectedPairId }) {
            return match
        }
        if let preferredPairId,
           let match = wifiManager.trustedDevices.first(where: { $0.pairId == preferredPairId }) {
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
                Spacer(minLength: 0)
            } else if wifiManager.trustedDevices.isEmpty {
                noticeBanner(
                    icon: "iphone.slash",
                    title: "No Paired Phone",
                    subtitle: "Pair an Android phone over Wi-Fi first to share text wirelessly.",
                    color: palette.secondaryText
                )
                Spacer(minLength: 0)
            } else if let device = activeDevice {
                deviceSelectorBar(for: device)
                GeometryReader { geo in
                    if geo.size.width >= 720 {
                        HStack(alignment: .top, spacing: DroidBridgeSpacing.md) {
                            composerSection(for: device, minEditorHeight: 220)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            messagesSection(for: device)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    } else {
                        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                            composerSection(for: device, minEditorHeight: 130)
                            messagesSection(for: device)
                        }
                    }
                }
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(
            minWidth: embedded ? nil : 620,
            maxWidth: .infinity,
            minHeight: embedded ? nil : 540,
            maxHeight: .infinity,
            alignment: .topLeading
        )
        .background(palette.background)
        .onAppear {
            store.isWorkspaceVisible = true
            selectedPairId = preferredPairId
                ?? viewModel.activeWiFiTargetPairID
                ?? wifiManager.preferredReachablePeer()?.pairId
                ?? wifiManager.trustedDevices.first?.pairId
        }
        .onChange(of: preferredPairId) { _, next in
            if let next {
                selectedPairId = next
            }
        }
        .onDisappear {
            store.isWorkspaceVisible = false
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
            if !embedded {
                Button("Done") { dismiss() }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }
        }
    }

    @ViewBuilder
    private func deviceSelectorBar(for device: TrustedDeviceSummary) -> some View {
        let peerState = wifiManager.peerConnectionState(for: device.pairId)
        let dotColor: Color = switch peerState {
        case .connected: palette.success
        case .temporarilyUnavailable: palette.warning
        case .authRejected: palette.error
        case .notPaired, .disconnected, .unavailable: palette.tertiaryText
        }
        let statusText: String = switch peerState {
        case .connected: "Connected"
        case .temporarilyUnavailable: "Temporarily Unavailable — return to DroidBridge on your phone"
        case .authRejected: "Authentication Rejected"
        case .unavailable: "Unavailable — background receiving is off"
        case .notPaired, .disconnected: "Disconnected — open DroidBridge on your phone"
        }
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
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
            }
            HStack(spacing: 5) {
                Circle()
                    .fill(dotColor)
                    .frame(width: 7, height: 7)
                Text(statusText)
                    .font(.caption)
                    .foregroundStyle(peerState == .connected ? palette.secondaryText : palette.warning)
            }
            Spacer()
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, 6)
        .liquidGlassSurface(cornerRadius: DroidBridgeRadius.control, elevated: false)
    }

    @ViewBuilder
    private func composerSection(for device: TrustedDeviceSummary, minEditorHeight: CGFloat) -> some View {
        let isConnected = wifiManager.isPeerRecentlyReachable(device.pairId)
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            Text("Compose")
                .font(.headline)
                .foregroundStyle(palette.primaryText)

            TextEditor(text: $draftText)
                .font(.body)
                .scrollContentBackground(.hidden)
                .padding(8)
                .frame(minHeight: minEditorHeight, maxHeight: .infinity)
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
                    .monospacedDigit()

                Spacer()

                Button("Paste") {
                    if let pasted = store.pasteFromClipboard() {
                        draftText = pasted
                        store.lastErrorMessage = nil
                    }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())

                Button("Clear") {
                    draftText = ""
                    store.lastErrorMessage = nil
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(draftText.isEmpty)

                Button("Send Text") {
                    if wifiManager.sendTextMessage(draftText, to: device.pairId) {
                        draftText = ""
                    }
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(!isConnected && byteCount == 0)
            }

            if let err = store.lastErrorMessage {
                Text(err)
                    .font(.caption)
                    .foregroundStyle(palette.error)
            }
        }
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.elevatedSurface)
        )
    }

    @ViewBuilder
    private func messagesSection(for device: TrustedDeviceSummary) -> some View {
        let items = store.messages(for: device.pairId)
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            HStack {
                Text("Messages (\(items.count))")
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
                    subtitle: "Sent and received text appears here in memory only and is never saved to disk.",
                    color: palette.tertiaryText
                )
                Spacer(minLength: 0)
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
        .padding(DroidBridgeSpacing.md)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.elevatedSurface)
        )
    }

    @ViewBuilder
    private func messageRow(_ msg: TextBridgeMessage) -> some View {
        let isHighlighted = store.highlightedMessageID == msg.id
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
                .fill(isHighlighted ? palette.selectedSurface : palette.surface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .stroke(isHighlighted ? palette.primaryAccent : Color.clear, lineWidth: 1)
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
