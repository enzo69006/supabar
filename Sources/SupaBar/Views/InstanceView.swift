import SupaBarCore
import SwiftUI

struct InstanceView: View {
    @Environment(AppModel.self) private var model
    var instance: Instance
    var expanded: Bool
    var toggle: () -> Void
    @State private var showSecrets = false
    @State private var revealed: Set<String> = []

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button(action: toggle) {
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(instance.name)
                            .font(.headline)
                        Text(instance.state.label)
                            .foregroundStyle(instance.state.isPartial ? Color.orange : Color.secondary)
                    }
                    Spacer()
                    Image(systemName: expanded ? "chevron.up" : "chevron.down")
                        .foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)

            Text("API \(instance.apiPort) · DB \(instance.dbPort) · \(instance.ramMo) MB")
                .font(.callout)
                .foregroundStyle(.secondary)

            if case .running(let ready, let total) = instance.state, instance.state.isPartial {
                Text("Instance partially started (\(ready)/\(total)).")
                    .font(.callout)
                    .foregroundStyle(.orange)
            }

            Text(tunnelLabel)
                .font(.callout)
                .foregroundStyle(tunnelColor)

            if let job = model.jobs[instance.name] {
                ProgressLine(job: job)
            } else if expanded {
                actions
            }
        }
    }

    private var actions: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Button("Start") { model.start(name: instance.name) }
                Button("Stop") { model.stop(name: instance.name) }
                Button("Restart") { model.restart(name: instance.name) }
            }
            HStack {
                Button(model.studioName == instance.name ? "Opening Studio…" : "Open Studio") {
                    model.openStudio(instance)
                }
                .disabled(model.studioName != nil)
                Button(tunnelButtonTitle) { model.toggleTunnel(instance) }
                    .disabled(isTunnelTransition)
            }
            Button("Copy .env") { model.copyEnv(instance) }
            Button("Copy Postgres URL") { model.copyPostgres(instance) }
            Text("This URL contains the database password.")
                .font(.caption)
                .foregroundStyle(.secondary)
            Button("Copy service role key") { model.copyServiceRole(instance) }
            Text("This key has full access. It must never go in a client app.")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Button(showSecrets ? "Hide credentials" : "Show credentials") {
                showSecrets.toggle()
                if showSecrets {
                    Task { await model.loadSecrets(name: instance.name) }
                } else {
                    revealed.removeAll()
                }
            }
            if showSecrets, let info = model.secrets[instance.name] {
                secretLine("Studio password", value: info.studioPassword, key: "studio")
                secretLine("Anon key", value: info.anonKey, key: "anon")
                secretLine("Service role key", value: info.serviceRoleKey, key: "service")
                secretLine("Postgres URL", value: info.postgresURL, key: "postgres")
            }

            HStack {
                Button("Logs") {
                    AuxiliaryWindows.showLogs(model: model, name: instance.name)
                }
                Button("Delete") {
                    AuxiliaryWindows.showDelete(model: model, name: instance.name)
                }
            }
        }
    }

    private func secretLine(_ title: String, value: String, key: String) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title)
                .font(.caption)
            Text(revealed.contains(key) ? value : "••••••••••••")
                .font(.system(.caption, design: .monospaced))
                .lineLimit(1)
            Button(revealed.contains(key) ? "Hide" : "Show") {
                if revealed.contains(key) {
                    revealed.remove(key)
                } else {
                    revealed.insert(key)
                }
            }
            .font(.caption)
        }
    }

    private var tunnelState: TunnelState {
        model.tunnelStates[instance.name] ?? .closed
    }

    private var tunnelLabel: String {
        switch tunnelState {
        case .closed:
            return "Tunnel closed"
        case .opening:
            return "Opening tunnel…"
        case .open:
            return "Tunnel open"
        case .reconnecting:
            return "Reconnecting tunnel…"
        case .failed(let message):
            return message
        }
    }

    private var tunnelColor: Color {
        switch tunnelState {
        case .open:
            return .green
        case .failed:
            return .red
        default:
            return .secondary
        }
    }

    private var tunnelButtonTitle: String {
        switch tunnelState {
        case .open:
            return "Close tunnel"
        case .opening:
            return "Opening tunnel…"
        case .reconnecting:
            return "Reconnecting tunnel…"
        case .closed, .failed:
            return "Open tunnel"
        }
    }

    private var isTunnelTransition: Bool {
        switch tunnelState {
        case .opening, .reconnecting:
            return true
        case .closed, .open, .failed:
            return false
        }
    }
}
