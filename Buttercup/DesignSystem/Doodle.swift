import SwiftUI

struct Doodle: View {
    let name: String
    var width: CGFloat = 34
    var height: CGFloat = 34

    init(name: String, size: CGFloat = 34) {
        self.init(name: name, width: size, height: size)
    }

    init(name: String, width: CGFloat, height: CGFloat) {
        self.name = name
        self.width = width
        self.height = height
    }

    var body: some View {
        Image(name)
            .resizable()
            .scaledToFit()
            .frame(width: width, height: height)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

#Preview {
    VStack(spacing: 20) {
        Doodle(name: "doodle-flower")
        Doodle(name: "doodle-squiggle", width: 110, height: 14)
    }
    .padding()
    .background(Color("Surface"))
}
