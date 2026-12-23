import ButtercupKit
import SwiftUI

extension EnvironmentValues {
    @Entry var openSettings: () -> Void = {}
}

struct SettingsAvatarButton: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.openSettings) private var openSettings

    var body: some View {
        Button(action: openSettings) {
            Avatar(profile: session.me, size: 36)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Settings, \(session.me?.displayName ?? "")")
    }
}
