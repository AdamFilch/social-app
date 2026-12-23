import ButtercupKit
import SwiftUI

struct PairConfirmSheet: View {
    let preview: InvitePreview
    let busy: Bool
    let onPair: () -> Void
    let onCancel: () -> Void
    @State private var height: CGFloat = 360
    @AccessibilityFocusState private var titleFocused: Bool

    var body: some View {
        VStack(spacing: 12) {
            Avatar(name: preview.inviterName, tint: preview.inviterTint ?? "NotePaperYellow", size: 72)
                .accessibilityHidden(true)
            Text("Pair with \(preview.inviterName)?")
                .font(.title2.weight(.heavy))
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
            Text("You'll share calls, notes and sounds with \(preview.inviterName).")
            Text("Code \(InviteCode.display(preview.code))")
                .font(.subheadline.monospaced())
                .foregroundStyle(Color("TextSecondary"))
            Button(action: onPair) {
                Group {
                    if busy { ProgressView() } else { Text("Pair") }
                }
                .frame(maxWidth: .infinity)
            }
            .buttonStyle(PillButtonStyle(height: 56, sticker: true))
            .disabled(busy)
            .padding(.top, 8)
            Button("Cancel", action: onCancel)
                .font(.headline)
                .foregroundStyle(Color("TextPrimary"))
                .frame(minHeight: 44)
                .disabled(busy)
        }
        .multilineTextAlignment(.center)
        .padding(24)
        .fixedSize(horizontal: false, vertical: true)
        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        .presentationDetents([.height(height)])
        .presentationBackground(Color("Surface"))
        .presentationCornerRadius(28)
        .presentationDragIndicator(.visible)
        .interactiveDismissDisabled(busy)
        .onAppear { titleFocused = true }
    }
}
