import AppKit
import DroidBridgeTransfer
import Foundation
import SwiftUI
import UniformTypeIdentifiers

public final class RemoteInternalBatchPasteboardItem: NSPasteboardItem, @unchecked Sendable {
    public let remoteItem: RemoteItem

    public init(remoteItem: RemoteItem, batchPayloadData: Data) {
        self.remoteItem = remoteItem
        super.init()
        setData(batchPayloadData, forType: NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier))
    }

    @available(*, unavailable)
    required init?(pasteboardPropertyList propertyList: Any, ofType type: NSPasteboard.PasteboardType) {
        return nil
    }
}

public final class RemoteFilePromiseProvider: NSFilePromiseProvider {
    public let remoteItem: RemoteItem
    public let batchPayloadData: Data

    public init(remoteItem: RemoteItem, batchPayloadData: Data, delegate: any NSFilePromiseProviderDelegate) {
        self.remoteItem = remoteItem
        self.batchPayloadData = batchPayloadData
        let ext = (remoteItem.name as NSString).pathExtension
        let fileType = UTType(filenameExtension: ext)?.identifier ?? UTType.data.identifier
        super.init()
        self.fileType = fileType
        self.delegate = delegate
    }

    public override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        let internalType = NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)
        if !types.contains(internalType) {
            types.insert(internalType, at: 0)
        }
        return types
    }

    public override func pasteboardPropertyList(forType type: NSPasteboard.PasteboardType) -> Any? {
        if type.rawValue == UTType.droidBridgeRemoteBatch.identifier {
            return batchPayloadData
        }
        return super.pasteboardPropertyList(forType: type)
    }
}

@MainActor
public protocol RemoteFinderPromiseDelegate: AnyObject, Sendable {
    func performFinderPromiseDownload(
        item: RemoteItem,
        to destinationURL: URL
    ) async throws -> URL
}

public final class RemoteFinderPromiseCoordinator: NSObject, NSFilePromiseProviderDelegate, NSDraggingSource, @unchecked Sendable {
    private weak var handler: (any RemoteFinderPromiseDelegate)?
    private let workQueue: OperationQueue

    @MainActor
    public init(handler: any RemoteFinderPromiseDelegate) {
        self.handler = handler
        self.workQueue = OperationQueue()
        self.workQueue.name = "com.droidbridge.macos.finder-promises"
        self.workQueue.maxConcurrentOperationCount = 1
        super.init()
    }

    public func makeDraggingItems(
        for items: [RemoteItem],
        payload: RemoteDragBatchPayload,
        originFrame: NSRect
    ) -> [NSDraggingItem] {
        guard let payloadData = try? JSONEncoder().encode(payload) else { return [] }
        // External Finder recursive-folder promises remain unsupported until GUI-verified;
        // batches containing any directory export only internal batch pasteboard data.
        let allowExternalFilePromises = !items.isEmpty && items.allSatisfy { !$0.isDirectory }
        return items.enumerated().map { idx, item in
            let writer: any NSPasteboardWriting = if allowExternalFilePromises {
                RemoteFilePromiseProvider(remoteItem: item, batchPayloadData: payloadData, delegate: self)
            } else {
                RemoteInternalBatchPasteboardItem(remoteItem: item, batchPayloadData: payloadData)
            }
            let dragItem = NSDraggingItem(pasteboardWriter: writer)
            let icon = item.isDirectory
                ? NSWorkspace.shared.icon(for: .folder)
                : NSWorkspace.shared.icon(for: UTType(filenameExtension: (item.name as NSString).pathExtension) ?? .data)
            icon.size = NSSize(width: 40, height: 40)
            let frame = NSRect(
                x: originFrame.origin.x + CGFloat(idx * 4),
                y: originFrame.origin.y + CGFloat(idx * 4),
                width: 40,
                height: 40
            )
            dragItem.setDraggingFrame(frame, contents: icon)
            return dragItem
        }
    }

    public func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        fileNameForType fileType: String
    ) -> String {
        guard let remoteProvider = filePromiseProvider as? RemoteFilePromiseProvider else {
            return "RemoteItem"
        }
        return remoteProvider.remoteItem.name
    }

    public func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        workQueue
    }

    public func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let remoteProvider = filePromiseProvider as? RemoteFilePromiseProvider else {
            completionHandler(TransferError.invalidLocalFile("Missing remote item reference"))
            return
        }
        let item = remoteProvider.remoteItem
        nonisolated(unsafe) let finish = completionHandler
        Task { @MainActor [weak self] in
            do {
                guard let handler = self?.handler else {
                    throw TransferError.sessionClosed
                }
                _ = try await handler.performFinderPromiseDownload(item: item, to: url)
                finish(nil)
            } catch {
                finish(error)
            }
        }
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }
}

public struct RemotePromiseInteractionOverlay: NSViewRepresentable {
    public let item: RemoteItem
    public let isDragEnabled: Bool
    public let onSingleClick: @MainActor (Bool, Bool) -> Void
    public let onDoubleClick: @MainActor () -> Void
    public let onStartDrag: @MainActor (NSView, NSEvent) -> Void

    public func makeNSView(context: Context) -> OverlayNSView {
        let view = OverlayNSView()
        view.configure(
            item: item,
            isDragEnabled: isDragEnabled,
            onSingleClick: onSingleClick,
            onDoubleClick: onDoubleClick,
            onStartDrag: onStartDrag
        )
        return view
    }

    public func updateNSView(_ nsView: OverlayNSView, context: Context) {
        nsView.configure(
            item: item,
            isDragEnabled: isDragEnabled,
            onSingleClick: onSingleClick,
            onDoubleClick: onDoubleClick,
            onStartDrag: onStartDrag
        )
    }

    public final class OverlayNSView: NSView {
        private var item: RemoteItem?
        private var isDragEnabled = false
        private var onSingleClick: (@MainActor (Bool, Bool) -> Void)?
        private var onDoubleClick: (@MainActor () -> Void)?
        private var onStartDrag: (@MainActor (NSView, NSEvent) -> Void)?
        private var mouseDownEvent: NSEvent?
        private var mouseDownPoint: NSPoint = .zero
        private var didStartDrag = false

        func configure(
            item: RemoteItem,
            isDragEnabled: Bool,
            onSingleClick: @escaping @MainActor (Bool, Bool) -> Void,
            onDoubleClick: @escaping @MainActor () -> Void,
            onStartDrag: @escaping @MainActor (NSView, NSEvent) -> Void
        ) {
            self.item = item
            self.isDragEnabled = isDragEnabled
            self.onSingleClick = onSingleClick
            self.onDoubleClick = onDoubleClick
            self.onStartDrag = onStartDrag
        }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            let app: NSApplication? = NSApp
            guard bounds.contains(point), let event = app?.currentEvent else {
                return nil
            }
            switch event.type {
            case .leftMouseDown, .leftMouseDragged, .leftMouseUp:
                return self
            default:
                return nil
            }
        }

        public override func mouseDown(with event: NSEvent) {
            mouseDownEvent = event
            mouseDownPoint = convert(event.locationInWindow, from: nil)
            didStartDrag = false
        }

        public override func mouseDragged(with event: NSEvent) {
            guard isDragEnabled, !didStartDrag, let downEvent = mouseDownEvent else { return }
            let currentPoint = convert(event.locationInWindow, from: nil)
            let dx = currentPoint.x - mouseDownPoint.x
            let dy = currentPoint.y - mouseDownPoint.y
            if hypot(dx, dy) >= 5 {
                didStartDrag = true
                onStartDrag?(self, downEvent)
            }
        }

        public override func mouseUp(with event: NSEvent) {
            defer {
                mouseDownEvent = nil
                didStartDrag = false
            }
            guard !didStartDrag else { return }
            if event.clickCount >= 2 {
                onDoubleClick?()
            } else {
                let flags = event.modifierFlags
                onSingleClick?(flags.contains(.command), flags.contains(.shift))
            }
        }
    }
}
