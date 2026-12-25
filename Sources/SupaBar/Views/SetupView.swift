import SupaBarCore
import SwiftUI

struct SetupView: View {
    @Environment(AppModel.self) private var model
    @State private var host = ""
    @State private var user = "root"
    @State private var port = "22"
    @State private var testing = false
    @State private var outcome: ConnectionTestOutcome?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("VPS connection")
                .font(.headline)
            Text("SSH key only. No password is asked or stored.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            field("Host", text: $host)
            field("User", text: $user)
            field("SSH port", text: $port)

            HStack {
                Button(testing ? "Testing…" : "Test connection") {
                    Task { await test() }
                }
                .disabled(testing)
                if testing {
                    ProgressView().controlSize(.small)
                }
            }

            if let outcome {
                Text(outcome.message)
                    .foregroundStyle(outcome.succeeded ? Color.green : Color.red)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack {
                if model.settings != nil {
                    Button("Cancel") { model.cancelSetup() }
                }
                Button("Save") { save() }
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear(perform: prefill)
    }

    private func field(_ title: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption)
                .foregroundStyle(.secondary)
            TextField(title, text: text)
                .textFieldStyle(.roundedBorder)
        }
    }

    private func prefill() {
        guard let settings = model.settings else {
            return
        }
        host = settings.host
        user = settings.user
        port = String(settings.port)
    }

    private func draft() -> ConnectionSettings? {
        guard let portNumber = Int(port) else {
            outcome = ConnectionTestOutcome(message: userFacingMessage(AppError.invalidPort), succeeded: false)
            return nil
        }
        return ConnectionSettings(host: host, user: user, port: portNumber)
    }

    private func test() async {
        guard let settings = draft() else {
            return
        }
        testing = true
        defer { testing = false }
        outcome = await model.test(settings)
    }

    private func save() {
        guard let settings = draft() else {
            return
        }
        do {
            try model.save(settings)
        } catch {
            outcome = ConnectionTestOutcome(message: userFacingMessage(error), succeeded: false)
        }
    }
}
