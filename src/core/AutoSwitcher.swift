// Watches the trigger USB device (it moves with the KVM) and sends the mouse to the other
// Easy-Switch channel when the trigger disappears. Everything IOKit runs on one worker thread.

import Foundation

/// A thread with its own run loop; blocks and timers are executed in order on it.
final class RunLoopWorker: Thread {
    private var runLoop: CFRunLoop!
    private let ready = DispatchSemaphore(value: 0)

    override init() {
        super.init()
        name = "mx-kvm-switch.worker"
        qualityOfService = .userInitiated
        start()
        ready.wait()
    }

    override func main() {
        runLoop = CFRunLoopGetCurrent()
        // A dummy source keeps the run loop alive while it has nothing else to do.
        var context = CFRunLoopSourceContext()
        let keepAlive = CFRunLoopSourceCreate(kCFAllocatorDefault, 0, &context)
        CFRunLoopAddSource(runLoop, keepAlive, .defaultMode)
        ready.signal()
        CFRunLoopRun()
    }

    var currentRunLoop: CFRunLoop { runLoop }

    func perform(_ block: @escaping () -> Void) {
        CFRunLoopPerformBlock(runLoop, CFRunLoopMode.defaultMode.rawValue, block)
        CFRunLoopWakeUp(runLoop)
    }

    func perform(after delay: TimeInterval, _ block: @escaping () -> Void) {
        let timer = CFRunLoopTimerCreateWithHandler(
            kCFAllocatorDefault, CFAbsoluteTimeGetCurrent() + delay, 0, 0, 0) { _ in block() }
        CFRunLoopAddTimer(runLoop, timer, .defaultMode)
        CFRunLoopWakeUp(runLoop)
    }
}

struct SwitcherConfig: Equatable {
    var enabled: Bool
    var trigger: UsbDeviceID?
    var rules: SwitchRules
}

enum SwitchReason: Equatable {
    case kvm
    case manual
}

enum SwitcherEvent {
    case triggerPresence(Bool)
    case mouseStatus(Result<MouseStatus, MouseError>)
    case switched(SwitchOutcome, SwitchReason)
    case switchFailed(MouseError, SwitchReason)
}

final class AutoSwitcher {
    /// Called on the main queue.
    var onEvent: ((SwitcherEvent) -> Void)?

    private let worker = RunLoopWorker()
    private let debounce: TimeInterval = 0.7
    private let wakeGrace: TimeInterval = 15
    private let reconnectDelay: TimeInterval = 3
    /// How long to wait for a mouse that is still reconnecting before giving up.
    private let reconnectWait: TimeInterval = 6
    private let retryInterval: TimeInterval = 0.5

    // Worker-thread state.
    private var config = SwitcherConfig(enabled: false, trigger: nil, rules: .default)
    private var watcher: UsbWatcher?
    private var isAsleep = false
    private var wakeTime = Date.distantPast
    private var checkPending = false

    func apply(_ newConfig: SwitcherConfig) {
        worker.perform { [self] in
            let triggerChanged = newConfig.trigger != config.trigger
            config = newConfig
            log("config: auto \(config.enabled ? "on" : "off"), trigger \(config.trigger?.description ?? "none"), rules \(config.rules)")
            if triggerChanged || watcher == nil { rebuildWatcher() }
            emit(.triggerPresence(config.trigger?.isPresent() ?? false))
        }
    }

    func setAsleep(_ asleep: Bool) {
        worker.perform { [self] in
            isAsleep = asleep
            if !asleep { wakeTime = Date() }
            log(asleep ? "system going to sleep, trigger paused" : "system woke up")
        }
    }

    func refreshStatus(after delay: TimeInterval = 0) {
        let block = { [self] in
            emit(.mouseStatus(MouseController.status()))
            emit(.triggerPresence(config.trigger?.isPresent() ?? false))
        }
        delay > 0 ? worker.perform(after: delay, block) : worker.perform(block)
    }

    func switchTo(channel: Int) {
        worker.perform { [self] in
            report(MouseController.switchTo(channel: channel), reason: .manual)
        }
    }

    // MARK: Worker thread

    private func emit(_ event: SwitcherEvent) {
        DispatchQueue.main.async { [weak self] in self?.onEvent?(event) }
    }

    private func report(_ result: Result<SwitchOutcome, MouseError>, reason: SwitchReason) {
        switch result {
        case .success(let outcome):
            emit(.switched(outcome, reason))
            refreshStatus(after: 1.5)
        case .failure(let error):
            if error == .notConnected {
                log("mouse is not connected to this Mac, nothing to switch")
            }
            emit(.switchFailed(error, reason))
        }
    }

    private func rebuildWatcher() {
        watcher?.cancel()
        watcher = nil
        guard let trigger = config.trigger else { return }
        let newWatcher = UsbWatcher(runLoop: worker.currentRunLoop)
        newWatcher.observe(kIOTerminatedNotification, matching: trigger.matchingDictionary()) { [weak self] device in
            self?.triggerRemoved(device)
        }
        newWatcher.observe(kIOFirstMatchNotification, matching: trigger.matchingDictionary()) { [weak self] device in
            self?.triggerAttached(device)
        }
        watcher = newWatcher
        log("watching trigger \(trigger) (present: \(trigger.isPresent()))")
    }

    private func triggerAttached(_ device: UsbDeviceInfo) {
        log("trigger attached: \(device.id) \(device.name)")
        emit(.triggerPresence(true))
        // The mouse follows from the other Mac a moment later.
        refreshStatus(after: reconnectDelay)
    }

    private func triggerRemoved(_ device: UsbDeviceInfo) {
        log("trigger removed: \(device.id) \(device.name)")
        emit(.triggerPresence(false))
        guard config.enabled else {
            log("ignored: auto-switch is off")
            return
        }
        guard !checkPending else { return }
        checkPending = true
        worker.perform(after: debounce) { [self] in
            guard let trigger = config.trigger, config.enabled else { return finishCheck() }
            if isAsleep || Date().timeIntervalSince(wakeTime) < wakeGrace {
                log("ignored: sleep or just woke up")
                return finishCheck()
            }
            if trigger.isPresent() {
                log("ignored: trigger came back within \(debounce)s")
                return finishCheck()
            }
            attemptKvmSwitch(deadline: Date().addingTimeInterval(reconnectWait))
        }
    }

    /// The mouse may still be reconnecting to this Mac (e.g. the KVM button was pressed twice in a
    /// row), so "not connected" is retried until `deadline` while the trigger stays away.
    private func attemptKvmSwitch(deadline: Date) {
        guard let trigger = config.trigger, config.enabled, !trigger.isPresent() else {
            log("stopped: trigger is back or auto-switch is off")
            return finishCheck()
        }
        let result = MouseController.switchUsingRules(config.rules)
        if case .failure(let error) = result, error.isTransient, Date() < deadline {
            debugLog("mouse not ready yet (\(error)), retrying")
            worker.perform(after: retryInterval) { [self] in attemptKvmSwitch(deadline: deadline) }
            return
        }
        finishCheck()
        report(result, reason: .kvm)
    }

    private func finishCheck() {
        checkPending = false
    }
}
