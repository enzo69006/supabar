import SupaBarCore
import SwiftUI

struct DeleteWindow: View {
    @Environment(AppModel.self) private var model
    var instanceName: String
    @State private var typed = ""

    private var confirmed: Bool {
        DeleteConfirmation.matches(typed: typed, name: instanceName)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Delete \(instanceName)")
                .font(.headline)
            Text("Deletion also removes the instance data. Type the name again to confirm.")
                .fixedSize(horizontal: false, vertical: true)
            TextField("Instance name", text: $typed)
                .textFieldStyle(.roundedBorder)
            HStack {
                Button("Cancel") {
                    AuxiliaryWindows.closeDelete(name: instanceName)
                }
                Button("Delete") {
                    guard confirmed else {
                        return
                    }
                    model.delete(name: instanceName)
                    AuxiliaryWindows.closeDelete(name: instanceName)
                }
                .disabled(!confirmed)
            }
        }
        .padding(16)
        .frame(width: 420)
    }
}
