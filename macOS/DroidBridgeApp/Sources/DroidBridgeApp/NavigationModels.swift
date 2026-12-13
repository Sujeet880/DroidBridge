import DroidBridgeTransfer
import Foundation
import SwiftUI

public enum FocusedPane: Equatable, Sendable {
    case mac
    case android
}

public struct NavigationHistory<Location: Equatable & Sendable>: Equatable, Sendable {
    public private(set) var current: Location
    public private(set) var backStack: [Location] = []
    public private(set) var forwardStack: [Location] = []

    public init(initial: Location) {
        self.current = initial
    }

    public var canGoBack: Bool { !backStack.isEmpty }
    public var canGoForward: Bool { !forwardStack.isEmpty }

    public mutating func navigate(to destination: Location) {
        guard destination != current else { return }
        backStack.append(current)
        current = destination
        forwardStack.removeAll()
    }

    @discardableResult
    public mutating func goBack() -> Location? {
        guard let previous = backStack.popLast() else { return nil }
        forwardStack.append(current)
        current = previous
        return current
    }

    @discardableResult
    public mutating func goForward() -> Location? {
        guard let next = forwardStack.popLast() else { return nil }
        backStack.append(current)
        current = next
        return current
    }

    public mutating func reset(to location: Location) {
        backStack.removeAll()
        forwardStack.removeAll()
        current = location
    }
}

public struct RemoteLocation: Equatable, Sendable {
    public let storageID: StorageID
    public let storageName: String
    public let breadcrumb: [RemoteItem]

    public init(storageID: StorageID, storageName: String, breadcrumb: [RemoteItem] = []) {
        self.storageID = storageID
        self.storageName = storageName
        self.breadcrumb = breadcrumb
    }

    public var parentID: RemoteItemID? {
        breadcrumb.last?.id
    }

    public var canGoUp: Bool {
        !breadcrumb.isEmpty
    }

    public var isAtRoot: Bool {
        breadcrumb.isEmpty
    }

    public var parentLocation: RemoteLocation? {
        guard !breadcrumb.isEmpty else { return nil }
        return RemoteLocation(
            storageID: storageID,
            storageName: storageName,
            breadcrumb: Array(breadcrumb.dropLast())
        )
    }

    public var rootLocation: RemoteLocation {
        RemoteLocation(storageID: storageID, storageName: storageName, breadcrumb: [])
    }

    public func childLocation(for folder: RemoteItem) -> RemoteLocation {
        RemoteLocation(
            storageID: storageID,
            storageName: storageName,
            breadcrumb: breadcrumb + [folder]
        )
    }

    public func location(atBreadcrumbIndex index: Int) -> RemoteLocation {
        guard index >= 0 else { return rootLocation }
        let clamped = min(index + 1, breadcrumb.count)
        return RemoteLocation(
            storageID: storageID,
            storageName: storageName,
            breadcrumb: Array(breadcrumb.prefix(clamped))
        )
    }
}

public struct LocalBreadcrumbSegment: Identifiable, Equatable, Sendable {
    public let id: URL
    public let title: String
    public let url: URL

    public init(title: String, url: URL) {
        self.id = url
        self.title = title
        self.url = url
    }
}

public struct RemoteBreadcrumbSegment: Identifiable, Equatable, Sendable {
    public let id: String
    public let index: Int
    public let title: String

    public init(index: Int, title: String) {
        self.id = "\(index):\(title)"
        self.index = index
        self.title = title
    }
}

public struct PaneSelectionModel<ID: Hashable & Sendable>: Equatable, Sendable {
    public private(set) var selectedIDs: Set<ID> = []
    public private(set) var anchorID: ID?

    public init() {}

    public var count: Int { selectedIDs.count }
    public var isEmpty: Bool { selectedIDs.isEmpty }

    public mutating func clear() {
        selectedIDs.removeAll()
        anchorID = nil
    }

    public mutating func selectSingle(_ id: ID) {
        selectedIDs = [id]
        anchorID = id
    }

    public mutating func handleClick(
        on id: ID,
        in orderedIDs: [ID],
        commandPressed: Bool,
        shiftPressed: Bool
    ) {
        if shiftPressed {
            let startID = anchorID ?? id
            if let startIdx = orderedIDs.firstIndex(of: startID),
               let endIdx = orderedIDs.firstIndex(of: id) {
                let lower = min(startIdx, endIdx)
                let upper = max(startIdx, endIdx)
                let rangeIDs = Set(orderedIDs[lower...upper])
                if commandPressed {
                    selectedIDs.formUnion(rangeIDs)
                } else {
                    selectedIDs = rangeIDs
                }
                if anchorID == nil {
                    anchorID = startID
                }
            } else {
                selectedIDs = [id]
                anchorID = id
            }
        } else if commandPressed {
            if selectedIDs.contains(id) {
                selectedIDs.remove(id)
            } else {
                selectedIDs.insert(id)
            }
            anchorID = id
        } else {
            selectedIDs = [id]
            anchorID = id
        }
    }

    public mutating func selectAll(in orderedIDs: [ID]) {
        selectedIDs = Set(orderedIDs)
        anchorID = orderedIDs.first
    }

    public mutating func reconcile(with orderedIDs: [ID]) {
        let valid = Set(orderedIDs)
        selectedIDs = selectedIDs.intersection(valid)
        if let anchor = anchorID, !valid.contains(anchor) {
            anchorID = nil
        }
    }
}
