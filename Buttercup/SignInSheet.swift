import AuthenticationServices
import ButtercupKit
import CryptoKit
import SwiftUI

struct SignedOutView: View {
    @State private var showSheet = false
    @State private var givenName: String?

    var body: some View {
        WelcomeView { showSheet = true }
            .sheet(isPresented: $showSheet) { SignInSheet(givenName: $givenName) }
    }
}

struct SignInSheet: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var nonce = ""
    @State private var busy = false
    @State private var error: String?
    @State private var errorCount = 0
    @Binding var givenName: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("Sign in to buttercup").font(.headline)
                Spacer()
                Button("Cancel") { dismiss() }
                    .foregroundStyle(Color("TextPrimary"))
                    .disabled(busy)
            }
            SignInWithAppleButton(.signIn) { request in
                nonce = Self.randomNonce()
                request.requestedScopes = [.fullName, .email]
                request.nonce = SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined()
            } onCompletion: { result in
                handle(result)
            }
            .signInWithAppleButtonStyle(colorScheme == .dark ? .white : .black)
            .frame(height: 56)
            .clipShape(Capsule())
            .disabled(busy)
            .opacity(busy ? 0.4 : 1)
            Group {
                if busy {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let error {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Color("Danger"))
                } else {
                    Text("We only use your name. You can hide your email.").foregroundStyle(Color("TextSecondary"))
                }
            }
            .font(.footnote)
            #if DEBUG
                DebugSeedBox(busy: busy) { email in
                    run("Couldn't sign in. Is the local stack running?") {
                        try await session.signIn(email: email, password: "password")
                    }
                }
            #endif
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationDetents([detent])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .presentationBackground(Color("Surface"))
        .interactiveDismissDisabled(busy)
        .sensoryFeedback(.error, trigger: errorCount)
    }

    private var detent: PresentationDetent {
        if typeSize.isAccessibilitySize { return .large }
        #if DEBUG
            return .height(520)
        #else
            return .height(260)
        #endif
    }

    private func handle(_ result: Result<ASAuthorization, Error>) {
        let message = "Couldn't sign in with Apple. Try again"
        switch result {
        case let .failure(failure):
            if (failure as? ASAuthorizationError)?.code == .canceled { return }
            fail(message)
        case let .success(authorization):
            guard let credential = authorization.credential as? ASAuthorizationAppleIDCredential,
                  let token = credential.identityToken.flatMap({ String(data: $0, encoding: .utf8) })
            else {
                return fail(message)
            }
            givenName = credential.fullName?.givenName ?? givenName
            run(message) {
                try await session.signInWithApple(idToken: token, nonce: nonce, givenName: givenName)
            }
        }
    }

    private func run(_ message: String, _ action: @escaping () async throws -> Void) {
        busy = true
        error = nil
        Task {
            do { try await action() } catch { fail(message) }
            busy = false
        }
    }

    private func fail(_ message: String) {
        error = message
        errorCount += 1
    }

    private static func randomNonce() -> String {
        String((0 ..< 32).map { _ in "0123456789abcdefghijklmnopqrstuvwxyz".randomElement()! })
    }
}

#if DEBUG
    private struct DebugSeedBox: View {
        @Environment(\.dynamicTypeSize) private var typeSize
        let busy: Bool
        let signIn: (String) -> Void

        private static let seeds = [
            ("1A", "Adam", "Paired with 1B", "adam@example.com"),
            ("1B", "Partner", "Paired with 1A", "partner@example.com"),
            ("2A", "Test 2A", "Paired with 2B", "2a@example.com"),
            ("2B", "Test 2B", "Paired with 2A", "2b@example.com"),
            ("3A", "Stranger", "Unpaired", "stranger@example.com"),
            ("3B", "Test 3B", "Unpaired", "3b@example.com"),
        ]

        private var host: String {
            let url = URL(string: Bundle.main.infoDictionary?["SUPABASE_URL"] as? String ?? "")
            return [url?.host(), url?.port.map(String.init)].compactMap(\.self).joined(separator: ":")
        }

        var body: some View {
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    Label("Debug build only", systemImage: "ladybug")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(Color("Danger"))
                    Spacer()
                    Text(host)
                        .font(.footnote.monospaced())
                        .foregroundStyle(Color("TextSecondary"))
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: typeSize.isAccessibilitySize ? 1 : 2), spacing: 8) {
                    ForEach(Self.seeds, id: \.0) { label, name, state, email in
                        Button {
                            signIn(email)
                        } label: {
                            HStack(spacing: 8) {
                                Text(label)
                                    .font(.footnote.monospaced().bold())
                                    .frame(width: 40, height: 40)
                                    .overlay(Circle().strokeBorder(Color("Outline"), lineWidth: 2))
                                VStack(alignment: .leading, spacing: 0) {
                                    Text(name).font(.subheadline.weight(.heavy))
                                    Text(state).font(.footnote).foregroundStyle(Color("TextSecondary"))
                                }
                                .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .foregroundStyle(Color("TextPrimary"))
                            .padding(.horizontal, 6)
                            .frame(minHeight: 52)
                            .background(Color("Background"), in: Capsule())
                            .overlay(Capsule().strokeBorder(Color("Outline"), lineWidth: 2))
                        }
                        .buttonStyle(PressableButtonStyle())
                        .disabled(busy)
                    }
                }
            }
            .padding(14)
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color("Danger"), style: StrokeStyle(lineWidth: 2.5, dash: [6, 4])))
        }
    }
#endif
