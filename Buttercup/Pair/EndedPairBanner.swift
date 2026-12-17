import ButtercupKit
import SwiftUI

struct EndedPairBanner: View {
    let partner: Profile
    let tint: String?
    let onDismiss: () -> Void

    private var message: String {
        "Your notes, sounds and calls with \(partner.displayName) are hidden. "
            + "Pair with \(partner.displayName) again within 7 days to get them back."
    }

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            Avatar(name: partner.displayName, tint: tint, size: 40)
            VStack(alignment: .leading, spacing: 4) {
                Text("\(partner.displayName) ended your pair").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(Color("TextSecondary"))
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .accessibilityElement(children: .combine)
            .accessibilityAction(named: "Dismiss", onDismiss)
            IconCircleButton(symbol: "xmark", label: "Dismiss", action: onDismiss)
        }
        .padding(EdgeInsets(top: 14, leading: 14, bottom: 14, trailing: 10))
        .background(Color("Surface"), in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color("Outline"), lineWidth: 2.5))
    }
}
