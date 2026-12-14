import AppKit
import DroidBridgeTransfer
import Foundation
import UniformTypeIdentifiers

public enum ClipboardContent: Equatable, Sendable {
    case empty
    case local(urls: [URL])
    case remote(payload: RemoteDragBatchPayload)
    case staleRemote
}

@MainActor
public final class AppClipboardManager {
    private static let remotePasteboardType = NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)

    private let pasteboard: NSPasteboard
    private let fileManager: FileManager

    public init(pasteboard: NSPasteboard = .general, fileManager: FileManager = .default) {
        self.pasteboard = pasteboard
        self.fileManager = fileManager
    }

    public func copyLocalURLs(_ rawURLs: [URL]) {
        let accessible = DragDropValidator.extractAccessibleLocalURLs(from: rawURLs, fileManager: fileManager)
        guard !accessible.isEmpty else { return }
        pasteboard.clearContents()
        pasteboard.writeObjects(accessible.map { $0 as NSURL })
    }

    public func copyRemotePayload(_ payload: RemoteDragBatchPayload) {
        guard let data = try? JSONEncoder().encode(payload) else { return }
        pasteboard.clearContents()
        let item = NSPasteboardItem()
        item.setData(data, forType: Self.remotePasteboardType)
        pasteboard.writeObjects([item])
    }

    public func invalidateRemoteClipboardIfPresent() {
        let types = pasteboard.types ?? []
        if types.contains(Self.remotePasteboardType) && !types.contains(.fileURL) {
            pasteboard.clearContents()
        }
    }

    public func hasAnyPasteableContent(
        activeSessionToken: UUID?,
        activeDeviceID: DeviceID?,
        isSessionReady: Bool
    ) -> Bool {
        switch currentContent(
            activeSessionToken: activeSessionToken,
            activeDeviceID: activeDeviceID,
            isSessionReady: isSessionReady
        ) {
        case .local, .remote:
            return true
        case .empty, .staleRemote:
            return false
        }
    }

    public func currentContent(
        activeSessionToken: UUID?,
        activeDeviceID: DeviceID?,
        isSessionReady: Bool
    ) -> ClipboardContent {
        if let remoteData = pasteboard.data(forType: Self.remotePasteboardType),
           let payload = try? JSONDecoder().decode(RemoteDragBatchPayload.self, from: remoteData) {
            if DragDropValidator.validateRemotePayload(
                payload,
                activeSessionToken: activeSessionToken,
                activeDeviceID: activeDeviceID,
                isSessionReady: isSessionReady
            ) {
                return .remote(payload: payload)
            }
            return .staleRemote
        }

        let options: [NSPasteboard.ReadingOptionKey: Any] = [
            .urlReadingFileURLsOnly: true
        ]
        if let nsURLs = pasteboard.readObjects(forClasses: [NSURL.self], options: options) as? [NSURL] {
            let urls = DragDropValidator.extractAccessibleLocalURLs(
                from: nsURLs.map { $0 as URL },
                fileManager: fileManager
            )
            if !urls.isEmpty {
                return .local(urls: urls)
            }
        }

        return .empty
    }
}
