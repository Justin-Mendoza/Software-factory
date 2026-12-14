import FactoryCore
import SwiftUI

struct CodexSettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var model: String
    @State private var effort: CodexSettings.Effort
    let onSave: (CodexSettings) -> Void

    init(settings: CodexSettings, onSave: @escaping (CodexSettings) -> Void) {
        _model = State(initialValue: settings.model ?? "")
        _effort = State(initialValue: settings.effort)
        self.onSave = onSave
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Codex settings").font(.title2.bold())
            Form {
                TextField("Model ID", text: $model, prompt: Text("Codex default"))
                Picker("Reasoning effort", selection: $effort) {
                    Text("Codex default").tag(CodexSettings.Effort.codexDefault)
                    Text("Minimal").tag(CodexSettings.Effort.minimal)
                    Text("Low").tag(CodexSettings.Effort.low)
                    Text("Medium").tag(CodexSettings.Effort.medium)
                    Text("High").tag(CodexSettings.Effort.high)
                    Text("Extra high").tag(CodexSettings.Effort.xhigh)
                }
            }
            Text("Leave the model ID blank to use your local Codex model. Available models and effort levels depend on your Codex access.")
                .font(.callout)
                .foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("Save") {
                    onSave(CodexSettings(model: model, effort: effort))
                    dismiss()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 460)
    }
}
