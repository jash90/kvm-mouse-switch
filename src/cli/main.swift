// mx-kvm-switch CLI: diagnostics for the HID++ and USB parts of KVM Mouse Switch.
// Run it from a terminal that has Input Monitoring permission.

import Foundation

func usage() -> Never {
    print("""
    usage: mx-kvm-switch info                     show the mouse and its Easy-Switch channel
           mx-kvm-switch switch <channel>         move the mouse to channel 1..3
           mx-kvm-switch switch-by-rules [--rules 1>2,2>1]
           mx-kvm-switch list-usb                 list attached USB devices (trigger candidates)
           mx-kvm-switch watch-usb                log USB devices appearing / disappearing
    add -v for HID++ traffic
    """)
    exit(2)
}

func parseRules(_ arguments: [String]) -> SwitchRules {
    if let flag = arguments.firstIndex(of: "--rules"), flag + 1 < arguments.count,
       let rules = SwitchRules(string: arguments[flag + 1]) {
        return rules
    }
    return .default
}

func describe(_ error: MouseError) -> String {
    switch error {
    case .notConnected: return "mouse is not connected to this Mac"
    case .notPermitted: return "no Input Monitoring permission for this terminal"
    case .noRule(let channel): return "no rule for channel \(channel)"
    case .failed(let detail): return detail
    }
}

func finish(_ result: Result<SwitchOutcome, MouseError>) -> Never {
    switch result {
    case .success(let outcome):
        log("\(outcome.name): switched \(outcome.fromChannel) -> \(outcome.toChannel)")
        exit(0)
    case .failure(let error):
        log(describe(error))
        exit(1)
    }
}

AppLog.shared.writesFile = false
AppLog.shared.echoToStdout = true
var arguments = Array(CommandLine.arguments.dropFirst())
if let flag = arguments.firstIndex(of: "-v") {
    AppLog.shared.verbose = true
    arguments.remove(at: flag)
}

switch arguments.first {
case "info":
    switch MouseController.status() {
    case .success(let status):
        log("\(status.name): channel \(status.channel) of \(status.hostCount)")
    case .failure(let error):
        log(describe(error))
        exit(1)
    }
case "switch":
    guard arguments.count >= 2, let channel = Int(arguments[1]) else { usage() }
    finish(MouseController.switchTo(channel: channel))
case "switch-by-rules":
    finish(MouseController.switchUsingRules(parseRules(arguments)))
case "list-usb":
    for device in attachedUsbDevices() { print("\(device.id)  \(device.name)") }
case "watch-usb":
    let watcher = UsbWatcher(runLoop: CFRunLoopGetCurrent())
    let all = { IOServiceMatching("IOUSBHostDevice")! }
    watcher.observe(kIOFirstMatchNotification, matching: all()) { log("+ \($0.id) \($0.name)") }
    watcher.observe(kIOTerminatedNotification, matching: all()) { log("- \($0.id) \($0.name)") }
    log("watching USB devices, press Ctrl+C to stop")
    withExtendedLifetime(watcher) { CFRunLoopRun() }
default:
    usage()
}
