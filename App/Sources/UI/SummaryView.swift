import SwiftUI

/// The run summary (FR-14), shareable as text so results can be compared between scans.
struct SummaryView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var confirmingReset = false

    var body: some View {
        NavigationStack {
            List {
                Section {
                    Text(model.reportText)
                        .font(.footnote.monospaced())
                        .textSelection(.enabled)
                }
                Section {
                    ShareLink("Share summary", item: model.reportText)
                }
                Section {
                    Button("Ask the model again for every photo", role: .destructive) {
                        confirmingReset = true
                    }
                    .disabled(model.isScanning)
                } footer: {
                    Text("Forgets the model's verdicts for photos you have not decided on. Your decisions stay. The next scan analyzes those photos again.")
                }
            }
            .navigationTitle("Summary")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .confirmationDialog(
                "Forget the model's verdicts?", isPresented: $confirmingReset, titleVisibility: .visible
            ) {
                Button("Forget verdicts", role: .destructive) { model.resetVerdicts() }
            }
        }
    }
}
