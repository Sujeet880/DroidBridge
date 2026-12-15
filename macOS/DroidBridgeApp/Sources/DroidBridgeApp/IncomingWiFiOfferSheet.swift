import AppKit
import DroidBridgeWiFi
import SwiftUI

public struct IncomingWiFiOfferSheet: View {
    public let offer: IncomingWiFiTransferOffer
    public let initialDestination: URL
    public let onResolve: (_ accept: Bool, _ destinationDirectory: URL?) -> Result<WiFiTransferState, NSError>

    @Environment(\.dbPalette) private var palette
    @Environment(\.dismiss) private var dismiss
    @State private var destinationURL: URL
    @State private var isFileListExpanded = false
    @State private var inlineError: String?

    public init(
        offer: IncomingWiFiTransferOffer,
        initialDestination: URL,
        onResolve: @escaping (_ accept: Bool, _ destinationDirectory: URL?) -> Result<WiFiTransferState, NSError>
    ) {
        self.offer = offer
        self.initialDestination = initialDestination
        self.onResolve = onResolve
        self._destinationURL = State(initialValue: initialDestination)
    }

    private var fileCount: Int {
        offer.manifest.files.count
    }

    private var primaryFileName: String {
        if let first = offer.manifest.files.first {
            return first.path.last ?? first.path.joined(separator: "/")
        }
        return "Files"
    }

    private var destinationDisplayName: String {
        let display = FileManager.default.displayName(atPath: destinationURL.path)
        return display.isEmpty ? destinationURL.lastPathComponent : display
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
        let countLabel = fileCount == 1 ? "1 file" : "\(fileCount) files"
        let totalSizeText = ByteCountFormatter.string(fromByteCount: offer.totalBytes, countStyle: .file)

        VStack(alignment: .leading, spacing: DroidBridgeSpacing.md) {
            HStack(alignment: .center, spacing: DroidBridgeSpacing.sm) {
                Image(systemName: "arrow.down.circle.fill")
                    .font(.system(size: 26, weight: .semibold))
                    .foregroundStyle(palette.primaryAccent)

                VStack(alignment: .leading, spacing: 2) {
                    Text(fileCount == 1 ? "Incoming File" : "Incoming Files")
                        .font(.title3.weight(.semibold))
                        .foregroundStyle(palette.primaryText)
                    Text("From \(offer.phoneName)")
                        .font(.callout)
                        .foregroundStyle(palette.secondaryText)
                        .lineLimit(1)
                }
                Spacer()
            }

            VStack(alignment: .leading, spacing: DroidBridgeSpacing.xs) {
                HStack(spacing: DroidBridgeSpacing.xs) {
                    Image(systemName: fileCount > 1 ? "doc.on.doc" : "doc")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(palette.primaryAccent)
                        .frame(width: 22)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(fileCount == 1 ? primaryFileName : "\(primaryFileName) and \(fileCount - 1) more")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(palette.primaryText)
                            .lineLimit(1)
                            .truncationMode(.middle)
                        Text("\(countLabel) • \(totalSizeText)")
                            .font(.caption)
                            .foregroundStyle(palette.secondaryText)
                            .monospacedDigit()
                    }
                    Spacer()
                }

                if fileCount > 1 {
                    Divider()
                        .overlay(palette.border)

                    Button {
                        withAnimation(.easeInOut(duration: 0.16)) {
                            isFileListExpanded.toggle()
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: isFileListExpanded ? "chevron.down" : "chevron.right")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(palette.secondaryText)
                                .frame(width: 10)
                            Text(isFileListExpanded ? "Hide file list" : "Show all \(fileCount) files")
                                .font(.caption.weight(.medium))
                                .foregroundStyle(palette.secondaryText)
                            Spacer()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(isFileListExpanded ? "Hide file list" : "Show all \(fileCount) files")

                    if isFileListExpanded {
                        ScrollView {
                            VStack(alignment: .leading, spacing: 5) {
                                ForEach(Array(offer.manifest.files.enumerated()), id: \.offset) { _, file in
                                    HStack(spacing: DroidBridgeSpacing.xs) {
                                        Image(systemName: "doc")
                                            .font(.caption2)
                                            .foregroundStyle(palette.tertiaryText)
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
                            }
                            .padding(.top, 2)
                        }
                        .frame(maxHeight: 150)
                    }
                }
            }
            .padding(DroidBridgeSpacing.sm)
            .background(
                RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                    .fill(palette.surface)
                    .overlay(
                        RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                            .stroke(palette.border, lineWidth: 1)
                    )
            )

            VStack(alignment: .leading, spacing: 6) {
                Text("Save to")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(palette.secondaryText)

                HStack(spacing: DroidBridgeSpacing.xs) {
                    Image(systemName: "folder.fill")
                        .foregroundStyle(palette.primaryAccent)
                    Text(destinationDisplayName)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(palette.primaryText)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Spacer()
                    Button("Change") {
                        pickDestinationFolder()
                    }
                    .buttonStyle(DroidBridgeSecondaryButtonStyle())
                    .accessibilityLabel("Change save folder")
                }
                .padding(.horizontal, DroidBridgeSpacing.sm)
                .padding(.vertical, DroidBridgeSpacing.xs)
                .help(destinationURL.path)
                .background(
                    RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                        .fill(palette.surface)
                        .overlay(
                            RoundedRectangle(cornerRadius: DroidBridgeRadius.control, style: .continuous)
                                .stroke(palette.border, lineWidth: 1)
                        )
                )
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
                    _ = onResolve(false, nil)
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
                    let result = onResolve(true, destinationURL)
                    switch result {
                    case .success:
                        dismiss()
                    case .failure(let error):
                        inlineError = error.localizedDescription
                    }
                }
                .buttonStyle(DroidBridgePrimaryButtonStyle())
                .disabled(hasInsufficientSpace)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(DroidBridgeSpacing.lg)
        .frame(width: 420)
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
