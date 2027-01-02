import ARKit
import ButtercupKit
import SwiftData
import SwiftUI

@main
struct ButtercupApp: App {
    @State private var session: SessionStore
    @State private var calls: CallStore
    @State private var stickers: StickerLayer
    @State private var notes: NotesStore
    @State private var sounds: SoundsStore
    @State private var callKit: CallKitController
    @State private var pushKit: PushKitController
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @Environment(\.scenePhase) private var scenePhase
    @AppStorage("appearance") private var appearance = "system"

    init() {
        assert(UIFont(name: "Noteworthy-Bold", size: 18) != nil)
        #if DEBUG
            InviteCode.selfCheck()
        #endif
        let session = SessionStore()
        let calls = CallStore(session: session)
        let stickers = StickerLayer()
        let compositor = stickers.compositor
        #if targetEnvironment(simulator)
            calls.videoSource = { TestClipCapturer.start($0, compositor: compositor) }
        #else
            if ARFaceTrackingConfiguration.isSupported {
                let tracker = ARKitFaceTracker()
                calls.videoSource = { [tracker] capturer in
                    tracker.onFrame = { [weak capturer, weak tracker] buffer, face, time in
                        let buffer = compositor.render(buffer, face: face, camera: tracker?.camera, orientation: .right, mirrored: true)
                        capturer?.capture(buffer, timeStampNs: Int64(time * 1_000_000_000))
                    }
                    tracker.start()
                }
                calls.videoStop = tracker.stop
            }
        #endif
        _session = State(initialValue: session)
        _calls = State(initialValue: calls)
        let callKit = CallKitController(calls: calls, session: session)
        #if DEBUG
            let production = false
        #else
            let production = true
        #endif
        let devices = DeviceRegistrar(session: session, production: production)
        AppDelegate.devices = devices
        _callKit = State(initialValue: callKit)
        _pushKit = State(initialValue: PushKitController(callKit: callKit, devices: devices))
        _stickers = State(initialValue: stickers)
        let container = try! ModelContainer(for: Note.self, OutboxAction.self, configurations: ModelConfiguration(groupContainer: .identifier(Outbox.appGroup)))
        let outbox = Outbox(client: session.client, container: container)
        outbox.canSend = { await session.refresh() }
        outbox.onOnline = { Task { await session.refresh() } }
        outbox.onNotPaired = { Task { await session.refresh() } }
        let notes = NotesStore(outbox: outbox)
        let sounds = SoundsStore(client: session.client, outbox: outbox)
        session.onPairEnded = {
            calls.reset()
            notes.reset()
            sounds.reset()
        }
        _notes = State(initialValue: notes)
        _sounds = State(initialValue: sounds)
    }

    var body: some Scene {
        WindowGroup {
            Group {
                switch session.state {
                case .loading: SplashView()
                case .offline:
                    ContentUnavailableView {
                        Label("Couldn't connect", systemImage: "wifi.slash")
                    } actions: {
                        Button("Try again") { Task { await session.refresh() } }
                    }
                case .signedOut: SignedOutView()
                case .needsName: NameView()
                case .unpaired: PairView()
                case .ready: ContentView()
                }
            }
            .overlay {
                if session.celebration != nil, session.state == .ready, let me = session.me, let partner = session.partner {
                    PairedView(me: me, partner: partner, tints: session.shownTints(), restored: session.celebration?.restored ?? false) {
                        session.celebration = nil
                    }
                    .transition(.asymmetric(insertion: .opacity.animation(.easeOut(duration: 0.2)), removal: .opacity.animation(.easeInOut(duration: 0.3))))
                }
            }
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .environment(session)
            .environment(calls)
            .environment(callKit)
            .environment(stickers)
            .onChange(of: calls.phase) { _, phase in
                if phase == .idle { stickers.clear() }
            }
            .environment(notes)
            .environment(sounds)
            .onChange(of: session.state, initial: true) { _, state in
                guard state == .ready else { return }
                callKit.requestPermissions()
                Task { await AppDelegate.devices?.upload() }
            }
            .onContinueUserActivity("INStartCallIntent") { callKit.startFromRecents($0) }
            .onOpenURL { url in Task { await session.openInvite(url) } }
            .onChange(of: scenePhase, initial: true) { _, phase in
                if phase == .active {
                    Task {
                        await session.refresh()
                        await AppDelegate.devices?.upload()
                        await calls.resync()
                        await notes.outbox.flush()
                    }
                }
            }
        }
    }
}
