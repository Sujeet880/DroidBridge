import Foundation
import IOKit
import IOKit.usb

public enum USBHardwareEvent: Sendable {
    case attached
    case detached
}

/// Observes kernel-level USB device attach/detach events via IOKit without polling libmtp.
public final class USBDeviceMonitor: @unchecked Sendable {
    private let queue = DispatchQueue(label: "com.droidbridge.macos.usbmonitor", qos: .utility)
    private var notificationPort: IONotificationPortRef?
    private var addedIterator: io_iterator_t = 0
    private var removedIterator: io_iterator_t = 0
    private let onEvent: @Sendable (USBHardwareEvent) -> Void
    private var started = false

    public init(onEvent: @escaping @Sendable (USBHardwareEvent) -> Void) {
        self.onEvent = onEvent
    }

    deinit {
        stop()
    }

    public func start() {
        queue.async { [self] in
            guard !started else { return }
            started = true

            guard let port = IONotificationPortCreate(kIOMainPortDefault) else {
                return
            }
            self.notificationPort = port
            IONotificationPortSetDispatchQueue(port, queue)

            let context = Unmanaged.passUnretained(self).toOpaque()

            if let matchAdded = IOServiceMatching("IOUSBHostDevice") {
                var iter: io_iterator_t = 0
                let kr = IOServiceAddMatchingNotification(
                    port,
                    kIOMatchedNotification,
                    matchAdded,
                    usbMatchedCallback,
                    context,
                    &iter
                )
                if kr == KERN_SUCCESS {
                    self.addedIterator = iter
                    Self.drainIterator(iter)
                }
            }

            if let matchRemoved = IOServiceMatching("IOUSBHostDevice") {
                var iter: io_iterator_t = 0
                let kr = IOServiceAddMatchingNotification(
                    port,
                    kIOTerminatedNotification,
                    matchRemoved,
                    usbTerminatedCallback,
                    context,
                    &iter
                )
                if kr == KERN_SUCCESS {
                    self.removedIterator = iter
                    Self.drainIterator(iter)
                }
            }
        }
    }

    public func stop() {
        queue.sync {
            if addedIterator != 0 {
                IOObjectRelease(addedIterator)
                addedIterator = 0
            }
            if removedIterator != 0 {
                IOObjectRelease(removedIterator)
                removedIterator = 0
            }
            if let port = notificationPort {
                IONotificationPortDestroy(port)
                notificationPort = nil
            }
            started = false
        }
    }

    fileprivate func handleIOKitEvent(_ event: USBHardwareEvent, iterator: io_iterator_t) {
        let count = Self.drainIterator(iterator)
        if count > 0 {
            onEvent(event)
        }
    }

    @discardableResult
    private static func drainIterator(_ iterator: io_iterator_t) -> Int {
        var count = 0
        while case let obj = IOIteratorNext(iterator), obj != 0 {
            count += 1
            IOObjectRelease(obj)
        }
        return count
    }
}

private func usbMatchedCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refcon else { return }
    let monitor = Unmanaged<USBDeviceMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.handleIOKitEvent(.attached, iterator: iterator)
}

private func usbTerminatedCallback(refcon: UnsafeMutableRawPointer?, iterator: io_iterator_t) {
    guard let refcon else { return }
    let monitor = Unmanaged<USBDeviceMonitor>.fromOpaque(refcon).takeUnretainedValue()
    monitor.handleIOKitEvent(.detached, iterator: iterator)
}
