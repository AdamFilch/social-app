import ButtercupKit
import SwiftUI

private let avatarInk = Color(red: 0x1E / 255, green: 0x2A / 255, blue: 0x1A / 255)

struct Avatar: View {
    let name: String
    let tint: String?
    var size: CGFloat = 64

    init(name: String, tint: String?, size: CGFloat = 64) {
        self.name = name
        self.tint = tint
        self.size = size
    }

    init(profile: Profile?, size: CGFloat = 64) {
        self.init(name: profile?.displayName ?? "", tint: profile?.avatarTint, size: size)
    }

    var body: some View {
        Text(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1).uppercased())
            .font(.system(size: size * 0.42, weight: .heavy))
            .foregroundStyle(avatarInk)
            .frame(width: size, height: size)
            .background(Color(tint ?? "NotePaperYellow"), in: .circle)
            .overlay(Circle().strokeBorder(Color("Outline"), lineWidth: size < 40 ? 2 : 2.5))
    }
}

#Preview {
    HStack {
        ForEach([36, 40, 56, 72, 112], id: \.self) { Avatar(name: " sam", tint: "NotePaperPink", size: CGFloat($0)) }
        Avatar(name: "", tint: nil, size: 56)
    }
}
