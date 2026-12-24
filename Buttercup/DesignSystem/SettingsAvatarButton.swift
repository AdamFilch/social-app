import ButtercupKit
import SwiftUI

extension EnvironmentValues {
    @Entry var showsSettings: Binding<Bool> = .constant(false)
}

struct SettingsAvatarButton: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.showsSettings) private var showsSettings

    var body: some View {
        Button { showsSettings.wrappedValue = true } label: {
            Avatar(profile: session.me, size: 36)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings, \(session.me?.displayName ?? "")")
    }
}
