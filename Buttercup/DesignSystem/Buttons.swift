import SwiftUI

struct PressableButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .overlay {
                Capsule()
                    .fill(Color("TextPrimary").opacity(configuration.isPressed ? 0.06 : 0))
                    .allowsHitTesting(false)
            }
            .animation(.easeOut(duration: 0.1), value: configuration.isPressed)
    }
}

struct PillButtonStyle: ButtonStyle {
    enum Kind { case primary, secondary }
    enum Size { case regular, small }

    var kind: Kind = .primary
    var size: Size = .regular
    var height: CGFloat = 52
    var sticker = false
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        let primary = kind == .primary
        let pressed = configuration.isPressed
        let small = size == .small
        configuration.label
            .font(small ? .subheadline.bold() : .headline)
            .foregroundStyle(Color(primary ? "OnAccent" : "TextPrimary"))
            .padding(.leading, small ? 12 : 20)
            .padding(.trailing, small ? 14 : 20)
            .frame(minWidth: small ? nil : 84, minHeight: small ? 40 : height)
            .background {
                Capsule()
                    .fill(Color(primary ? "Accent" : "Surface"))
                    .overlay {
                        Capsule().fill(Color(primary ? "OnAccent" : "TextPrimary").opacity(pressed ? (primary ? 0.12 : 0.06) : 0))
                    }
            }
            .overlay(Capsule().strokeBorder(Color("Outline"), lineWidth: small ? 2 : 2.5))
            .background {
                if sticker, isEnabled {
                    Capsule()
                        .fill(Color("Outline"))
                        .offset(x: pressed ? 0 : 3, y: pressed ? 0 : 3)
                }
            }
            .padding(.vertical, small ? 2 : 0)
            .contentShape(small ? AnyShape(.rect) : AnyShape(Capsule()))
            .opacity(isEnabled ? 1 : 0.4)
            .animation(.easeOut(duration: 0.1), value: pressed)
    }
}

struct IconCircleButton: View {
    enum Style { case plain, accent }

    let symbol: String
    let label: String
    var style: Style = .plain
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 20, weight: .semibold))
                .foregroundStyle(Color(style == .plain ? "TextPrimary" : "OnAccent"))
                .frame(width: 44, height: 44)
                .background(Circle().fill(Color(style == .plain ? "Background" : "Accent")))
                .overlay(Circle().strokeBorder(Color("Outline"), lineWidth: style == .plain ? 2 : 2.5))
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}

struct CallControlButton: View {
    enum Style { case frosted, active, end }

    let symbol: String
    let label: String
    var style = Style.frosted
    var size: CGFloat = 56
    var tint = Color("TextPrimary")
    let action: () -> Void
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: size >= 72 ? 30 : size == 56 ? 26 : 22, weight: .semibold))
                .foregroundStyle(style == .frosted ? tint : Color(style == .active ? "OnAccent" : "OnDanger"))
                .frame(width: size, height: size)
                .background {
                    switch style {
                    case .frosted: Frost(shape: Circle())
                    case .active: Circle().fill(Color("Accent"))
                    case .end: Circle().fill(Color("Danger"))
                    }
                }
                .contentShape(Circle())
        }
        .buttonStyle(PressableButtonStyle())
        .opacity(isEnabled ? 1 : 0.4)
        .accessibilityLabel(label)
    }
}
