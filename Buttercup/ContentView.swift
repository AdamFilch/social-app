import ButtercupKit
import SwiftUI

enum AppTab: CaseIterable {
    case calling, notes, sounds, hobbies

    var title: String {
        switch self {
        case .calling: "Calling"
        case .notes: "Notes"
        case .sounds: "Sounds"
        case .hobbies: "Hobbies"
        }
    }

    var systemImage: String {
        switch self {
        case .calling: "phone"
        case .notes: "note.text"
        case .sounds: "speaker.wave.2"
        case .hobbies: "star"
        }
    }
}

struct ContentView: View {
    @Environment(SessionStore.self) private var session
    @Environment(CallStore.self) private var calls
    @Environment(NotesStore.self) private var notes
    @Environment(SoundsStore.self) private var sounds
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var notesChanged = 0
    @State private var soundsChanged = 0
    @State private var selection: AppTab = .calling
    @State private var toast: NoteSendResult?
    @State private var toastCount = 0
    @State private var openNotes: OpenNotes?
    @State private var showsSettings = false

    var body: some View {
        TabView(selection: $selection) {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Tab(value: tab) {
                    Group {
                        switch tab {
                        case .calling:
                            CallingView(onSent: showToast, open: $openNotes, notesChanged: notesChanged)
                        case .notes:
                            NotesTab(onSent: showToast, open: $openNotes, notesChanged: notesChanged)
                        case .sounds:
                            SoundsTab(soundsChanged: soundsChanged)
                        case .hobbies:
                            VStack {
                                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())) {
                                    Text(tab.title)
                                        .font(.largeTitle.weight(.heavy))
                                        .foregroundStyle(Color("TextPrimary"))
                                        .accessibilityAddTraits(.isHeader)
                                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                                    SettingsAvatarButton()
                                }
                                Spacer()
                            }
                            .padding(.horizontal, 20)
                            .padding(.top, 4)
                            .background(Color("Background"))
                        }
                    }
                    .toolbar(.hidden, for: .tabBar)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                NoteToast(
                    message: toastMessage(toast),
                    symbol: toast == .online ? "checkmark" : "wifi.slash"
                )
                .padding(.bottom, 12)
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { self.toast = nil } }
                .transition(.opacity)
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            TabBar(selection: $selection)
        }
        .overlay {
            @Bindable var session = session
            DialogCard(isPresented: $session.linkWhilePaired) {
                Text("You're paired with \(session.partner?.displayName ?? "")").font(.title3.weight(.heavy))
                Text("Leave the pair in Settings first.")
                HStack(spacing: 12) {
                    Button("Not now") { session.linkWhilePaired = false }
                    Button("Open Settings") {
                        session.linkWhilePaired = false
                        showsSettings = true
                    }
                }
                .buttonStyle(PillButtonStyle(kind: .secondary, height: 52))
            }
        }
        .environment(\.openSettings) { showsSettings = true }
        .sheet(isPresented: $showsSettings) {
            SettingsView(paired: session.state == .ready)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: calls.phase) { _, phase in
            if phase == .incoming { showsSettings = false }
        }
        .accessibilityHidden(openNotes != nil)
        .overlay {
            DialogCard(isPresented: Binding(get: { openNotes != nil }, set: { if !$0 { openNotes = nil } })) {
                if let open = openNotes {
                    NoteDialog(
                        notes: open.notes,
                        current: Binding(get: { openNotes?.current ?? open.current }, set: { openNotes?.current = $0 })
                    ) { openNotes = nil }
                }
            }
        }
        .sensoryFeedback(.success, trigger: toastCount)
        .task(id: toastCount) {
            guard toast != nil else { return }
            try? await Task.sleep(for: .seconds(2.65))
            withAnimation(.easeOut(duration: 0.2)) { toast = nil }
        }
        .accessibilityHidden(calls.showsCallScreen)
        .overlay {
            if calls.showsCallScreen {
                ZStack {
                    Color.black.ignoresSafeArea()
                    if calls.phase == .outgoing { OutgoingView() } else { InCallView() }
                }
                .accessibilityAddTraits(.isModal)
                .transition(.opacity)
            }
        }
        .animation(.easeOut(duration: 0.2), value: calls.phase)
        .sheet(isPresented: .constant(calls.phase == .incoming)) { IncomingSheet() }
        .alert(failureMessage, isPresented: Binding(get: { calls.failure != nil }, set: { if !$0 { calls.failure = nil } })) {}
        .sensoryFeedback(.success, trigger: calls.connectedAt) { _, new in new != nil }
        .sensoryFeedback(.error, trigger: calls.failure) { _, new in new != nil }
        .task { await calls.listen() }
        .task { for await _ in notes.changes() { notesChanged += 1 } }
        .task { for await _ in sounds.changes() { soundsChanged += 1 } }
    }

    private func toastMessage(_ result: NoteSendResult) -> String {
        result == .online ? "Sent to \(session.partner?.displayName ?? "")" : "Sends when you're back online"
    }

    private func showToast(_ result: NoteSendResult) {
        withAnimation(.easeOut(duration: 0.15)) { toast = result }
        toastCount += 1
        AccessibilityNotification.Announcement(toastMessage(result)).post()
    }

    private var failureMessage: String {
        let name = session.partner?.displayName ?? ""
        return calls.failure == .busy ? "\(name) is on another call" : "Couldn't reach \(name). Try again"
    }
}

struct TabBar: View {
    @Binding var selection: AppTab

    var body: some View {
        HStack {
            ForEach(AppTab.allCases, id: \.self) { tab in
                Button {
                    selection = tab
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: tab.systemImage)
                            .font(.system(size: 20))
                            .symbolVariant(selection == tab ? .fill : .none)
                        Text(tab.title)
                            .font(.caption2)
                            .lineLimit(1)
                    }
                    .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
                    .accessibilityShowsLargeContentViewer()
                    .frame(maxWidth: .infinity)
                    .contentShape(Rectangle())
                    .foregroundStyle(selection == tab ? Color.primary : Color.secondary)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.top, 8)
        .background(.bar)
        .animation(.easeOut(duration: 0.15), value: selection)
        .sensoryFeedback(.selection, trigger: selection)
    }
}

#Preview {
    ContentView()
        .environment(SessionStore())
        .environment(CallStore(session: SessionStore()))
}
