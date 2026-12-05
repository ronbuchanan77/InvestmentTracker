import LedgerCore
import SwiftUI

/// Settings window (⌘,): portal capture settings, stored in the ledger like the web app does.
struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @State private var tolerance = ""
    @State private var ron = ""
    @State private var mel = ""
    @State private var message: String?
    @State private var error: String?

    var body: some View {
        Form {
            Section {
                TextField("Sun Life sum check tolerance", text: $tolerance)
                    .monospacedDigit()
                TextField("Ron's name as shown on Aligned", text: $ron)
                TextField("Mel's name as shown on Aligned", text: $mel)
            } header: {
                Text("Portal capture")
            } footer: {
                Text("The tolerance is how far Sun Life's accounts may differ from its page total. Holder names are matched on the Aligned page to assign Ron or Mel, and are redacted from diagnostics files.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let error { Text(error).foregroundStyle(Theme.bad) }
            HStack {
                if let message { Text(message).foregroundStyle(.secondary) }
                Spacer()
                Button("Save", action: save).keyboardShortcut(.defaultAction)
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .onAppear(perform: load)
    }

    private func load() {
        guard let cfg = model.attempt({ try $0.captureConfig() }) else { return }
        tolerance = Fmt.money(Int64(cfg.toleranceCents))
        ron = cfg.names["Ron"] ?? ""
        mel = cfg.names["Mel"] ?? ""
    }

    private func save() {
        message = nil
        guard let cents = Fmt.parseCents(tolerance) else { error = "Enter the tolerance as dollars, for example 0.05."; return }
        guard cents <= 100_000 else { error = "Tolerance must be between $0.00 and $1,000.00."; return }
        guard let ledger = model.ledger else { return }
        do {
            try ledger.saveSettings(toleranceCents: Int(cents), holderRon: ron, holderMel: mel)
            error = nil
            load()
            message = "Saved."
        } catch { self.error = error.localizedDescription }
    }
}
