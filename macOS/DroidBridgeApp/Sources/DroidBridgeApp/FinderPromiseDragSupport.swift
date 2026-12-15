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

public final class RemoteFilePromiseProvider: NSFilePromiseProvider, @unchecked Sendable {
    public private(set) var remoteItem: RemoteItem?
    public private(set) var batchPayloadData: Data = Data()

    public override init() {
        super.init()
    }

    public convenience init(
        remoteItem: RemoteItem,
        batchPayloadData: Data,
        delegate: any NSFilePromiseProviderDelegate
    ) {
        let ext = (remoteItem.name as NSString).pathExtension
        let resolvedType = UTType(filenameExtension: ext)
        let fileType: String
        if let resolvedType, !resolvedType.isDynamic {
            fileType = resolvedType.identifier
        } else {
            fileType = UTType.data.identifier
        }
        self.init(fileType: fileType, delegate: delegate)
        self.remoteItem = remoteItem
        self.batchPayloadData = batchPayloadData
    }

    public override func writableTypes(for pasteboard: NSPasteboard) -> [NSPasteboard.PasteboardType] {
        var types = super.writableTypes(for: pasteboard)
        let internalType = NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)
        if !types.contains(internalType) {
            types.insert(internalType, at: 0)
        }
        return types
    }

    public override func writingOptions(
        forType type: NSPasteboard.PasteboardType,
        pasteboard: NSPasteboard
    ) -> NSPasteboard.WritingOptions {
        if type.rawValue == UTType.droidBridgeRemoteBatch.identifier {
            return []
        }
        return super.writingOptions(forType: type, pasteboard: pasteboard)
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
    private struct WeakFolderMarker {
        let url: URL
        weak var view: NSView?
    }

    private weak var handler: (any RemoteFinderPromiseDelegate)?
    private let workQueue: OperationQueue
    private var folderMarkers: [ObjectIdentifier: WeakFolderMarker] = [:]

    @MainActor
    public private(set) var isDraggingRemoteItems: Bool = false
    @MainActor
    public private(set) var activeDragPayload: RemoteDragBatchPayload?

    @MainActor
    public init(handler: any RemoteFinderPromiseDelegate) {
        self.handler = handler
        self.workQueue = OperationQueue()
        self.workQueue.name = "com.droidbridge.macos.finder-promises"
        self.workQueue.maxConcurrentOperationCount = 1
        super.init()
    }

    @MainActor
    public func registerFolderMarker(view: NSView, url: URL) {
        let id = ObjectIdentifier(view)
        folderMarkers[id] = WeakFolderMarker(url: url, view: view)
    }

    @MainActor
    public func unregisterFolderMarker(view: NSView) {
        folderMarkers.removeValue(forKey: ObjectIdentifier(view))
    }

    @MainActor
    public func folderURL(atWindowPoint windowPoint: NSPoint, in targetWindow: NSWindow?) -> URL? {
        guard let targetWindow else { return nil }
        folderMarkers = folderMarkers.filter { $0.value.view != nil }
        for marker in folderMarkers.values {
            guard let view = marker.view,
                  view.window === targetWindow,
                  !view.isHiddenOrHasHiddenAncestor else {
                continue
            }
            let localPt = view.convert(windowPoint, from: nil)
            if !view.visibleRect.isEmpty && view.bounds.contains(localPt) && view.visibleRect.contains(localPt) {
                return marker.url
            }
        }
        return nil
    }

    @MainActor
    public func beginDragTracking(payload: RemoteDragBatchPayload) {
        activeDragPayload = payload
        isDraggingRemoteItems = true
    }

    @MainActor
    public func endDragTracking() {
        isDraggingRemoteItems = false
        activeDragPayload = nil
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

    public static func decodeRemotePayload(from pasteboard: NSPasteboard) -> RemoteDragBatchPayload? {
        let type = NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)
        if let items = pasteboard.pasteboardItems {
            for item in items {
                if let data = item.data(forType: type),
                   let parsed = try? JSONDecoder().decode(RemoteDragBatchPayload.self, from: data) {
                    return parsed
                }
            }
        }
        if let data = pasteboard.data(forType: type),
           let parsed = try? JSONDecoder().decode(RemoteDragBatchPayload.self, from: data) {
            return parsed
        }
        return nil
    }

    public func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        fileNameForType fileType: String
    ) -> String {
        guard let remoteProvider = filePromiseProvider as? RemoteFilePromiseProvider,
              let remoteItem = remoteProvider.remoteItem else {
            return "RemoteItem"
        }
        return remoteItem.name
    }

    public func operationQueue(for filePromiseProvider: NSFilePromiseProvider) -> OperationQueue {
        workQueue
    }

    public func filePromiseProvider(
        _ filePromiseProvider: NSFilePromiseProvider,
        writePromiseTo url: URL,
        completionHandler: @escaping (Error?) -> Void
    ) {
        guard let remoteProvider = filePromiseProvider as? RemoteFilePromiseProvider,
              let item = remoteProvider.remoteItem else {
            completionHandler(TransferError.invalidLocalFile("Missing remote item reference"))
            return
        }
        let semaphore = DispatchSemaphore(value: 0)
        nonisolated(unsafe) let finish = completionHandler
        Task { @MainActor [weak self] in
            defer { semaphore.signal() }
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
        // Keep background OperationQueue serialized across multi-file Finder drops.
        semaphore.wait()
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        sourceOperationMaskFor context: NSDraggingContext
    ) -> NSDragOperation {
        .copy
    }

    public func draggingSession(_ session: NSDraggingSession, willBeginAt screenPoint: NSPoint) {
        Task { @MainActor [weak self] in
            self?.isDraggingRemoteItems = true
        }
    }

    public func draggingSession(
        _ session: NSDraggingSession,
        endedAt screenPoint: NSPoint,
        operation: NSDragOperation
    ) {
        Task { @MainActor [weak self] in
            self?.endDragTracking()
        }
    }
}

public struct RemotePromiseInteractionOverlay: NSViewRepresentable {
    public let item: RemoteItem
    public let isDragEnabled: Bool
    public let onSingleClick: @MainActor (Bool, Bool) -> Void
    public let onDoubleClick: @MainActor () -> Void
    public let onStartDrag: @MainActor (NSView, NSEvent, NSPoint) -> Void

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
        private var onStartDrag: (@MainActor (NSView, NSEvent, NSPoint) -> Void)?

        func configure(
            item: RemoteItem,
            isDragEnabled: Bool,
            onSingleClick: @escaping @MainActor (Bool, Bool) -> Void,
            onDoubleClick: @escaping @MainActor () -> Void,
            onStartDrag: @escaping @MainActor (NSView, NSEvent, NSPoint) -> Void
        ) {
            self.item = item
            self.isDragEnabled = isDragEnabled
            self.onSingleClick = onSingleClick
            self.onDoubleClick = onDoubleClick
            self.onStartDrag = onStartDrag
        }

        public override func acceptsFirstMouse(for event: NSEvent?) -> Bool {
            true
        }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            guard super.hitTest(point) != nil, let event = NSApp?.currentEvent else {
                return nil
            }
            return event.type == .leftMouseDown ? self : nil
        }

        public override func mouseDown(with downEvent: NSEvent) {
            if let win = window, win.firstResponder is NSText {
                win.makeFirstResponder(nil)
            }
            let downPoint = convert(downEvent.locationInWindow, from: nil)
            guard let window else {
                if downEvent.clickCount >= 2 {
                    onDoubleClick?()
                } else {
                    let flags = downEvent.modifierFlags
                    onSingleClick?(flags.contains(.command), flags.contains(.shift))
                }
                return
            }

            var startedDrag = false
            window.trackEvents(
                matching: [.leftMouseDragged, .leftMouseUp],
                timeout: NSEvent.foreverDuration,
                mode: .eventTracking
            ) { [weak self] trackedEvent, stop in
                guard let self, let trackedEvent else {
                    stop.pointee = true
                    return
                }
                switch trackedEvent.type {
                case .leftMouseDragged:
                    guard self.isDragEnabled, !startedDrag else { return }
                    let currentPoint = self.convert(trackedEvent.locationInWindow, from: nil)
                    if hypot(currentPoint.x - downPoint.x, currentPoint.y - downPoint.y) >= 4 {
                        startedDrag = true
                        stop.pointee = true
                        self.onStartDrag?(self, downEvent, downPoint)
                    }
                case .leftMouseUp:
                    stop.pointee = true
                    guard !startedDrag else { return }
                    if downEvent.clickCount >= 2 || trackedEvent.clickCount >= 2 {
                        self.onDoubleClick?()
                    } else {
                        let flags = trackedEvent.modifierFlags
                        self.onSingleClick?(flags.contains(.command), flags.contains(.shift))
                    }
                default:
                    break
                }
            }
        }
    }
}

public struct LocalFolderDropMarkerOverlay: NSViewRepresentable {
    public let coordinator: RemoteFinderPromiseCoordinator
    public let folderURL: URL

    public func makeNSView(context: Context) -> FolderMarkerNSView {
        let view = FolderMarkerNSView()
        view.coordinator = coordinator
        view.folderURL = folderURL
        coordinator.registerFolderMarker(view: view, url: folderURL)
        return view
    }

    public func updateNSView(_ nsView: FolderMarkerNSView, context: Context) {
        nsView.coordinator = coordinator
        nsView.folderURL = folderURL
        coordinator.registerFolderMarker(view: nsView, url: folderURL)
    }

    public static func dismantleNSView(_ nsView: FolderMarkerNSView, coordinator: ()) {
        nsView.coordinator?.unregisterFolderMarker(view: nsView)
    }

    public final class FolderMarkerNSView: NSView {
        weak var coordinator: RemoteFinderPromiseCoordinator?
        var folderURL: URL?

        public override func hitTest(_ point: NSPoint) -> NSView? {
            nil
        }
    }
}

public struct LocalRemoteDropOverlay: NSViewRepresentable {
    public let coordinator: RemoteFinderPromiseCoordinator
    public let isAllowed: Bool
    public let onTargetChanged: @MainActor (Bool, URL?) -> Void
    public let onDropPayload: @MainActor (RemoteDragBatchPayload, URL?) async -> Bool

    public func makeNSView(context: Context) -> LocalDropDestinationNSView {
        let view = LocalDropDestinationNSView()
        view.configure(
            coordinator: coordinator,
            isAllowed: isAllowed,
            onTargetChanged: onTargetChanged,
            onDropPayload: onDropPayload
        )
        return view
    }

    public func updateNSView(_ nsView: LocalDropDestinationNSView, context: Context) {
        nsView.configure(
            coordinator: coordinator,
            isAllowed: isAllowed,
            onTargetChanged: onTargetChanged,
            onDropPayload: onDropPayload
        )
    }

    public final class LocalDropDestinationNSView: NSView {
        private weak var coordinator: RemoteFinderPromiseCoordinator?
        private var isAllowed = false
        private var onTargetChanged: (@MainActor (Bool, URL?) -> Void)?
        private var onDropPayload: (@MainActor (RemoteDragBatchPayload, URL?) async -> Bool)?

        public override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            registerForDraggedTypes([NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)])
        }

        required init?(coder: NSCoder) {
            super.init(coder: coder)
            registerForDraggedTypes([NSPasteboard.PasteboardType(UTType.droidBridgeRemoteBatch.identifier)])
        }

        func configure(
            coordinator: RemoteFinderPromiseCoordinator,
            isAllowed: Bool,
            onTargetChanged: @escaping @MainActor (Bool, URL?) -> Void,
            onDropPayload: @escaping @MainActor (RemoteDragBatchPayload, URL?) async -> Bool
        ) {
            self.coordinator = coordinator
            self.isAllowed = isAllowed
            self.onTargetChanged = onTargetChanged
            self.onDropPayload = onDropPayload
        }

        public override func hitTest(_ point: NSPoint) -> NSView? {
            guard isAllowed,
                  let coordinator,
                  coordinator.isDraggingRemoteItems,
                  super.hitTest(point) != nil else {
                return nil
            }
            return self
        }

        private func resolvedPayload(from draggingInfo: any NSDraggingInfo) -> RemoteDragBatchPayload? {
            if let direct = RemoteFinderPromiseCoordinator.decodeRemotePayload(from: draggingInfo.draggingPasteboard) {
                return direct
            }
            return coordinator?.activeDragPayload
        }

        public override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard isAllowed, resolvedPayload(from: sender) != nil else {
                return []
            }
            let hoveredFolder = coordinator?.folderURL(atWindowPoint: sender.draggingLocation, in: window)
            onTargetChanged?(true, hoveredFolder)
            return .copy
        }

        public override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
            guard isAllowed, resolvedPayload(from: sender) != nil else {
                onTargetChanged?(false, nil)
                return []
            }
            let hoveredFolder = coordinator?.folderURL(atWindowPoint: sender.draggingLocation, in: window)
            onTargetChanged?(true, hoveredFolder)
            return .copy
        }

        public override func draggingExited(_ sender: (any NSDraggingInfo)?) {
            onTargetChanged?(false, nil)
        }

        public override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
            let hoveredFolder = coordinator?.folderURL(atWindowPoint: sender.draggingLocation, in: window)
            onTargetChanged?(false, nil)
            guard isAllowed, let payload = resolvedPayload(from: sender) else {
                return false
            }
            coordinator?.endDragTracking()
            let dropHandler = onDropPayload
            Task { @MainActor in
                _ = await dropHandler?(payload, hoveredFolder)
            }
            return true
        }

        public override func concludeDragOperation(_ sender: (any NSDraggingInfo)?) {
            onTargetChanged?(false, nil)
            coordinator?.endDragTracking()
        }
    }
}
