import ButtercupKit
import SwiftUI

struct OutgoingView: View {
    @Environment(SessionStore.self) private var session
    @Environment(CallStore.self) private var calls
    @Environment(CallKitController.self) private var callKit
    @State private var lastIsVideo = false

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            Avatar(profile: session.partner, size: 128)
            Text("Calling \(session.partner?.displayName ?? "")…")
                .font(.title.weight(.heavy))
                .foregroundStyle(Color("TextPrimary"))
                .lineLimit(1)
                .minimumScaleFactor(0.7)
                .padding(.top, 20)
            Text(calls.call?.isVideo ?? lastIsVideo ? "Video call" : "Audio call")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color("TextSecondary"))
                .padding(.top, 6)
            Spacer()
            Spacer()
            VStack(spacing: 8) {
                CallControlButton(symbol: "phone.down.fill", label: "Cancel", style: .end, size: 72) {
                    callKit.end()
                }
                Text("Cancel")
                    .font(.caption.bold())
                    .foregroundStyle(Color("TextPrimary"))
                    .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                    .accessibilityHidden(true)
            }
            .padding(.bottom, 32)
        }
        .padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("Background"))
        .environment(\.colorScheme, .dark)
        .preferredColorScheme(.dark)
        .onChange(of: calls.call?.isVideo, initial: true) { _, new in
            if let new { lastIsVideo = new }
        }
    }
}
