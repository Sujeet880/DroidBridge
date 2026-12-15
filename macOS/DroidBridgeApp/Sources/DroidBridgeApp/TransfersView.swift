import AppKit
import DroidBridgeTransfer
import DroidBridgeWiFi
import SwiftUI

public struct TransfersPanelSheet: View {
    @ObservedObject var viewModel: AppViewModel
    @ObservedObject private var queue: TransferQueueCoordinator
    @ObservedObject private var wifiManager: WiFiManager
    @Environment(\.dismiss) private var dismiss
    @Environment(\.dbPalette) private var palette

    private let embedded: Bool

    public init(viewModel: AppViewModel, embedded: Bool = false) {
        self.viewModel = viewModel
        self.embedded = embedded
        self._queue = ObservedObject(wrappedValue: viewModel.transferQueue)
        self._wifiManager = ObservedObject(wrappedValue: viewModel.wifiManager)
    }

    public var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: DroidBridgeSpacing.sm) {
                Image(systemName: "arrow.up.arrow.down.circle.fill")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(palette.primaryAccent)
                Text("Transfers")
                    .font(.headline)
                    .foregroundStyle(palette.primaryText)

                if let summary = queue.batchSummary {
                    Text("\(summary.completedCount + 1) of \(summary.totalItemCount)")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(palette.primaryAccent)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                .fill(palette.selectedSurface)
                        )
                }

                Spacer()

                if queue.isTransferringOrQueued {
                    Button("Cancel All", role: .destructive) {
                        viewModel.cancelAllTransfers()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }

                if !queue.history.isEmpty {
                    Button("Clear History") {
                        queue.clearHistory()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }

                if !embedded {
                    Button("Done") {
                        dismiss()
                    }
                    .buttonStyle(DroidBridgePrimaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
                }
            }
            .padding(.horizontal, DroidBridgeSpacing.md)
            .padding(.vertical, DroidBridgeSpacing.sm)
            .background(palette.navigationSurface)

            Rectangle()
                .fill(palette.border)
                .frame(height: 1)

            if queue.activeItem == nil && queue.pendingItems.isEmpty && wifiManager.activeWiFiTransfers.isEmpty && queue.history.isEmpty {
                VStack(spacing: DroidBridgeSpacing.sm) {
                    Image(systemName: "tray")
                        .font(.system(size: 28))
                        .foregroundStyle(palette.tertiaryText)
                    Text("No Transfers Yet")
                        .font(.headline)
                        .foregroundStyle(palette.primaryText)
                    Text("Active, queued, and recent USB and Wi-Fi transfers will appear here.")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(palette.surface)
            } else {
                ScrollView {
                    VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
                        if queue.activeItem != nil || !wifiManager.activeWiFiTransfers.isEmpty {
                            sectionHeader("Active")
                            if let active = queue.activeItem {
                                activeTransferRow(active, summary: queue.batchSummary)
                            }
                            ForEach(wifiManager.activeWiFiTransfers) { wifiItem in
                                activeWiFiTransferRow(wifiItem)
                            }
                        }

                        if !queue.pendingItems.isEmpty {
                            sectionHeader("Queued (\(queue.pendingItems.count))")
                            VStack(spacing: 4) {
                                ForEach(queue.pendingItems) { item in
                                    pendingItemRow(item)
                                }
                            }
                        }

                        if !queue.history.isEmpty {
                            sectionHeader("Recent History")
                            VStack(spacing: 4) {
                                ForEach(queue.history) { entry in
                                    historyEntryRow(entry)
                                }
                            }
                        }
                    }
                    .padding(DroidBridgeSpacing.md)
                }
                .background(palette.surface)
            }
        }
        .frame(width: 620, height: 460)
        .background(palette.background)
    }

    private func sectionHeader(_ title: String) -> some View {
        Text(title.uppercased())
            .font(.caption2.weight(.semibold))
            .foregroundStyle(palette.secondaryText)
    }

    private func activeTransferRow(_ item: TransferQueueItem, summary: BatchTransferSummary?) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            HStack(spacing: DroidBridgeSpacing.xs) {
                Image(systemName: item.direction == .macToAndroid ? "arrow.up.doc" : "arrow.down.doc")
                    .foregroundStyle(palette.primaryAccent)
                Text("\(item.direction.rawValue): \(item.displayName)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(statusBadgeTitle(for: item.status))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(item.status == .cancelling || item.status == .waitingForConflictResolution ? palette.warning : palette.primaryAccent)

                Button("Cancel") {
                    viewModel.cancelActiveTransfer()
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .disabled(item.status == .cancelling)
            }

            DroidBridgeLinearProgressView(fractionCompleted: item.fractionCompleted)

            if item.status == .waitingForConflictResolution {
                Text("Waiting for your choice before starting")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            } else {
                HStack {
                    let doneStr = ByteCountFormatter.string(fromByteCount: Int64(clamping: item.bytesTransferred), countStyle: .file)
                    let totStr = ByteCountFormatter.string(fromByteCount: Int64(clamping: item.bytesTotal), countStyle: .file)
                    Text("\(doneStr) / \(totStr)")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                    if item.mebibytesPerSecond > 0.01 {
                        Text(String(format: "• %.2f MiB/s", item.mebibytesPerSecond))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    if let eta = summary?.estimatedSecondsRemaining ?? item.estimatedSecondsRemaining, eta >= 1 {
                        Text("• \(formatETA(eta)) left")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    Spacer()
                    if let summary, summary.totalItemCount > 1 {
                        Text("Batch: \(Int(summary.fractionCompleted * 100))%")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                }
            }
        }
        .padding(DroidBridgeSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .fill(palette.elevatedSurface)
        )
        .overlay(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.panel, style: .continuous)
                .stroke(palette.border, lineWidth: 1)
        )
    }

    private func pendingItemRow(_ item: TransferQueueItem) -> some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            Image(systemName: item.isDirectory ? "folder" : "doc")
                .foregroundStyle(palette.secondaryText)
                .frame(width: 18)
            VStack(alignment: .leading, spacing: 1) {
                Text(item.displayName)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                Text("\(item.direction.rawValue) • Waiting")
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
            }
            Spacer()
            if item.bytesTotal > 0 {
                Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: item.bytesTotal), countStyle: .file))
                    .font(.caption)
                    .foregroundStyle(palette.secondaryText)
                    .monospacedDigit()
            }
            Button {
                queue.cancelPendingItem(id: item.id)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help("Remove from queue")
            .accessibilityLabel("Cancel queued \(item.displayName)")
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.elevatedSurface.opacity(0.6))
        )
    }

    private func historyEntryRow(_ entry: TransferHistoryEntry) -> some View {
        HStack(spacing: DroidBridgeSpacing.xs) {
            outcomeIcon(entry.outcome)
                .frame(width: 18)

            VStack(alignment: .leading, spacing: 1) {
                Text(entry.fileName)
                    .font(.callout)
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)

                HStack(spacing: 4) {
                    Text(entry.directionLabel)
                    Text("•")
                    Text(entry.deviceName)
                    Text("•")
                    Text(entry.timestamp.formatted(date: .omitted, time: .shortened))
                }
                .font(.caption)
                .foregroundStyle(palette.secondaryText)

                if case .failed(let msg) = entry.outcome {
                    Text(msg)
                        .font(.caption)
                        .foregroundStyle(palette.error)
                        .lineLimit(2)
                } else if entry.outcome == .skipped {
                    Text("Skipped (kept existing item)")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                }
            }

            Spacer()

            Text(ByteCountFormatter.string(fromByteCount: Int64(clamping: entry.byteCount), countStyle: .file))
                .font(.caption)
                .foregroundStyle(palette.secondaryText)
                .monospacedDigit()

            if queue.canRetry(
                historyEntryID: entry.id,
                activeDeviceID: viewModel.activeDeviceID,
                isSessionReady: viewModel.connectionStatus.isReady
            ) {
                Button("Retry") {
                    Task { await viewModel.retryHistoryEntry(entry) }
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
            }

            if queue.canRevealInFinder(entry: entry) {
                Button {
                    queue.revealInFinder(entry: entry)
                } label: {
                    Image(systemName: "magnifyingglass.circle")
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .help("Show in Finder")
                .accessibilityLabel("Show \(entry.fileName) in Finder")
            }

            Button {
                queue.removeHistoryEntry(id: entry.id)
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(DroidBridgeSecondaryButtonStyle())
            .help("Remove from history")
            .accessibilityLabel("Remove \(entry.fileName) from history")
        }
        .padding(.horizontal, DroidBridgeSpacing.sm)
        .padding(.vertical, 6)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.elevatedSurface.opacity(0.6))
        )
    }

    private func activeWiFiTransferRow(_ item: WiFiTransferPresentation) -> some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
            HStack(spacing: DroidBridgeSpacing.xs) {
                Image(systemName: item.direction == .macToPhone ? "arrow.up.circle" : "arrow.down.circle")
                    .foregroundStyle(palette.primaryAccent)
                let dirLabel = item.direction == .macToPhone ? "Mac → \(item.peerName) (Wi-Fi)" : "\(item.peerName) → Mac (Wi-Fi)"
                Text("\(dirLabel): \(item.currentFileName)")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(palette.primaryText)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer()
                Text(wifiStateLabel(item.state))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(item.state == .pending ? palette.warning : palette.primaryAccent)

                Button("Cancel") {
                    wifiManager.cancelWiFiTransfer(transferId: item.transferId)
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
            }

            if item.state == .pending {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    ProgressView()
                        .controlSize(.small)
                    Text("Waiting for \(item.peerName) to respond")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                    Spacer()
                    Text(ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file))
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
            } else {
                DroidBridgeLinearProgressView(fractionCompleted: item.fractionCompleted)

                HStack {
                    let doneStr = ByteCountFormatter.string(fromByteCount: item.bytesTransferred, countStyle: .file)
                    let totStr = ByteCountFormatter.string(fromByteCount: item.totalBytes, countStyle: .file)
                    Text("\(doneStr) / \(totStr)")
                        .font(.caption)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                    if item.totalFileCount > 1 {
                        Text("• \(item.completedFileCount)/\(item.totalFileCount) files")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    if item.mebibytesPerSecond > 0.01 {
                        Text(String(format: "• %.2f MiB/s", item.mebibytesPerSecond))
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    if let eta = item.estimatedSecondsRemaining, eta >= 1 {
                        Text("• \(formatETA(eta)) left")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    Spacer()
                }
            }
        }
        .padding(DroidBridgeSpacing.sm)
        .background(
            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                .fill(palette.elevatedSurface)
        )
    }

    private func wifiStateLabel(_ state: WiFiTransferState) -> String {
        switch state {
        case .pending:
            return "Waiting on Phone"
        case .accepted:
            return "Accepted"
        case .transferring:
            return "Transferring"
        default:
            return state.rawValue.capitalized
        }
    }

    private func statusBadgeTitle(for status: TransferItemStatus) -> String {
        switch status {
        case .cancelling: return "Cancelling…"
        case .waitingForConflictResolution: return "Waiting for your choice"
        default: return "Transferring"
        }
    }

    @ViewBuilder
    private func outcomeIcon(_ outcome: TransferHistoryOutcome) -> some View {
        switch outcome {
        case .completed:
            Image(systemName: "checkmark.circle.fill")
                .foregroundStyle(palette.success)
        case .skipped:
            Image(systemName: "arrow.uturn.forward.circle")
                .foregroundStyle(palette.secondaryText)
        case .failed:
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(palette.error)
        case .cancelled:
            Image(systemName: "minus.circle")
                .foregroundStyle(palette.secondaryText)
        }
    }

    private func formatETA(_ seconds: TimeInterval) -> String {
        let total = max(1, Int(seconds.rounded()))
        if total < 60 { return "\(total)s" }
        let mins = total / 60
        let secs = total % 60
        return secs == 0 ? "\(mins)m" : "\(mins)m \(secs)s"
    }
}
