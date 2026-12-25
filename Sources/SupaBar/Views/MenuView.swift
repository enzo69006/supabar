import AppKit
import SupaBarCore
import SwiftUI

struct MenuView: View {
    @Environment(AppModel.self) private var model
    @State private var expanded: String?
    @State private var newName = ""

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                header
                if let errorMessage = model.errorMessage {
                    Text(errorMessage)
                        .foregroundStyle(.red)
                        .textSelection(.enabled)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let statusMessage = model.statusMessage {
                    Text(statusMessage)
                        .foregroundStyle(.green)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if model.instances.isEmpty && !model.isLoading {
                    Text("No instances.")
                        .foregroundStyle(.secondary)
                }
                ForEach(model.instances) { instance in
                    InstanceView(instance: instance, expanded: expanded == instance.name) {
                        expanded = expanded == instance.name ? nil : instance.name
                    }
                    Divider()
                }
                createForm
                HStack {
                    Button("Settings") { model.showsSetup = true }
                    Spacer()
                    Button("Quit") {
                        ProcessTracker.shared.killAll()
                        NSApp.terminate(nil)
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .frame(maxHeight: 640)
        .onAppear { Task { await model.refreshOnOpen() } }
        .onReceive(NotificationCenter.default.publisher(for: NSWindow.didBecomeKeyNotification)) { _ in
            Task { await model.refreshOnOpen() }
        }
    }

    private var header: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 4) {
                Text(model.settings?.host ?? "SupaBar")
                    .font(.headline)
                Text(memoryLine)
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if model.isLoading {
                ProgressView().controlSize(.small)
            }
            Button("Refresh") {
                Task { await model.refresh() }
            }
            .disabled(model.isLoading)
        }
    }

    private var memoryLine: String {
        guard let memory = model.memory else {
            return "Server memory is unavailable."
        }
        return "Available RAM \(memory.ramAvailableMo) MB · free swap \(memory.swapFreeMo) MB"
    }

    private var createForm: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("New instance")
                .font(.headline)
            TextField("Name", text: $newName)
                .textFieldStyle(.roundedBorder)
            if let job = model.jobs[newName] {
                ProgressLine(job: job)
            }
            Button("Create") {
                model.create(name: newName)
            }
            .disabled(newName.isEmpty || model.jobs[newName] != nil)
        }
    }
}

struct ProgressLine: View {
    var job: OperationProgress

    var body: some View {
        TimelineView(.periodic(from: job.started, by: 1)) { context in
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("\(job.kind.progressLabel)… \(elapsed(at: context.date)) s")
                    .font(.callout)
            }
        }
    }

    private func elapsed(at date: Date) -> Int {
        max(0, Int(date.timeIntervalSince(job.started)))
    }
}
