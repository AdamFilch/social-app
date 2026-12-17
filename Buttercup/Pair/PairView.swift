import ButtercupKit
import SwiftUI

struct PairView: View {
    @Environment(SessionStore.self) private var session
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var invite: Invite?
    @State private var fetchFailed = false
    @State private var newCodeBusy = false
    @State private var newCodeFailed = false
    @State private var now = Date()
    @State private var code = ""
    @State private var showsSettings = false

    private var phase: PairCodeCard.Phase {
        guard let invite else { return fetchFailed ? .failed : .loading }
        return invite.expiresAt <= now && fetchFailed ? .expiredOffline : .ready
    }

    var body: some View {
        @Bindable var session = session
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(alignment: .firstTextBaseline))) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("Pair up")
                            .font(.largeTitle.weight(.heavy))
                            .foregroundStyle(Color("TextPrimary"))
                            .accessibilityAddTraits(.isHeader)
                        Doodle(name: "doodle-squiggle", width: 110, height: 14)
                    }
                    .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    SettingsAvatarButton()
                }
                Text("Show them your code, or enter theirs.")
                    .foregroundStyle(Color("TextSecondary"))
                if let ended = session.endedPartner {
                    EndedPairBanner(partner: ended, tint: session.endedTint) {
                        withAnimation(.easeOut(duration: 0.15)) { session.dismissEnded() }
                    }
                    .transition(.opacity)
                }
                PairCodeCard(invite: invite, phase: phase, now: now, newCodeBusy: newCodeBusy, newCodeFailed: newCodeFailed, onNewCode: newCode, onRetry: { Task { await load() } })
                HStack(spacing: 12) {
                    Rectangle().fill(Color("Divider")).frame(height: 1.5)
                    Text("or").font(.subheadline.bold()).foregroundStyle(Color("TextSecondary"))
                    Rectangle().fill(Color("Divider")).frame(height: 1.5)
                }
                .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 12) {
                    Text("Enter their code").font(.headline).accessibilityAddTraits(.isHeader)
                    InviteCodeField(text: $code) { raw in Task { await session.preview(raw) } }
                }
            }
            .padding(20)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Color("Background").ignoresSafeArea())
        .environment(\.openSettings) { showsSettings = true }
        .sheet(isPresented: $showsSettings) {
            SettingsView(paired: false)
                .presentationDetents([.medium, .large])
        }
        .sheet(item: $session.pendingPreview) { preview in
            PairConfirmSheet(
                preview: preview,
                busy: session.accepting,
                onPair: { Task { await session.acceptInvite(preview.code) } },
                onCancel: { session.pendingPreview = nil }
            )
        }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await tick()
                now = .now
                try? await Task.sleep(for: .seconds(2))
            }
        }
    }

    private func tick() async {
        guard !session.accepting else { return }
        if await session.isPaired() == true {
            await session.refresh()
            return
        }
        if invite.map({ $0.expiresAt.timeIntervalSinceNow < 300 }) ?? true {
            await load()
        }
    }

    @discardableResult
    private func load(new: Bool = false) async -> Bool {
        do {
            let fresh = try await session.invite(new: new)
            withAnimation(.easeOut(duration: 0.15)) { invite = fresh }
            fetchFailed = false
            now = .now
            return true
        } catch {
            fetchFailed = true
            return false
        }
    }

    private func newCode() {
        guard !newCodeBusy else { return }
        newCodeBusy = true
        Task {
            if await load(new: true) {
                newCodeFailed = false
            } else {
                newCodeFailed = true
                try? await Task.sleep(for: .seconds(4))
                newCodeFailed = false
            }
            newCodeBusy = false
        }
    }
}
