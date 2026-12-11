import ButtercupKit
import SwiftUI

struct IncomingSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(CallStore.self) private var calls

    @State private var lastIsVideo = false

    private var isVideo: Bool { calls.call?.isVideo ?? lastIsVideo }

    var body: some View {
        ViewThatFits(in: .vertical) {
            content
            ScrollView { content }
        }
        .presentationDetents([.medium])
        .presentationCornerRadius(28)
        .presentationBackground(Color("Surface"))
        .presentationDragIndicator(.hidden)
        .interactiveDismissDisabled()
        .onChange(of: calls.call?.isVideo, initial: true) { _, new in
            if let new { lastIsVideo = new }
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            Avatar(profile: session.partner, size: 88)
            Text("\(session.partner?.displayName ?? "") is calling")
                .font(.title2.weight(.heavy))
                .foregroundStyle(Color("TextPrimary"))
                .multilineTextAlignment(.center)
                .padding(.top, 14)
            Text(isVideo ? "Video call" : "Audio call")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(Color("TextSecondary"))
                .padding(.top, 4)
            HStack(spacing: 56) {
                captioned("Decline") {
                    CallControlButton(symbol: "phone.down.fill", label: "Decline", style: .end, size: 72) {
                        Task { await calls.end() }
                    }
                }
                captioned("Answer") {
                    CallControlButton(
                        symbol: isVideo ? "video.fill" : "phone.fill",
                        label: "Answer",
                        style: .active,
                        size: 72
                    ) {
                        Task { await calls.answer() }
                    }
                }
            }
            .padding(.top, 24)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
    }

    private func captioned(_ caption: String, @ViewBuilder button: () -> some View) -> some View {
        VStack(spacing: 8) {
            button()
            Text(caption)
                .font(.caption.bold())
                .foregroundStyle(Color("TextPrimary"))
                .dynamicTypeSize(...DynamicTypeSize.accessibility1)
                .accessibilityHidden(true)
        }
    }
}
