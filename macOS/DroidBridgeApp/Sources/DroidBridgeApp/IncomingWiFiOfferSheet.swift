import AppKit
import DroidBridgeWiFi
import SwiftUI

public struct IncomingWiFiOfferSheet: View {
    public let offer: IncomingWiFiTransferOffer
    public let initialDestination: URL
    public let onResolve: (_ accept: Bool, _ destinationDirectory: URL?) -> Void

    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var destinationURL: URL
    @State private var inlineError: String?

    public init(
        offer: IncomingWiFiTransferOffer,
        initialDestination: URL,
        onResolve: @escaping (_ accept: Bool, _ destinationDirectory: URL?) -> Void
    ) {
        self.offer = offer
        self.initialDestination = initialDestination
        self.onResolve = onResolve
        self._destinationURL = State(initialValue: initialDestination)
    }

    private var availableFreeBytes: Int64? {
        guard let vals = try? destinationURL.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]),
              let cap = vals.volumeAvailableCapacityForImportantUsage else {
            return nil
        }
        return cap
    }

    private var hasInsufficientSpace: Bool {
        if let free = availableFreeBytes {
            return free < offer.totalBytes
        }
        return false
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(alignment: .top, spacing: DroidBridgeSpacing.sm) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.primaryAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text("Incoming Files from \(offer.phoneName)")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    let countLabel = offer.manifest.files.count == 1 ? "1 file" : "\(offer.manifest.files.count) files"
                    let sizeStr = ByteCountFormatter.string(fromByteCount: offer.totalBytes, countStyle: .file)
                    Text("\(countLabel) • \(sizeStr) over local Wi-Fi")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .monospacedDigit()
                }
                Spacer()
            }

            ScrollView {
                VStack(alignment: .leading, spacing: 4) {
                    ForEach(Array(offer.manifest.files.prefix(12).enumerated()), id: \.offset) { _, file in
                        HStack(spacing: DroidBridgeSpacing.xs) {
                            Image(systemName: "doc")
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                            Text(file.path.joined(separator: "/"))
                                .font(.caption)
                                .foregroundStyle(palette.primaryText)
                                .lineLimit(1)
                                .truncationMode(.middle)
                            Spacer()
                            Text(ByteCountFormatter.string(fromByteCount: file.sizeBytes, countStyle: .file))
                                .font(.caption)
                                .foregroundStyle(palette.secondaryText)
                                .monospacedDigit()
                        }
                    }
                    if offer.manifest.files.count > 12 {
                        Text("+ \(offer.manifest.files.count - 12) more file(s)")
                            .font(.caption)
                            .foregroundStyle(palette.tertiaryText)
                            .padding(.top, 2)
                    }
                }
                .padding(DroidBridgeSpacing.sm)
            }
            .frame(maxHeight: 160)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                    .fill(palette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .stroke(palette.border, lineWidth: 1)
                    )
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Save to Mac folder")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)

                HStack(spacing: DroidBridgeSpacing.xs) {
                    Image(systemName: "folder")
                        .foregroundStyle(palette.primaryAccent)
                    Text(destinationURL.lastPathComponent.isEmpty ? destinationURL.path : destinationURL.lastPathComponent)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                    Text(destinationURL.path)
                        .font(.caption)
                        .foregroundStyle(palette.tertiaryText)
                        .lineLimit(1)
                        .truncationMode(.head)
                    Spacer()
                    Button("Choose…") {
                        pickDestinationFolder()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                }
                .padding(DroidBridgeSpacing.xs)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                .stroke(palette.border, lineWidth: 1)
                        )
                )

                Text("Existing files with matching names are preserved as separate copies.")
                    .font(.caption)
                    .foregroundStyle(palette.tertiaryText)
            }

            if hasInsufficientSpace {
                Text("Not enough free storage space in the selected folder.")
                    .font(.caption)
                    .foregroundStyle(palette.error)
            } else if let inlineError {
                Text(inlineError)
                    .font(.caption)
                    .foregroundStyle(palette.error)
            }

            Divider()
                .overlay(palette.border)

            HStack {
                Button("Decline", role: .cancel) {
                    onResolve(false, nil)
                    dismiss()
                }
                .buttonStyle(DroidBridgeSecondaryButtonStyle())
                .keyboardShortcut(.cancelAction)

                Spacer()

                Button("Accept & Save") {
                    guard FileManager.default.isWritableFile(atPath: destinationURL.path) else {
                        inlineError = "Selected folder is not writable. Choose another destination."
                        return
                    }
                    onResolve(true, destinationURL)
                    dismiss()
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(hasInsufficientSpace)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 460)
        .background(palette.background)
        .tint(palette.primaryAccent)
    }

    private func pickDestinationFolder() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.directoryURL = destinationURL
        if panel.runModal() == .OK, let url = panel.url {
            destinationURL = url
            inlineError = nil
        }
    }
}
