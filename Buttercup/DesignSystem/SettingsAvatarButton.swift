import ButtercupKit
import SwiftUI

struct SettingsAvatarButton: View {
    @Environment(SessionStore.self) private var session
    @State private var showsSettings = false

    var body: some View {
        Button {
            showsSettings = true
        } label: {
            Avatar(profile: session.me, size: 36)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings, \(session.me?.displayName ?? "")")
        .sheet(isPresented: $showsSettings) {
            SettingsView(paired: session.state == .ready)
                .presentationDetents([.medium, .large])
        }
    }
}
