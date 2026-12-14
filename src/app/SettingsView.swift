import AppKit
import SwiftUI

struct SettingsView: View {
    @EnvironmentObject private var model: AppModel
    @State private var manualTrigger = ""
    @State private var manualTriggerInvalid = false

    var body: some View {
        Form {
            Section {
                Toggle("Przełączaj myszkę razem z KVM", isOn: $model.autoSwitchEnabled)
                    .disabled(model.triggerID == nil)
                Picker("Urządzenie za KVM", selection: triggerBinding) {
                    Text("Nie wybrano").tag(String?.none)
                    ForEach(triggerOptions, id: \.id) { device in
                        Text(label(for: device)).tag(Optional(device.id.description))
                    }
                }
                HStack {
                    Text("Wybierz urządzenie USB, które KVM przełącza razem z monitorami, np. klawiaturę. Gdy zniknie z tego Maka, myszka przejdzie na drugi kanał.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Odśwież listę") { model.reloadUsbDevices() }
                        .controlSize(.small)
                }
                LabeledContent("Wpisz ręcznie") {
                    HStack(spacing: 6) {
                        TextField("VID:PID, np. 1038:1622", text: $manualTrigger)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 170)
                            .onSubmit(applyManualTrigger)
                        Button("Ustaw", action: applyManualTrigger)
                            .disabled(manualTrigger.isEmpty)
                    }
                }
                Text(manualTriggerInvalid
                     ? "Podaj identyfikator w formacie VID:PID (szesnastkowo), np. 1038:1622."
                     : "Gdy urządzenia nie ma teraz przy tym Macu, wpisz jego identyfikator. Na drugim Macu znajdziesz go w ustawieniach obok nazwy urządzenia.")
                    .font(.caption)
                    .foregroundStyle(manualTriggerInvalid ? Color.orange : Color.secondary)
            } header: {
                Text("Automatyczne przełączanie")
            }

            Section {
                ForEach(SwitchRules.channels, id: \.self) { channel in
                    Picker(selection: ruleBinding(from: channel)) {
                        Text("Nie przełączaj").tag(0)
                        ForEach(SwitchRules.channels.filter { $0 != channel }, id: \.self) { target in
                            Text("Przełącz na kanał \(target)").tag(target)
                        }
                    } label: {
                        HStack(spacing: 6) {
                            Text("Myszka na kanale \(channel)")
                            if model.mouseStatus?.channel == channel {
                                Text("teraz")
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                            }
                        }
                    }
                }
                if model.hasRules {
                    Text("Po wciśnięciu przycisku KVM myszka, która jest przy tym Macu, przejdzie z kanału, na którym jest, na kanał wybrany obok. Na drugim Macu ustaw te same reguły.")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    Label("Nie ma żadnej reguły, więc przycisk KVM nie przełączy myszki.", systemImage: "exclamationmark.triangle")
                        .font(.caption)
                        .foregroundStyle(.orange)
                }
            } header: {
                Text("Kierunek przełączania po wciśnięciu KVM")
            }

            Section {
                Toggle("Uruchamiaj przy logowaniu", isOn: launchAtLoginBinding)
                if let note = model.launchAtLoginNote {
                    Text(note).font(.caption).foregroundStyle(.secondary)
                }
                LabeledContent("Monitorowanie wejścia") {
                    if model.access == .granted {
                        Label("Przyznane", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    } else {
                        Button("Nadaj uprawnienie…") { model.requestAccess() }
                    }
                }
                LabeledContent("Dziennik zdarzeń") {
                    Button("Pokaż log") { model.openLog() }
                }
            } header: {
                Text("System")
            } footer: {
                Text("KVM Mouse Switch \(appVersion)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear {
            model.reloadUsbDevices()
            model.refresh()
        }
    }

    private func applyManualTrigger() {
        manualTriggerInvalid = !model.setTrigger(manualID: manualTrigger)
        if !manualTriggerInvalid { manualTrigger = "" }
    }

    private func ruleBinding(from channel: Int) -> Binding<Int> {
        Binding(
            get: { model.rules.target(from: channel) ?? 0 },
            set: { model.setRule(target: $0 == 0 ? nil : $0, from: channel) })
    }

    /// Attached devices plus the saved trigger when it is currently at the other Mac.
    private var triggerOptions: [UsbDeviceInfo] {
        var options = model.usbDevices
        if let id = model.triggerID.flatMap(UsbDeviceID.init), !options.contains(where: { $0.id == id }) {
            options.insert(UsbDeviceInfo(id: id, name: model.triggerName ?? id.description), at: 0)
        }
        return options
    }

    private func label(for device: UsbDeviceInfo) -> String {
        let attached = model.usbDevices.contains { $0.id == device.id }
        return "\(device.name) (\(device.id))" + (attached ? "" : " – przy drugim Maku")
    }

    private var triggerBinding: Binding<String?> {
        Binding(get: { model.triggerID }, set: { model.selectTrigger(id: $0) })
    }

    private var launchAtLoginBinding: Binding<Bool> {
        Binding(get: { model.launchAtLogin }, set: { model.setLaunchAtLogin($0) })
    }

    private var appVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? ""
    }
}

/// Plain AppKit window for the settings, so it opens predictably from a menu bar (LSUIElement) app.
@MainActor
final class SettingsWindowController {
    static let shared = SettingsWindowController()
    private var window: NSWindow?

    func show(model: AppModel) {
        if window == nil {
            let hosting = NSHostingController(rootView: SettingsView().environmentObject(model))
            let newWindow = NSWindow(contentViewController: hosting)
            newWindow.title = "KVM Mouse Switch – ustawienia"
            newWindow.styleMask = [.titled, .closable]
            newWindow.isReleasedWhenClosed = false
            newWindow.center()
            window = newWindow
        }
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}
