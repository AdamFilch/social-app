import SwiftUI

struct SplashView: View {
    @State private var showSpinner = false

    var body: some View {
        ZStack {
            Color("Background")
            Doodle(name: "doodle-flower", size: 96)
                .overlay(alignment: .bottom) {
                    ProgressView()
                        .tint(Color("TextSecondary"))
                        .accessibilityLabel("Loading")
                        .opacity(showSpinner ? 1 : 0)
                        .accessibilityHidden(!showSpinner)
                        .offset(y: 32 + 20)
                        .animation(.easeOut(duration: 0.15), value: showSpinner)
                }
        }
        .ignoresSafeArea()
        .task {
            try? await Task.sleep(for: .seconds(1))
            showSpinner = true
        }
    }
}

struct WelcomeView: View {
    let onStart: () -> Void
    @ScaledMetric(relativeTo: .largeTitle) private var wordmarkSize = 44

    var body: some View {
        VStack(spacing: 0) {
            Spacer()
            VStack(spacing: 16) {
                Doodle(name: "doodle-flower", size: 96)
                Text("buttercup")
                    .font(.system(size: wordmarkSize, weight: .heavy))
                    .accessibilityAddTraits(.isHeader)
                Text("Calls, notes and sounds, just for the two of you.")
                    .foregroundStyle(Color("TextSecondary"))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            Spacer()
            Spacer()
            VStack(spacing: 16) {
                Button(action: onStart) {
                    Text("Get started").frame(maxWidth: .infinity)
                }
                .buttonStyle(PillButtonStyle(height: 56, sticker: true))
                Text("You'll sign in with Apple, then pair with your person.")
                    .font(.footnote)
                    .foregroundStyle(Color("TextSecondary"))
                    .multilineTextAlignment(.center)
            }
            .padding(.horizontal, 20)
            .padding(.bottom, 16)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color("Background").ignoresSafeArea())
    }
}

#Preview { WelcomeView {} }
#Preview { SplashView() }
