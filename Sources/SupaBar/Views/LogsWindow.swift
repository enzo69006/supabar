import SupaBarCore
import SwiftUI

struct LogsWindow: View {
    @Environment(AppModel.self) private var model
    var instanceName: String
    @State private var service = ""
    @State private var text = ""
    @State private var loading = false
    @State private var errorMessage: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Logs for \(instanceName)")
                .font(.headline)
            HStack {
                TextField("Service (optional)", text: $service)
                    .textFieldStyle(.roundedBorder)
                Button(loading ? "Loading…" : "Load") {
                    Task { await load() }
                }
                .disabled(loading)
            }
            if let errorMessage {
                Text(errorMessage)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }
            ScrollView {
                Text(text.isEmpty ? "No logs." : text)
                    .font(.system(.body, design: .monospaced))
                    .textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .padding(16)
        .frame(minWidth: 640, minHeight: 420)
        .task { await load() }
    }

    private func load() async {
        let trimmed = service.trimmingCharacters(in: .whitespacesAndNewlines)
        let serviceName = trimmed.isEmpty ? nil : trimmed
        loading = true
        defer { loading = false }
        do {
            text = try await model.logs(name: instanceName, service: serviceName)
            errorMessage = nil
        } catch {
            errorMessage = userFacingMessage(error)
        }
    }
}
