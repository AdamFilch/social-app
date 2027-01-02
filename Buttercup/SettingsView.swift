import ButtercupKit
import SwiftUI

struct SettingsView: View {
    @Environment(SessionStore.self) private var session
    @Environment(CallStore.self) private var calls
    @Environment(NotesStore.self) private var notes
    @Environment(\.dismiss) private var dismiss
    @AppStorage("appearance") private var appearance = "system"
    let paired: Bool
    @State private var confirmsLeave = false
    @State private var leaving = false
    @State private var leaveFailed = false
    @State private var leaveName = ""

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
                Section {
                    if paired, let partner = session.partner {
                        LabeledContent("Paired with \(partner.displayName)") {
                            if let pairedAt = session.pairedAt {
                                Text("Since \(pairedAt.formatted(Calendar.current.isDate(pairedAt, equalTo: .now, toGranularity: .year) ? .dateTime.day().month(.abbreviated) : .dateTime.day().month(.abbreviated).year()))")
                            }
                        }
                    }
                    if paired {
                        Button("Leave pair", role: .destructive) {
                            leaveFailed = false
                            leaveName = session.partner?.displayName ?? ""
                            confirmsLeave = true
                        }
                        .disabled(!notes.outbox.isOnline || session.signingOut)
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
                } header: {
                    Text("Account")
                } footer: {
                    if paired, !notes.outbox.isOnline { Text("Leaving needs a connection") }
                }
            }
            .overlay {
                DialogCard(isPresented: Binding(get: { confirmsLeave }, set: { if !leaving { confirmsLeave = $0 } })) {
                    Text("Leave your pair with \(leaveName)?").font(.title3.weight(.heavy))
                    Text(
                        "You'll both lose access to your notes, sounds and calls. "
                            + "Pair with \(leaveName) again within 7 days to get them back."
                    )
                    if leaveFailed {
                        Text("Couldn't leave. Check your connection and try again")
                            .font(.subheadline)
                            .foregroundStyle(Color("Danger"))
                    }
                    HStack(spacing: 12) {
                        Button("Cancel") { confirmsLeave = false }
                        Button(action: leave) {
                            Group {
                                if leaving {
                                    ProgressView()
                                } else {
                                    Label("Leave pair", systemImage: "heart.slash")
                                }
                            }
                            .foregroundStyle(Color("Danger"))
                        }
                    }
                    .buttonStyle(PillButtonStyle(kind: .secondary, height: 52))
                    .disabled(leaving)
                }
            }
            .sensoryFeedback(.error, trigger: leaveFailed) { _, new in new }
            .interactiveDismissDisabled(leaving)
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .disabled(leaving)
                }
            }
        }
    }

    private func leave() {
        leaving = true
        leaveFailed = false
        Task {
            if calls.phase != .idle { await calls.end() }
            do {
                try await session.leavePair()
                confirmsLeave = false
            } catch {
                leaveFailed = true
            }
            leaving = false
        }
    }
}
