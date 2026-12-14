import AppKit
import IOKit.hid
import ServiceManagement
import SwiftUI

enum InputMonitoringAccess {
    case granted, denied, unknown

    static func current() -> InputMonitoringAccess {
        switch IOHIDCheckAccess(kIOHIDRequestTypeListenEvent) {
        case kIOHIDAccessTypeGranted: return .granted
        case kIOHIDAccessTypeDenied: return .denied
        default: return .unknown
        }
    }
}

extension MouseError {
    var userMessage: String {
        switch self {
        case .notConnected: return "Myszka jest połączona z innym komputerem albo wyłączona"
        case .notPermitted: return "Brak uprawnienia „Monitorowanie wejścia”"
        case .noRule(let channel): return "Brak reguły dla kanału \(channel)"
        case .failed(let detail): return "Błąd komunikacji z myszką (\(detail))"
        }
    }
}

private enum DefaultsKey {
    static let autoSwitchEnabled = "autoSwitchEnabled"
    static let triggerID = "triggerID"
    static let triggerName = "triggerName"
    static let switchRules = "switchRules"
    static let didSetUpLaunchAtLogin = "didSetUpLaunchAtLogin"
}

@MainActor
final class AppModel: ObservableObject {
    @Published private(set) var mouseStatus: MouseStatus?
    @Published private(set) var mouseError: MouseError?
    @Published private(set) var triggerPresent = false
    @Published private(set) var access = InputMonitoringAccess.current()
    @Published private(set) var lastActivity: String?
    @Published private(set) var usbDevices: [UsbDeviceInfo] = []
    @Published private(set) var launchAtLogin = false
    @Published private(set) var launchAtLoginNote: String?

    @Published var autoSwitchEnabled: Bool {
        didSet { defaults.set(autoSwitchEnabled, forKey: DefaultsKey.autoSwitchEnabled); applyConfig() }
    }
    @Published private(set) var rules: SwitchRules
    @Published private(set) var triggerID: String?
    @Published private(set) var triggerName: String?

    private let defaults = UserDefaults.standard
    private let switcher = AutoSwitcher()
    private let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss"
        return formatter
    }()

    init() {
        defaults.register(defaults: [
            DefaultsKey.autoSwitchEnabled: true,
            DefaultsKey.switchRules: SwitchRules.default.stringValue,
        ])
        autoSwitchEnabled = defaults.bool(forKey: DefaultsKey.autoSwitchEnabled)
        rules = defaults.string(forKey: DefaultsKey.switchRules).flatMap(SwitchRules.init(string:)) ?? .default
        triggerID = defaults.string(forKey: DefaultsKey.triggerID)
        triggerName = defaults.string(forKey: DefaultsKey.triggerName)

        let version = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?"
        log("app started, version \(version)")
        switcher.onEvent = { [weak self] event in self?.handle(event) }
        applyConfig()
        observeSleep()
        setUpLaunchAtLoginOnFirstRun()
        refresh()
    }

    // MARK: Derived state

    var menuBarSymbol: String {
        if access == .denied || mouseError == .notPermitted { return "exclamationmark.triangle" }
        return autoSwitchEnabled ? "computermouse.fill" : "computermouse"
    }

    var mouseTitle: String { mouseStatus?.name ?? "Myszka niedostępna" }

    var mouseSubtitle: String {
        if let mouseStatus { return "Kanał \(mouseStatus.channel) z \(mouseStatus.hostCount) · połączona z tym Makiem" }
        return mouseError?.userMessage ?? "Sprawdzanie…"
    }

    var needsPermission: Bool { access != .granted || mouseError == .notPermitted }

    var triggerSummary: String {
        guard let triggerName else { return "Nie wybrano urządzenia za KVM" }
        return triggerPresent ? "\(triggerName): podłączone do tego Maka" : "\(triggerName): przy drugim Maku"
    }

    var hasRules: Bool { !rules.isEmpty }

    var rulesSummary: String {
        guard hasRules else { return "Brak reguł – KVM nie przełączy myszki" }
        return SwitchRules.channels.compactMap { channel in
            rules.target(from: channel).map { "kanał \(channel) → \($0)" }
        }.joined(separator: " · ")
    }

    // MARK: Actions

    func refresh() {
        access = InputMonitoringAccess.current()
        launchAtLogin = SMAppService.mainApp.status == .enabled
        switcher.refreshStatus()
    }

    func reloadUsbDevices() {
        usbDevices = attachedUsbDevices()
    }

    func setRule(target: Int?, from channel: Int) {
        rules.setTarget(target, from: channel)
        defaults.set(rules.stringValue, forKey: DefaultsKey.switchRules)
        applyConfig()
    }

    func switchTo(channel: Int) {
        switcher.switchTo(channel: channel)
    }

    func selectTrigger(id: String?) {
        let info = usbDevices.first { $0.id.description == id }
        triggerID = id
        triggerName = id == nil ? nil : (info?.name ?? triggerName ?? id)
        defaults.set(triggerID, forKey: DefaultsKey.triggerID)
        defaults.set(triggerName, forKey: DefaultsKey.triggerName)
        applyConfig()
    }

    /// Sets the trigger from text such as "1038:1622". Returns false when the text is not VID:PID.
    @discardableResult
    func setTrigger(manualID text: String) -> Bool {
        guard let id = UsbDeviceID(text.trimmingCharacters(in: .whitespaces)) else { return false }
        let name = usbDevices.first { $0.id == id }?.name ?? "USB \(id)"
        triggerID = id.description
        triggerName = name
        defaults.set(triggerID, forKey: DefaultsKey.triggerID)
        defaults.set(triggerName, forKey: DefaultsKey.triggerName)
        applyConfig()
        return true
    }

    func requestAccess() {
        let granted = IOHIDRequestAccess(kIOHIDRequestTypeListenEvent)
        access = InputMonitoringAccess.current()
        if !granted { openInputMonitoringSettings() }
        refresh()
    }

    func openInputMonitoringSettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent")!
        NSWorkspace.shared.open(url)
    }

    func setLaunchAtLogin(_ enabled: Bool) {
        let service = SMAppService.mainApp
        do {
            if enabled { try service.register() } else { try service.unregister() }
            launchAtLoginNote = nil
        } catch {
            log("launch at login: \(error)")
            launchAtLoginNote = "Nie udało się zmienić: \(error.localizedDescription)"
        }
        if service.status == .requiresApproval {
            launchAtLoginNote = "Zatwierdź aplikację w Ustawieniach systemowych → Rzeczy otwierane podczas logowania"
            SMAppService.openSystemSettingsLoginItems()
        }
        launchAtLogin = service.status == .enabled
    }

    func openLog() {
        NSWorkspace.shared.open(AppLog.shared.fileURL)
    }

    // MARK: Private

    private func applyConfig() {
        switcher.apply(SwitcherConfig(
            enabled: autoSwitchEnabled && hasRules,
            trigger: triggerID.flatMap(UsbDeviceID.init),
            rules: rules))
    }

    private func handle(_ event: SwitcherEvent) {
        switch event {
        case .triggerPresence(let present):
            triggerPresent = present
        case .mouseStatus(.success(let status)):
            mouseStatus = status
            mouseError = nil
        case .mouseStatus(.failure(let error)):
            mouseStatus = nil
            mouseError = error
            if error == .notPermitted { access = InputMonitoringAccess.current() }
        case .switched(let outcome, let reason):
            mouseStatus = nil
            mouseError = .notConnected
            let source = reason == .kvm ? "KVM" : "Ręcznie"
            lastActivity = "\(timestamp()) · \(source): kanał \(outcome.fromChannel) → \(outcome.toChannel)"
        case .switchFailed(let error, let reason):
            if reason == .kvm, error == .notConnected {
                lastActivity = "\(timestamp()) · KVM: myszki nie było przy tym Macu"
            } else if case .noRule(let channel) = error {
                lastActivity = "\(timestamp()) · KVM: brak reguły dla kanału \(channel), myszka została"
            } else {
                lastActivity = "\(timestamp()) · Nie przełączono: \(error.userMessage)"
            }
            if error == .notPermitted { mouseError = .notPermitted }
        }
    }

    private func timestamp() -> String { timeFormatter.string(from: Date()) }

    private func observeSleep() {
        let center = NSWorkspace.shared.notificationCenter
        center.addObserver(forName: NSWorkspace.willSleepNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.switcher.setAsleep(true) }
        }
        center.addObserver(forName: NSWorkspace.didWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.switcher.setAsleep(false)
                self?.refresh()
            }
        }
    }

    private func setUpLaunchAtLoginOnFirstRun() {
        guard !defaults.bool(forKey: DefaultsKey.didSetUpLaunchAtLogin) else { return }
        defaults.set(true, forKey: DefaultsKey.didSetUpLaunchAtLogin)
        setLaunchAtLogin(true)
    }
}
