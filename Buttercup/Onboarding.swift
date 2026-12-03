import ButtercupKit
import SwiftUI

struct NameView: View {
    @Environment(SessionStore.self) private var session
    @State private var name = ""
    @State private var tint = SessionStore.tints[0]
    @State private var fromApple = false
    @State private var saving = false
    @State private var error: String?
    @FocusState private var focused: Bool

    private var trimmed: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                VStack(alignment: .leading, spacing: 8) {
                    Text("Your name").font(.largeTitle.weight(.heavy))
                    Doodle(name: "doodle-squiggle", width: 110, height: 14)
                    Text("This is what they'll see on calls and notes.").foregroundStyle(Color("TextSecondary"))
                }
                HStack(spacing: 12) {
                    Avatar(name: trimmed, tint: tint, size: 56)
                    TextField("Your name", text: $name)
                        .font(.system(size: 17, weight: .semibold))
                        .textContentType(.givenName)
                        .submitLabel(.continue)
                        .focused($focused)
                        .onSubmit(save)
                        .padding(.horizontal, 20)
                        .frame(height: 52)
                        .background(Color("Surface"), in: Capsule())
                        .overlay(Capsule().strokeBorder(Color("Outline"), lineWidth: 2.5))
                }
                if fromApple {
                    Text("From your Apple ID. Change it if you like.")
                        .font(.subheadline)
                        .foregroundStyle(Color("TextSecondary"))
                }
                Text("Your colour").font(.headline)
                ColourDots(colours: SessionStore.tints, selection: $tint, colour: { Color($0) }, name: { String($0.dropFirst("NotePaper".count)) })
                    .padding(.horizontal, -16)
                Button(action: save) {
                    Group {
                        if saving { ProgressView() } else { Text("Continue") }
                    }
                    .frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(height: 56, sticker: true))
                .disabled(trimmed.isEmpty || saving)
                if let error {
                    Label(error, systemImage: "exclamationmark.circle")
                        .font(.footnote)
                        .foregroundStyle(Color("Danger"))
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.never)
        .background(Color("Background").ignoresSafeArea())
        .onChange(of: name) { _, new in
            if new.count > 30 { name = String(new.prefix(30)) }
        }
        .onAppear {
            if let given = session.appleGivenName, !given.isEmpty {
                name = String(given.prefix(30))
                fromApple = true
            }
            focused = true
        }
        .sensoryFeedback(.error, trigger: error) { _, new in new != nil }
    }

    private func save() {
        guard !trimmed.isEmpty, !saving else { return }
        saving = true
        error = nil
        Task {
            do { try await session.saveName(trimmed, tint: tint) } catch { self.error = "Couldn't save your name. Try again" }
            saving = false
        }
    }
}

struct PairView: View {
    @Environment(SessionStore.self) private var session
    @State private var inviteCode: String?
    @State private var pasted = ""

    var body: some View {
        Form {
            Section("Invite your partner") {
                if let inviteCode, let url = URL(string: "buttercup://invite/\(inviteCode)") {
                    ShareLink("Invite", item: url, message: Text("Pair with me on buttercup"))
                    Text(inviteCode)
                        .font(.body.monospaced())
                        .textSelection(.enabled)
                } else {
                    ProgressView()
                }
            }
            Section("Or paste their code") {
                TextField("Code", text: $pasted)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Pair") { Task { await session.acceptInvite(pasted.trimmingCharacters(in: .whitespacesAndNewlines)) } }
                    .disabled(pasted.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
            if let error = session.inviteError {
                Text(error).foregroundStyle(Color("Danger"))
            }
            Section {
                Button("Sign out", role: .destructive) { Task { await session.signOut() } }
            }
        }
        .sensoryFeedback(.error, trigger: session.inviteError) { _, new in new != nil }
        .task { inviteCode = try? await session.createInvite() }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(5))
                await session.refresh()
            }
        }
    }
}
