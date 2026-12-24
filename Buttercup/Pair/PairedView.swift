import ButtercupKit
import SwiftUI

struct PairedView: View {
    let me: Profile
    let partner: Profile
    let tints: (me: String?, partner: String?)
    let restored: Bool
    let onDone: () -> Void
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver

    private var subtitle: String {
        let names = "\(me.displayName) and \(partner.displayName)"
        return restored ? "\(names), back together. Your notes and calls are back." : names
    }

    var body: some View {
        ZStack {
            Color("Background").ignoresSafeArea()
            VStack(spacing: 16) {
                HStack(spacing: -24) {
                    Avatar(name: me.displayName, tint: tints.me, size: 112)
                    Avatar(name: partner.displayName, tint: tints.partner, size: 112).zIndex(1)
                }
                Text("You're paired!").font(.largeTitle.weight(.heavy))
                Text(subtitle)
                    .font(.title3)
                    .foregroundStyle(Color("TextSecondary"))
                    .multilineTextAlignment(.center)
                Doodle(name: "doodle-flower", size: 34)
            }
            .padding(.horizontal, 24)
            .accessibilityHidden(true)
            VStack {
                Spacer()
                Text("Tap to continue")
                    .font(.subheadline)
                    .foregroundStyle(Color("TextSecondary"))
                    .padding(.bottom, 52)
            }
            .accessibilityHidden(true)
        }
        .contentShape(.rect)
        .onTapGesture(perform: onDone)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("You're paired with \(partner.displayName)" + (restored ? ". Your notes and calls are back" : ""))
        .accessibilityHint("Double-tap to continue")
        .accessibilityAddTraits([.isButton, .isModal])
        .accessibilityAction(.default, onDone)
        .task(id: voiceOver) {
            guard !voiceOver else { return }
            try? await Task.sleep(for: .seconds(3))
            if !Task.isCancelled { onDone() }
        }
    }
}
