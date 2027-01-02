import ButtercupKit
import SwiftUI

enum AppTab: CaseIterable {
    case calling, notes, sounds

    var title: String {
        switch self {
        case .calling: "Calling"
        case .notes: "Notes"
        case .sounds: "Sounds"
        }
    }

    var systemImage: String {
        switch self {
        case .calling: "phone"
        case .notes: "note.text"
        case .sounds: "speaker.wave.2"
        }
    }
}

private struct Toast: Equatable {
    let message: String
    let symbol: String
    var failed = false
}

struct ContentView: View {
    @Environment(SessionStore.self) private var session
    @Environment(CallStore.self) private var calls
    @Environment(NotesStore.self) private var notes
    @Environment(SoundsStore.self) private var sounds
    @State private var notesChanged = 0
    @State private var soundsChanged = 0
    @State private var recordOpen = false
    @State private var deletingSound: SoundRecord?
    @State private var selection: AppTab = .calling
    @State private var toast: Toast?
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
                            SoundsTab(soundsChanged: soundsChanged, recordOpen: $recordOpen, deleting: $deletingSound)
                        }
                    }
                    .toolbar(.hidden, for: .tabBar)
                }
            }
        }
        .overlay(alignment: .bottom) {
            if let toast {
                NoteToast(message: toast.message, symbol: toast.symbol)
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
        .environment(\.showsSettings, $showsSettings)
        .sheet(isPresented: $showsSettings) {
            SettingsView(paired: session.state == .ready)
                .presentationDetents([.medium, .large])
        }
        .onChange(of: calls.phase) { _, phase in
            if phase != .idle { showsSettings = false }
        }
        .accessibilityHidden(openNotes != nil || recordOpen || deletingSound != nil)
        .overlay { RecordFlow(open: $recordOpen) }
        .overlay {
            DialogCard(isPresented: Binding(get: { deletingSound != nil }, set: { if !$0 { deletingSound = nil } })) {
                if let sound = deletingSound {
                    DeleteSoundCard(sound: sound) { deletingSound = nil }
                }
            }
        }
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
        .sensoryFeedback(trigger: toastCount) { _, _ in toast?.failed == true ? .error : .success }
        .onChange(of: sounds.uploadFailed, initial: true) { _, failed in
            guard failed else { return }
            sounds.uploadFailed = false
            show(Toast(message: "Couldn't send your sound", symbol: "exclamationmark.circle", failed: true))
        }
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
        .simulatorIncomingSheet(calls)
        .alert(failureMessage, isPresented: Binding(get: { calls.failure != nil }, set: { if !$0 { calls.failure = nil } })) {}
        .sensoryFeedback(.success, trigger: calls.connectedAt) { _, new in new != nil }
        .sensoryFeedback(.error, trigger: calls.failure) { _, new in new != nil }
        .onReceive(NotificationCenter.default.publisher(for: .openCalling)) { _ in selection = .calling }
        .task { await calls.listen() }
        .task { for await _ in notes.changes() { notesChanged += 1 } }
        .task { for await _ in sounds.changes() { soundsChanged += 1 } }
    }

    private func showToast(_ result: NoteSendResult) {
        show(result == .online
            ? Toast(message: "Sent to \(session.partner?.displayName ?? "")", symbol: "checkmark")
            : Toast(message: "Sends when you're back online", symbol: "wifi.slash"))
    }

    private func show(_ new: Toast) {
        withAnimation(.easeOut(duration: 0.15)) { toast = new }
        toastCount += 1
        AccessibilityNotification.Announcement(new.message).post()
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
