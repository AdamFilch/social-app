import ButtercupKit
import SwiftUI

struct SettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "system"
    let paired: Bool

    var body: some View {
        NavigationStack {
            Form {
                Section("Appearance") {
                    Picker("Appearance", selection: $appearance) {
                        Text("System").tag("system")
                        Text("Light").tag("light")
                        Text("Dark").tag("dark")
                    }
                    .pickerStyle(.segmented)
                }
                Section("Account") {
                    if paired, let partner = session.partner {
                        LabeledContent("Paired with \(partner.displayName)") {
                            if let pairedAt = session.pairedAt {
                                Text("Since \(pairedAt.formatted(Calendar.current.isDate(pairedAt, equalTo: .now, toGranularity: .year) ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year()))")
                            }
                        }
                    }
                    Button(role: .destructive) {
                        Task { await session.signOut() }
                    } label: {
                        HStack {
                            Text("Sign out")
                            Spacer()
                            if session.signingOut { ProgressView() }
                        }
                    }
                    .disabled(session.signingOut)
                }
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
    }
}
