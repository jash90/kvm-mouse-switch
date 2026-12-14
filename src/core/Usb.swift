import Foundation
import IOKit
import IOKit.usb

struct UsbDeviceID: Hashable, CustomStringConvertible {
    let vendorID: Int
    let productID: Int

    init(vendorID: Int, productID: Int) {
        self.vendorID = vendorID
        self.productID = productID
    }

    /// Parses "1038:1622" (hex, optional 0x prefixes).
    init?(_ text: String) {
        let parts = text.split(separator: ":")
        guard parts.count == 2,
              let vendor = Int(parts[0].replacingOccurrences(of: "0x", with: ""), radix: 16),
              let product = Int(parts[1].replacingOccurrences(of: "0x", with: ""), radix: 16)
        else { return nil }
        self.init(vendorID: vendor, productID: product)
    }

    var description: String { String(format: "%04x:%04x", vendorID, productID) }

    func matchingDictionary() -> CFMutableDictionary {
        let dictionary = IOServiceMatching("IOUSBHostDevice")! as NSMutableDictionary
        dictionary["idVendor"] = vendorID
        dictionary["idProduct"] = productID
        return dictionary as CFMutableDictionary
    }

    func isPresent() -> Bool {
        var iterator: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, matchingDictionary(), &iterator) == KERN_SUCCESS else {
            return false
        }
        defer { IOObjectRelease(iterator) }
        let service = IOIteratorNext(iterator)
        if service != 0 { IOObjectRelease(service) }
        return service != 0
    }
}

struct UsbDeviceInfo: Hashable, Identifiable {
    let id: UsbDeviceID
    let name: String

    init(id: UsbDeviceID, name: String) {
        self.id = id
        self.name = name
    }

    init(service: io_service_t) {
        func property(_ key: String) -> Any? {
            IORegistryEntryCreateCFProperty(service, key as CFString, kCFAllocatorDefault, 0)?.takeRetainedValue()
        }
        id = UsbDeviceID(vendorID: property("idVendor") as? Int ?? 0, productID: property("idProduct") as? Int ?? 0)
        name = property("USB Product Name") as? String ?? property("kUSBProductString") as? String ?? "USB \(id)"
    }

    var isHub: Bool { name.localizedCaseInsensitiveContains("hub") }
}

/// USB devices attached right now, one entry per vendor:product, hubs last.
func attachedUsbDevices() -> [UsbDeviceInfo] {
    var iterator: io_iterator_t = 0
    guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOUSBHostDevice"), &iterator) == KERN_SUCCESS
    else { return [] }
    defer { IOObjectRelease(iterator) }
    var seen = Set<UsbDeviceID>()
    var devices: [UsbDeviceInfo] = []
    while case let service = IOIteratorNext(iterator), service != 0 {
        let info = UsbDeviceInfo(service: service)
        IOObjectRelease(service)
        if seen.insert(info.id).inserted { devices.append(info) }
    }
    return devices.sorted { ($0.isHub ? 1 : 0, $0.name) < ($1.isHub ? 1 : 0, $1.name) }
}

/// IOKit USB attach / detach notifications delivered on the given run loop (default mode).
final class UsbWatcher {
    typealias Handler = (UsbDeviceInfo) -> Void

    private final class HandlerBox {
        let handler: Handler
        init(_ handler: @escaping Handler) { self.handler = handler }
    }

    private let port: IONotificationPortRef
    private var iterators: [io_iterator_t] = []
    private var boxes: [Unmanaged<HandlerBox>] = []

    init(runLoop: CFRunLoop) {
        port = IONotificationPortCreate(kIOMainPortDefault)
        CFRunLoopAddSource(runLoop, IONotificationPortGetRunLoopSource(port).takeUnretainedValue(), .defaultMode)
    }

    deinit {
        cancel()
        IONotificationPortDestroy(port)
    }

    /// `notificationType` is kIOFirstMatchNotification or kIOTerminatedNotification.
    /// Devices that already match are consumed silently unless `reportExisting` is true.
    func observe(_ notificationType: String, matching: CFMutableDictionary, reportExisting: Bool = false,
                 handler: @escaping Handler) {
        let box = Unmanaged.passRetained(HandlerBox(handler))
        boxes.append(box)
        var iterator: io_iterator_t = 0
        IOServiceAddMatchingNotification(port, notificationType, matching, { context, iterator in
            guard let context else { return }
            let box = Unmanaged<HandlerBox>.fromOpaque(context).takeUnretainedValue()
            UsbWatcher.drain(iterator, handler: box.handler)
        }, box.toOpaque(), &iterator)
        iterators.append(iterator)
        UsbWatcher.drain(iterator, handler: reportExisting ? handler : nil)
    }

    func cancel() {
        iterators.forEach { IOObjectRelease($0) }
        iterators.removeAll()
        boxes.forEach { $0.release() }
        boxes.removeAll()
    }

    private static func drain(_ iterator: io_iterator_t, handler: Handler?) {
        while case let service = IOIteratorNext(iterator), service != 0 {
            handler?(UsbDeviceInfo(service: service))
            IOObjectRelease(service)
        }
    }
}
