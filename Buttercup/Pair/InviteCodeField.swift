import ButtercupKit
import SwiftUI

struct InviteCodeField: View {
    @Binding var text: String
    let onComplete: (String) -> Void
    @Environment(SessionStore.self) private var session
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var skipPreview: String?

    private var error: String? { session.inviteError }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 10)) : AnyLayout(HStackLayout(spacing: 10))) {
                TextField("", text: $text, prompt: Text("ABC-234").foregroundStyle(Color("TextSecondary").opacity(0.7)))
                    .font(.system(size: 22, weight: .heavy, design: .monospaced))
                    .tracking(22 * 0.06)
                    .textInputAutocapitalization(.characters)
                    .autocorrectionDisabled()
                    .keyboardType(.asciiCapable)
                    .submitLabel(.go)
                    .onSubmit { onComplete(text) }
                    .accessibilityLabel("Their code")
                    .padding(.horizontal, 20)
                    .padding(.trailing, session.previewing ? 24 : 0)
                    .frame(minHeight: 52)
                    .background(Color("Surface"), in: Capsule())
                    .overlay(alignment: .trailing) {
                        if session.previewing { ProgressView().padding(.trailing, 18) }
                    }
                    .overlay(Capsule().strokeBorder(Color(error == nil ? "Outline" : "Danger"), lineWidth: 2.5))
                PasteButton(payloadType: String.self) { strings in
                    guard let pasted = strings.first else { return }
                    Task { @MainActor in
                        if let code = InviteCode.parse(pasted) { enter(InviteCode.display(code)) } else { onComplete(pasted) }
                    }
                }
                .buttonBorderShape(.capsule)
                .frame(minHeight: 44)
            }
            if let error {
                Label(error, systemImage: "exclamationmark.circle")
                    .font(.subheadline.bold())
                    .foregroundStyle(Color("Danger"))
                    .padding(.leading, 8)
                    .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.15), value: error)
        .onChange(of: text) { old, new in
            let raw = normalize(new)
            let formatted = raw.count > 3 ? "\(raw.prefix(3))-\(raw.dropFirst(3))" : raw
            if formatted != new { text = formatted }
            if formatted != old {
                session.inviteError = nil
                if formatted == skipPreview {
                    skipPreview = nil
                } else if raw.count == 6, normalize(old).count < 6 {
                    onComplete(raw)
                }
            }
        }
        .onChange(of: session.prefill, initial: true) { _, new in
            guard let new else { return }
            session.prefill = nil
            enter(new)
        }
        .onChange(of: error) { _, new in
            if let new { AccessibilityNotification.Announcement(new).post() }
        }
        .sensoryFeedback(.error, trigger: error) { _, new in new != nil }
    }

    private func enter(_ display: String) {
        if text != display {
            skipPreview = display
            text = display
        }
        onComplete(display)
    }

    private func normalize(_ input: String) -> String {
        if let code = InviteCode.parse(input) { return code }
        return String(input.filter { $0.isASCII && ($0.isLetter || $0.isNumber) }.uppercased().prefix(6))
    }
}
