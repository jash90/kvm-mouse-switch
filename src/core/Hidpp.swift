// HID++ 2.0 over Bluetooth LE for Logitech devices with Easy-Switch (feature 0x1814 "Change Host").
// All calls must run on one thread; replies are pumped in a private run loop mode so that
// other run loop sources of that thread (USB notifications, timers) never fire re-entrantly.

import Foundation
import IOKit
import IOKit.hid

let logitechVendorID = 0x046D
let hidppUsagePage = 0xFF43
let hidppUsage = 0x0202
private let longReportID: UInt8 = 0x11
private let longReportLength = 20
private let softwareID: UInt8 = 0x0A
private let rootFeatureIndex: UInt8 = 0x00
private let changeHostFeatureID: UInt16 = 0x1814
private let hidppRunLoopMode = CFRunLoopMode("pl.bartlomiejzimny.mx-kvm-switch.hidpp" as CFString)

enum HidppError: Error, CustomStringConvertible {
    case notPermitted
    case openFailed(IOReturn)
    case sendFailed(IOReturn)
    case timeout
    case deviceError(UInt8)
    case featureMissing(UInt16)
    case noResponder

    var description: String {
        switch self {
        case .notPermitted: return "no Input Monitoring permission (IOHIDDeviceOpen 0xe00002e2)"
        case .openFailed(let code): return String(format: "IOHIDDeviceOpen failed: 0x%08x", code)
        case .sendFailed(let code): return String(format: "IOHIDDeviceSetReport failed: 0x%08x", code)
        case .timeout: return "no response (timeout)"
        case .deviceError(let code): return String(format: "device returned HID++ error 0x%02x", code)
        case .featureMissing(let id): return String(format: "feature 0x%04x not supported", id)
        case .noResponder: return "device did not answer on any device index"
        }
    }
}

final class HidppDevice {
    let device: IOHIDDevice
    let productName: String
    private let inputBuffer: UnsafeMutablePointer<UInt8>
    private let inputBufferSize = 64
    private var receivedReports: [[UInt8]] = []
    private(set) var deviceIndex: UInt8 = 0xFF
    private var isOpen = false
    private var runLoop: CFRunLoop?

    init(device: IOHIDDevice) {
        self.device = device
        productName = IOHIDDeviceGetProperty(device, kIOHIDProductKey as CFString) as? String ?? "Logitech"
        inputBuffer = .allocate(capacity: inputBufferSize)
    }

    deinit {
        close()
        inputBuffer.deallocate()
    }

    func open() throws {
        let result = IOHIDDeviceOpen(device, IOOptionBits(kIOHIDOptionsTypeNone))
        if result == kIOReturnNotPermitted { throw HidppError.notPermitted }
        guard result == kIOReturnSuccess else { throw HidppError.openFailed(result) }
        isOpen = true
        let currentRunLoop: CFRunLoop = CFRunLoopGetCurrent()
        runLoop = currentRunLoop
        IOHIDDeviceScheduleWithRunLoop(device, currentRunLoop, hidppRunLoopMode.rawValue)
        let context = Unmanaged.passUnretained(self).toOpaque()
        IOHIDDeviceRegisterInputReportCallback(
            device, inputBuffer, inputBufferSize,
            { context, _, _, _, reportID, report, length in
                guard let context else { return }
                let owner = Unmanaged<HidppDevice>.fromOpaque(context).takeUnretainedValue()
                var bytes = Array(UnsafeBufferPointer(start: report, count: length))
                // Normalise: byte 0 is always the report ID.
                if bytes.first != UInt8(truncatingIfNeeded: reportID) {
                    bytes.insert(UInt8(truncatingIfNeeded: reportID), at: 0)
                }
                owner.receivedReports.append(bytes)
            },
            context)
    }

    func close() {
        guard isOpen else { return }
        isOpen = false
        IOHIDDeviceRegisterInputReportCallback(device, inputBuffer, inputBufferSize, nil, nil)
        if let runLoop {
            IOHIDDeviceUnscheduleFromRunLoop(device, runLoop, hidppRunLoopMode.rawValue)
        }
        IOHIDDeviceClose(device, IOOptionBits(kIOHIDOptionsTypeNone))
    }

    private func send(featureIndex: UInt8, function: UInt8, params: [UInt8]) throws {
        var report = [UInt8](repeating: 0, count: longReportLength)
        report[0] = longReportID
        report[1] = deviceIndex
        report[2] = featureIndex
        report[3] = (function << 4) | softwareID
        for (offset, byte) in params.enumerated() { report[4 + offset] = byte }
        debugLog("-> \(hex(report))")
        let result = IOHIDDeviceSetReport(device, kIOHIDReportTypeOutput, CFIndex(longReportID), report, report.count)
        guard result == kIOReturnSuccess else { throw HidppError.sendFailed(result) }
    }

    private func pump(for interval: TimeInterval) {
        CFRunLoopRunInMode(hidppRunLoopMode, interval, true)
    }

    func request(featureIndex: UInt8, function: UInt8, params: [UInt8] = [], timeout: TimeInterval = 1.0) throws -> [UInt8] {
        receivedReports.removeAll()
        try send(featureIndex: featureIndex, function: function, params: params)
        let functionByte = (function << 4) | softwareID
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            pump(for: 0.02)
            while !receivedReports.isEmpty {
                let report = receivedReports.removeFirst()
                debugLog("<- \(hex(report))")
                guard report.count >= 5, report[1] == deviceIndex else { continue }
                if report[2] == 0xFF, report.count >= 6, report[3] == featureIndex, report[4] == functionByte {
                    throw HidppError.deviceError(report[5])
                }
                if report[2] == featureIndex, report[3] == functionByte {
                    return Array(report[4...])
                }
            }
        }
        throw HidppError.timeout
    }

    /// Finds the device index the device answers on (0xFF for direct Bluetooth).
    @discardableResult
    func connect() throws -> (major: UInt8, minor: UInt8) {
        for candidate: UInt8 in [0xFF, 0x00, 0x01] {
            deviceIndex = candidate
            if let reply = try? request(featureIndex: rootFeatureIndex, function: 1, params: [0, 0, 0x5A], timeout: 0.5),
               reply.count >= 3, reply[2] == 0x5A {
                return (reply[0], reply[1])
            }
        }
        throw HidppError.noResponder
    }

    func featureIndex(for featureID: UInt16) throws -> UInt8 {
        let reply = try request(
            featureIndex: rootFeatureIndex, function: 0,
            params: [UInt8(featureID >> 8), UInt8(featureID & 0xFF)])
        guard let index = reply.first, index != 0 else { throw HidppError.featureMissing(featureID) }
        return index
    }

    /// Returns (number of hosts, current channel 1-based).
    func hostInfo() throws -> (hostCount: Int, currentChannel: Int) {
        let index = try featureIndex(for: changeHostFeatureID)
        let reply = try request(featureIndex: index, function: 0)
        return (Int(reply[0]), Int(reply[1]) + 1)
    }

    /// Moves the device to an Easy-Switch channel (1-based). The device drops the link without replying.
    func switchTo(channel: Int) throws {
        let index = try featureIndex(for: changeHostFeatureID)
        try send(featureIndex: index, function: 1, params: [UInt8(channel - 1)])
        pump(for: 0.2)
    }
}

func findHidppDevices() -> [HidppDevice] {
    let manager = IOHIDManagerCreate(kCFAllocatorDefault, IOOptionBits(kIOHIDOptionsTypeNone))
    let matching: [String: Any] = [
        kIOHIDVendorIDKey: logitechVendorID,
        kIOHIDDeviceUsagePageKey: hidppUsagePage,
        kIOHIDDeviceUsageKey: hidppUsage,
    ]
    IOHIDManagerSetDeviceMatching(manager, matching as CFDictionary)
    guard let set = IOHIDManagerCopyDevices(manager) as? Set<IOHIDDevice> else { return [] }
    return set.map(HidppDevice.init)
}

// MARK: - High-level operations

struct MouseStatus: Equatable {
    let name: String
    let channel: Int
    let hostCount: Int
}

enum MouseError: Error, Equatable {
    case notConnected
    case notPermitted
    /// No rule says where to go from this channel.
    case noRule(channel: Int)
    case failed(String)
}

extension MouseError {
    /// Errors that can clear up on their own while the mouse is (re)connecting over Bluetooth.
    var isTransient: Bool {
        switch self {
        case .notConnected, .failed: return true
        case .notPermitted, .noRule: return false
        }
    }
}

struct SwitchOutcome: Equatable {
    let name: String
    let fromChannel: Int
    let toChannel: Int
}

enum MouseController {
    /// Runs `body` on the first HID++ device that answers. Only the Mac holding the mouse finds one.
    static func withConnectedMouse<T>(_ body: (HidppDevice) throws -> T) -> Result<T, MouseError> {
        let devices = findHidppDevices()
        var lastError = MouseError.notConnected
        for mouse in devices {
            do {
                try mouse.open()
                defer { mouse.close() }
                try mouse.connect()
                return .success(try body(mouse))
            } catch let error as MouseError {
                return .failure(error)
            } catch HidppError.notPermitted {
                log("\(mouse.productName): \(HidppError.notPermitted)")
                lastError = .notPermitted
            } catch {
                log("\(mouse.productName): \(error)")
                if lastError != .notPermitted { lastError = .failed("\(error)") }
            }
        }
        return .failure(lastError)
    }

    static func status() -> Result<MouseStatus, MouseError> {
        withConnectedMouse { mouse in
            let info = try mouse.hostInfo()
            return MouseStatus(name: mouse.productName, channel: info.currentChannel, hostCount: info.hostCount)
        }
    }

    static func switchTo(channel: Int) -> Result<SwitchOutcome, MouseError> {
        withConnectedMouse { mouse in
            let info = try mouse.hostInfo()
            guard (1...info.hostCount).contains(channel) else {
                throw HidppError.deviceError(0x02)
            }
            log("\(mouse.productName): channel \(info.currentChannel) -> \(channel)")
            try mouse.switchTo(channel: channel)
            return SwitchOutcome(name: mouse.productName, fromChannel: info.currentChannel, toChannel: channel)
        }
    }

    /// Switches according to `rules` (current channel -> target channel).
    static func switchUsingRules(_ rules: SwitchRules) -> Result<SwitchOutcome, MouseError> {
        withConnectedMouse { mouse in
            let info = try mouse.hostInfo()
            guard let target = rules.target(from: info.currentChannel), target != info.currentChannel,
                  (1...info.hostCount).contains(target) else {
                log("\(mouse.productName): no rule for channel \(info.currentChannel) in \(rules)")
                throw MouseError.noRule(channel: info.currentChannel)
            }
            log("\(mouse.productName): channel \(info.currentChannel) -> \(target)")
            try mouse.switchTo(channel: target)
            return SwitchOutcome(name: mouse.productName, fromChannel: info.currentChannel, toChannel: target)
        }
    }
}
