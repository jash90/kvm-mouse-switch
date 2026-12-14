import SwiftUI

struct MenuView: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header
            if model.needsPermission { PermissionBanner() }
            channelButtons
            Divider()
            autoSwitchSection
            Divider()
            footer
        }
        .padding(14)
        .frame(width: 310)
        .onAppear { model.refresh() }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 10) {
            Image(systemName: "computermouse.fill")
                .font(.system(size: 22))
                .foregroundStyle(model.mouseStatus == nil ? Color.secondary : Color.accentColor)
                .frame(width: 28)
            VStack(alignment: .leading, spacing: 2) {
                Text(model.mouseTitle).font(.headline)
                Text(model.mouseSubtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 4)
            Button { model.refresh() } label: { Image(systemName: "arrow.clockwise") }
                .buttonStyle(.borderless)
                .help("Odśwież")
        }
    }

    private var channelButtons: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text("Przełącz myszkę na kanał")
                .font(.caption)
                .foregroundStyle(.secondary)
            HStack(spacing: 8) {
                ForEach(1...(model.mouseStatus?.hostCount ?? 3), id: \.self) { channel in
                    ChannelButton(
                        channel: channel,
                        isCurrent: model.mouseStatus?.channel == channel,
                        isEnabled: model.mouseStatus != nil
                    ) { model.switchTo(channel: channel) }
                }
            }
        }
    }

    private var autoSwitchSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Toggle(isOn: $model.autoSwitchEnabled) {
                Text("Przełączaj razem z KVM")
            }
            .toggleStyle(.switch)
            .disabled(model.triggerID == nil)

            HStack(spacing: 6) {
                Circle()
                    .fill(model.triggerPresent ? Color.green : Color.secondary.opacity(0.5))
                    .frame(width: 7, height: 7)
                Text(model.triggerSummary)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Label(model.rulesSummary, systemImage: "arrow.left.arrow.right")
                .font(.caption)
                .foregroundStyle(.secondary)
            if let lastActivity = model.lastActivity {
                Text(lastActivity)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    private var footer: some View {
        HStack {
            Button("Ustawienia…") { SettingsWindowController.shared.show(model: model) }
            Spacer()
            Button("Zakończ") { NSApp.terminate(nil) }
        }
        .buttonStyle(.borderless)
    }
}

private struct ChannelButton: View {
    let channel: Int
    let isCurrent: Bool
    let isEnabled: Bool
    let action: () -> Void

    var body: some View {
        Group {
            if isCurrent {
                Button(action: action) { label }.buttonStyle(.borderedProminent)
            } else {
                Button(action: action) { label }.buttonStyle(.bordered)
            }
        }
        .controlSize(.large)
        .disabled(!isEnabled || isCurrent)
        .help(isCurrent ? "Myszka jest teraz na kanale \(channel)" : "Przełącz na kanał \(channel)")
    }

    private var label: some View {
        Text("\(channel)")
            .font(.system(.body, design: .rounded).weight(.semibold))
            .frame(maxWidth: .infinity)
    }
}

struct PermissionBanner: View {
    @EnvironmentObject private var model: AppModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label("Potrzebne uprawnienie", systemImage: "exclamationmark.triangle.fill")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.orange)
            Text("Aby sterować myszką, włącz KVM Mouse Switch w Ustawieniach systemowych → Prywatność i ochrona → Monitorowanie wejścia.")
                .font(.caption)
                .fixedSize(horizontal: false, vertical: true)
            Button("Nadaj uprawnienie…") { model.requestAccess() }
                .controlSize(.small)
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8))
    }
}
