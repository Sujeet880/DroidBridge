import AppKit
import CryptoKit
import DroidBridgeTransfer
import Foundation
import ImageIO
@preconcurrency import QuickLookThumbnailing

public enum ThumbnailCacheKey: Hashable, Sendable {
    case local(path: String, modifiedTime: TimeInterval?, size: UInt64, maxPixelSize: Int)
    case remote(
        deviceID: DeviceID,
        storageID: StorageID,
        itemID: RemoteItemID,
        sessionToken: UUID,
        modifiedTime: TimeInterval?,
        size: UInt64,
        maxPixelSize: Int
    )

    public var isRemote: Bool {
        if case .remote = self { return true }
        return false
    }

    public var stableDigest: String {
        let canonical: String
        switch self {
        case .local(let path, let mtime, let size, let px):
            canonical = "L|\(path)|\(mtime.map { String($0) } ?? "nil")|\(size)|\(px)"
        case .remote(let dev, let stor, let item, let token, let mtime, let size, let px):
            canonical = "R|\(dev.rawValue)|\(stor.rawValue)|\(item.rawValue)|\(token.uuidString)|\(mtime.map { String($0) } ?? "nil")|\(size)|\(px)"
        }
        let digest = SHA256.hash(data: Data(canonical.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }
}

public struct ThumbnailTelemetry: Equatable, Sendable {
    public var memoryOrDiskHits: Int = 0
    public var localGenerated: Int = 0
    public var remoteMTPThumbnails: Int = 0
    public var remoteFallbackThumbnails: Int = 0
    public var failuresOrUnavailable: Int = 0
    public var cancelled: Int = 0

    public init() {}
}

public final class BoundedThumbnailCache: @unchecked Sendable {
    public let diskDirectory: URL
    public let maxDiskBytes: UInt64
    public let maxAgeSeconds: TimeInterval

    private let memoryCache = NSCache<NSString, NSImage>()
    private let lock = NSLock()
    private let fileManager: FileManager

    public init(
        diskDirectory: URL = BoundedThumbnailCache.defaultDiskDirectory(),
        maxMemoryCount: Int = 180,
        maxMemoryCostBytes: Int = 48 * 1024 * 1024,
        maxDiskBytes: UInt64 = 64 * 1024 * 1024,
        maxAgeSeconds: TimeInterval = 24 * 60 * 60,
        fileManager: FileManager = .default
    ) {
        self.diskDirectory = diskDirectory
        self.maxDiskBytes = maxDiskBytes
        self.maxAgeSeconds = maxAgeSeconds
        self.fileManager = fileManager
        self.memoryCache.countLimit = maxMemoryCount
        self.memoryCache.totalCostLimit = maxMemoryCostBytes
        try? fileManager.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
    }

    public static func defaultDiskDirectory() -> URL {
        let caches = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return caches.appendingPathComponent("DroidBridge/Thumbnails", isDirectory: true)
    }

    public func image(for key: ThumbnailCacheKey) -> NSImage? {
        let cacheKey = key.stableDigest as NSString
        if let mem = memoryCache.object(forKey: cacheKey) {
            return mem
        }

        let fileURL = diskURL(forDigest: key.stableDigest)
        let data: Data? = lock.withLock {
            guard fileManager.fileExists(atPath: fileURL.path) else { return nil }
            let attrs = try? fileURL.resourceValues(forKeys: [.contentModificationDateKey])
            if let mdate = attrs?.contentModificationDate,
               Date().timeIntervalSince(mdate) > maxAgeSeconds {
                try? fileManager.removeItem(at: fileURL)
                return nil
            }
            return try? Data(contentsOf: fileURL)
        }

        guard let data, let image = NSImage(data: data) else {
            return nil
        }

        let estimatedCost = max(1, data.count * 4)
        memoryCache.setObject(image, forKey: cacheKey, cost: estimatedCost)
        return image
    }

    public func store(_ image: NSImage, encodedData: Data?, for key: ThumbnailCacheKey) {
        let digest = key.stableDigest
        let cacheKey = digest as NSString
        let approxCost = max(1024, Int(image.size.width * image.size.height * 4))
        memoryCache.setObject(image, forKey: cacheKey, cost: approxCost)

        guard let data = encodedData ?? jpegData(from: image) else { return }
        let fileURL = diskURL(forDigest: digest)

        lock.withLock {
            try? fileManager.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
            try? data.write(to: fileURL, options: .atomic)
            trimDiskLocked()
        }
    }

    public func clearAll() {
        memoryCache.removeAllObjects()
        lock.withLock {
            try? fileManager.removeItem(at: diskDirectory)
            try? fileManager.createDirectory(at: diskDirectory, withIntermediateDirectories: true)
        }
    }

    public func currentDiskUsageBytes() -> UInt64 {
        lock.withLock {
            computeDiskEntriesLocked().reduce(0) { $0 + $1.size }
        }
    }

    private func diskURL(forDigest digest: String) -> URL {
        diskDirectory.appendingPathComponent("\(digest).jpg")
    }

    private func jpegData(from image: NSImage) -> Data? {
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff) else {
            return nil
        }
        return rep.representation(using: .jpeg, properties: [.compressionFactor: 0.82])
    }

    private func computeDiskEntriesLocked() -> [(url: URL, size: UInt64, date: Date)] {
        let keys: [URLResourceKey] = [.fileSizeKey, .contentModificationDateKey]
        guard let urls = try? fileManager.contentsOfDirectory(
            at: diskDirectory,
            includingPropertiesForKeys: keys,
            options: [.skipsHiddenFiles]
        ) else {
            return []
        }

        let now = Date()
        var entries: [(url: URL, size: UInt64, date: Date)] = []
        for url in urls {
            let values = try? url.resourceValues(forKeys: Set(keys))
            let date = values?.contentModificationDate ?? Date.distantPast
            if now.timeIntervalSince(date) > maxAgeSeconds {
                try? fileManager.removeItem(at: url)
                continue
            }
            let size = UInt64(max(0, values?.fileSize ?? 0))
            entries.append((url, size, date))
        }
        return entries
    }

    private func trimDiskLocked() {
        var entries = computeDiskEntriesLocked()
        var total = entries.reduce(0 as UInt64) { $0 + $1.size }
        guard total > maxDiskBytes else { return }

        entries.sort { $0.date < $1.date }
        for entry in entries {
            guard total > maxDiskBytes else { break }
            try? fileManager.removeItem(at: entry.url)
            total = total >= entry.size ? total - entry.size : 0
        }
    }
}

private actor AsyncConcurrencyGate {
    private let limit: Int
    private var active = 0
    private var waiters: [CheckedContinuation<Void, Error>] = []

    init(limit: Int) {
        self.limit = max(1, limit)
    }

    func acquire() async throws {
        if Task.isCancelled {
            throw CancellationError()
        }
        if active < limit {
            active += 1
            return
        }
        try await withCheckedThrowingContinuation { continuation in
            waiters.append(continuation)
        }
    }

    func release() {
        while !waiters.isEmpty {
            let next = waiters.removeFirst()
            next.resume()
            return
        }
        active = max(0, active - 1)
    }
}

public enum ImageDownsampler {
    public static func downsample(url: URL, maxPixelSize: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, options as CFDictionary) else {
            return nil
        }
        return downsample(source: source, maxPixelSize: maxPixelSize)
    }

    public static func downsample(data: Data, maxPixelSize: Int) -> NSImage? {
        let options: [CFString: Any] = [
            kCGImageSourceShouldCache: false
        ]
        guard let source = CGImageSourceCreateWithData(data as CFData, options as CFDictionary) else {
            return nil
        }
        return downsample(source: source, maxPixelSize: maxPixelSize)
    }

    private static func downsample(source: CGImageSource, maxPixelSize: Int) -> NSImage? {
        let thumbOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(64, maxPixelSize)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, thumbOptions as CFDictionary) else {
            return nil
        }
        return NSImage(cgImage: cgImage, size: NSSize(width: cgImage.width, height: cgImage.height))
    }
}

@MainActor
public final class ThumbnailService: ObservableObject {
    public static let maxRemoteFallbackBytes: UInt64 = 4 * 1024 * 1024

    @Published public private(set) var thumbnailsByDigest: [String: NSImage] = [:]
    @Published public private(set) var telemetry = ThumbnailTelemetry()

    public let cache: BoundedThumbnailCache

    private let localGate = AsyncConcurrencyGate(limit: 4)
    private var localGeneration: UInt64 = 0
    private var remoteGeneration: UInt64 = 0
    private var activeLocalTasks: [String: Task<Void, Never>] = [:]
    private var activeRemoteTasks: [String: Task<Void, Never>] = [:]
    private var unavailableDigests: Set<String> = []
    private var isRemotePausedForTransfer = false
    private let tempDirectory: URL

    public init(
        cache: BoundedThumbnailCache = BoundedThumbnailCache(),
        tempDirectory: URL = FileManager.default.temporaryDirectory.appendingPathComponent("DroidBridgeThumbTmp", isDirectory: true)
    ) {
        self.cache = cache
        self.tempDirectory = tempDirectory
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    public func setRemotePausedForTransfer(_ paused: Bool) {
        isRemotePausedForTransfer = paused
        if paused {
            cancelAllRemoteTasks()
        }
    }

    public func invalidateLocal() {
        localGeneration &+= 1
        for (_, task) in activeLocalTasks {
            task.cancel()
        }
        activeLocalTasks.removeAll()
        unavailableDigests.removeAll()
        thumbnailsByDigest = thumbnailsByDigest.filter { !$0.key.hasPrefix("L:") }
    }

    public func invalidateRemote() {
        remoteGeneration &+= 1
        cancelAllRemoteTasks()
        unavailableDigests.removeAll()
        thumbnailsByDigest = thumbnailsByDigest.filter { !$0.key.hasPrefix("R:") }
        cleanupTempStaging()
    }

    private func cancelAllRemoteTasks() {
        for (_, task) in activeRemoteTasks {
            task.cancel()
        }
        activeRemoteTasks.removeAll()
    }

    public func localKey(for item: LocalFileItem, pixelDimension: Int) -> ThumbnailCacheKey {
        ThumbnailCacheKey.local(
            path: item.url.path,
            modifiedTime: item.modifiedAt?.timeIntervalSince1970,
            size: item.size,
            maxPixelSize: pixelDimension
        )
    }

    public func remoteKey(
        for item: RemoteItem,
        deviceID: DeviceID,
        sessionToken: UUID,
        pixelDimension: Int
    ) -> ThumbnailCacheKey {
        ThumbnailCacheKey.remote(
            deviceID: deviceID,
            storageID: item.storageID,
            itemID: item.id,
            sessionToken: sessionToken,
            modifiedTime: item.modifiedAt?.timeIntervalSince1970,
            size: item.size,
            maxPixelSize: pixelDimension
        )
    }

    public func cachedThumbnail(for key: ThumbnailCacheKey) -> NSImage? {
        let mapKey = mapStorageKey(for: key)
        if let existing = thumbnailsByDigest[mapKey] {
            return existing
        }
        if let cached = cache.image(for: key) {
            thumbnailsByDigest[mapKey] = cached
            telemetry.memoryOrDiskHits += 1
            return cached
        }
        return nil
    }

    public func requestLocalThumbnail(for item: LocalFileItem, pixelDimension: Int = 256) {
        guard !item.isDirectory else { return }
        let key = localKey(for: item, pixelDimension: pixelDimension)
        let mapKey = mapStorageKey(for: key)

        if thumbnailsByDigest[mapKey] != nil || unavailableDigests.contains(mapKey) || activeLocalTasks[mapKey] != nil {
            return
        }

        if let hit = cache.image(for: key) {
            thumbnailsByDigest[mapKey] = hit
            telemetry.memoryOrDiskHits += 1
            return
        }

        let generation = localGeneration
        let url = item.url
        let cacheRef = cache

        let task = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.activeLocalTasks.removeValue(forKey: mapKey)
                }
            }
            guard let self else { return }
            do {
                try await self.localGate.acquire()
            } catch {
                self.recordCancellation()
                return
            }
            defer {
                Task { await self.localGate.release() }
            }

            if Task.isCancelled {
                self.recordCancellation()
                return
            }

            let image = await Self.generateLocalImage(url: url, pixelDimension: pixelDimension)
            guard !Task.isCancelled else {
                self.recordCancellation()
                return
            }

            guard generation == self.localGeneration else {
                self.recordCancellation()
                return
            }

            if let image {
                cacheRef.store(image, encodedData: nil, for: key)
                self.thumbnailsByDigest[mapKey] = image
                self.telemetry.localGenerated += 1
            } else {
                self.unavailableDigests.insert(mapKey)
                self.telemetry.failuresOrUnavailable += 1
            }
        }
        activeLocalTasks[mapKey] = task
    }

    public func requestRemoteThumbnail(
        for item: RemoteItem,
        session: any DeviceSession,
        sessionToken: UUID,
        currentSessionTokenProvider: @escaping @MainActor () -> UUID?,
        pixelDimension: Int = 256
    ) {
        guard !isRemotePausedForTransfer, !item.isDirectory else { return }
        let category = FileTypeClassifier.category(for: item)
        guard category == .photos || category == .videos else { return }

        let key = remoteKey(for: item, deviceID: session.deviceInfo.id, sessionToken: sessionToken, pixelDimension: pixelDimension)
        let mapKey = mapStorageKey(for: key)

        if thumbnailsByDigest[mapKey] != nil || unavailableDigests.contains(mapKey) || activeRemoteTasks[mapKey] != nil {
            return
        }

        if let hit = cache.image(for: key) {
            thumbnailsByDigest[mapKey] = hit
            telemetry.memoryOrDiskHits += 1
            return
        }

        let generation = remoteGeneration
        let cacheRef = cache
        let stagingDir = tempDirectory

        let task = Task { [weak self] in
            defer {
                Task { @MainActor [weak self] in
                    self?.activeRemoteTasks.removeValue(forKey: mapKey)
                }
            }
            guard let self else { return }
            guard !Task.isCancelled, !self.isRemotePausedForTransfer else {
                self.recordCancellation()
                return
            }

            var generatedImage: NSImage?
            var encodedData: Data?
            var usedFallback = false

            if session.deviceInfo.capabilities.canFetchThumbnails {
                if let mtpData = try? await session.fetchThumbnailData(for: item.id), !mtpData.isEmpty {
                    if let downsampled = ImageDownsampler.downsample(data: mtpData, maxPixelSize: pixelDimension) ?? NSImage(data: mtpData) {
                        generatedImage = downsampled
                        encodedData = mtpData
                    }
                }
            }

            // Bounded fallback for eligible small photos when device lacks MTP thumbnails
            if generatedImage == nil,
               category == .photos,
               item.size > 0,
               item.size <= Self.maxRemoteFallbackBytes,
               !Task.isCancelled,
               !self.isRemotePausedForTransfer,
               generation == self.remoteGeneration,
               currentSessionTokenProvider() == sessionToken {
                let ext = (item.name as NSString).pathExtension
                let tmpFile = stagingDir.appendingPathComponent("\(UUID().uuidString).\(ext.isEmpty ? "img" : ext)")
                defer { try? FileManager.default.removeItem(at: tmpFile) }

                let token = TransferCancellationToken()
                do {
                    _ = try await withTaskCancellationHandler {
                        try await session.downloadFile(
                            itemID: item.id,
                            to: tmpFile,
                            collisionPolicy: .overwrite,
                            cancellation: token,
                            progress: nil
                        )
                    } onCancel: {
                        token.cancel()
                    }
                    if let downsampled = ImageDownsampler.downsample(url: tmpFile, maxPixelSize: pixelDimension) {
                        generatedImage = downsampled
                        usedFallback = true
                    }
                } catch {
                    // Ignore transient failure/cancellation cleanly
                }
            }

            guard !Task.isCancelled else {
                self.recordCancellation()
                return
            }

            guard generation == self.remoteGeneration,
                  currentSessionTokenProvider() == sessionToken else {
                self.recordCancellation()
                return
            }

            if let image = generatedImage {
                cacheRef.store(image, encodedData: encodedData, for: key)
                self.thumbnailsByDigest[mapKey] = image
                if usedFallback {
                    self.telemetry.remoteFallbackThumbnails += 1
                } else {
                    self.telemetry.remoteMTPThumbnails += 1
                }
            } else {
                self.unavailableDigests.insert(mapKey)
                self.telemetry.failuresOrUnavailable += 1
            }
        }
        activeRemoteTasks[mapKey] = task
    }

    public func prefetchWindowRemote(
        around index: Int,
        in items: [RemoteItem],
        radius: Int = 8,
        pixelDimension: Int = 256,
        session: any DeviceSession,
        sessionToken: UUID,
        currentSessionTokenProvider: @escaping @MainActor () -> UUID?
    ) {
        guard !isRemotePausedForTransfer, !items.isEmpty else { return }
        let lower = max(0, index - 2)
        let upper = min(items.count - 1, index + radius)
        guard lower <= upper else { return }
        for idx in lower...upper {
            requestRemoteThumbnail(
                for: items[idx],
                session: session,
                sessionToken: sessionToken,
                currentSessionTokenProvider: currentSessionTokenProvider,
                pixelDimension: pixelDimension
            )
        }
    }

    public func cleanupTempStaging() {
        try? FileManager.default.removeItem(at: tempDirectory)
        try? FileManager.default.createDirectory(at: tempDirectory, withIntermediateDirectories: true)
    }

    private func recordCancellation() {
        telemetry.cancelled += 1
    }

    private func mapStorageKey(for key: ThumbnailCacheKey) -> String {
        (key.isRemote ? "R:" : "L:") + key.stableDigest
    }

    private static func generateLocalImage(url: URL, pixelDimension: Int) async -> NSImage? {
        let request = QLThumbnailGenerator.Request(
            fileAt: url,
            size: CGSize(width: pixelDimension, height: pixelDimension),
            scale: 2.0,
            representationTypes: .thumbnail
        )
        let qlImage: NSImage? = await withCheckedContinuation { continuation in
            QLThumbnailGenerator.shared.generateBestRepresentation(for: request) { rep, _ in
                continuation.resume(returning: rep?.nsImage)
            }
        }
        if let qlImage {
            return qlImage
        }
        return await Task.detached(priority: .utility) {
            ImageDownsampler.downsample(url: url, maxPixelSize: pixelDimension)
        }.value
    }
}
