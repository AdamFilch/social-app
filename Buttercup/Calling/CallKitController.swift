import AVFAudio
import ButtercupKit
@preconcurrency import CallKit
import Intents
import Observation
import UIKit
import UserNotifications

@Observable @MainActor
final class CallKitController: NSObject {
    private let provider: CXProvider
    private let controller = CXCallController()
    private let calls: CallStore
    private let session: SessionStore
    private var current: UUID?
    private var outgoing = false
    private var video = false
    private var ringTimeout: Task<Void, Never>?
    private var audioActive = false

    init(calls: CallStore, session: SessionStore) {
        let config = CXProviderConfiguration()
        config.supportsVideo = true
        config.supportedHandleTypes = [.generic]
        config.maximumCallGroups = 1
        config.maximumCallsPerCallGroup = 1
        provider = CXProvider(configuration: config)
        self.calls = calls
        self.session = session
        super.init()
        provider.setDelegate(self, queue: .main)
        if usesCallKit {
            AudioManager.shared.audioSession.isAutomaticConfigurationEnabled = false
            calls.micBlocked = { AVAudioApplication.shared.recordPermission != .granted }
        }
        calls.onEvent = { [weak self] in self?.handle($0) }
    }

    #if targetEnvironment(simulator)
        private let usesCallKit = false
    #else
        private let usesCallKit = true
    #endif

    private var partnerName: String { session.partner?.displayName ?? "" }
    private var partnerHandle: CXHandle {
        CXHandle(type: .generic, value: session.partner?.id.uuidString ?? partnerName)
    }

    func start(video: Bool) {
        guard usesCallKit else {
            Task { await calls.startCall(video: video) }
            return
        }
        guard current == nil, calls.phase == .idle else { return }
        let id = UUID()
        current = id
        outgoing = true
        self.video = video
        let action = CXStartCallAction(call: id, handle: partnerHandle)
        action.isVideo = video
        action.contactIdentifier = partnerName
        request(action)
    }

    func end() {
        guard usesCallKit, let current else {
            Task { await calls.end() }
            return
        }
        request(CXEndCallAction(call: current))
    }

    func toggleMute() {
        guard usesCallKit else {
            Task { await calls.setMic(!calls.micOn) }
            return
        }
        guard let current else { return }
        request(CXSetMutedCallAction(call: current, muted: calls.micOn))
    }

    func reportPush(_ payload: VoipPayload, completion: @escaping @Sendable () -> Void) {
        guard session.isSignedIn, !session.signingOut, !calls.hasEnded(payload.callID) else {
            return reportAndDiscard(completion: completion)
        }
        switch payload.kind {
        case let .ring(name, video):
            reportIncoming(id: payload.callID, name: name, video: video, completion: completion)
        case .cancel:
            if current == payload.callID {
                finishUnanswered(payload.callID)
                completion()
            } else {
                reportAndEnd(payload.callID, reason: .unanswered, missed: true, completion: completion)
            }
        }
    }

    func startFromRecents(_ activity: NSUserActivity) {
        guard let intent = activity.interaction?.intent as? INStartCallIntent,
              let value = intent.contacts?.first?.personHandle?.value,
              value == session.partner?.id.uuidString
        else { return }
        start(video: intent.callCapability == .videoCall)
    }

    func reportAndDiscard(completion: @escaping @Sendable () -> Void) {
        reportAndEnd(UUID(), reason: .failed, missed: false, completion: completion)
    }

    private func reportAndEnd(
        _ id: UUID,
        reason: CXCallEndedReason,
        missed: Bool,
        completion: @escaping @Sendable () -> Void
    ) {
        let update = CXCallUpdate()
        update.remoteHandle = partnerHandle
        update.localizedCallerName = partnerName
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] _ in
            Task { @MainActor in
                self?.reportEnded(id, reason)
                if missed { self?.notifyMissed(id) }
                completion()
            }
        }
    }

    func requestPermissions() {
        Task {
            _ = try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])
            _ = await AVAudioApplication.requestRecordPermission()
            if audioActive { openEngine() }
        }
    }

    private func reportEnded(_ id: UUID, _ reason: CXCallEndedReason) {
        calls.markEnded(id)
        provider.reportCall(with: id, endedAt: nil, reason: reason)
    }

    private func request(_ action: CXAction) {
        let started = (action as? CXStartCallAction)?.callUUID
        let ended = (action as? CXEndCallAction)?.callUUID
        controller.request(CXTransaction(action: action)) { [weak self] error in
            guard error != nil else { return }
            Task { @MainActor in
                if let ended {
                    self?.hangUp(ended)
                } else if let started, self?.current == started {
                    self?.current = nil
                    self?.calls.failure = .unreachable
                }
            }
        }
    }

    private func hangUp(_ id: UUID) {
        if current == id {
            current = nil
            ringTimeout?.cancel()
        }
        let background = BackgroundTask()
        Task {
            await calls.end(callID: id)
            background.end()
        }
    }

    private func openEngine() {
        let granted = AVAudioApplication.shared.recordPermission == .granted
        try? AudioManager.shared.setEngineAvailability(
            granted ? .default : AudioEngineAvailability(isInputAvailable: false, isOutputAvailable: true)
        )
    }

    private func answer(_ id: UUID) {
        Task {
            guard await !calls.answer(id: id) else { return }
            if current == id { current = nil }
            reportEnded(id, .failed)
        }
    }

    private func prepareAudio() {
        let audio = AVAudioSession.sharedInstance()
        var options: AVAudioSession.CategoryOptions = [.allowBluetoothHFP, .allowBluetoothA2DP, .allowAirPlay]
        if video { options.insert(.defaultToSpeaker) }
        try? audio.setCategory(.playAndRecord, mode: video ? .videoChat : .voiceChat, options: options)
        try? AudioManager.shared.setEngineAvailability(.none)
    }

    private func reportIncoming(id: UUID, name: String, video: Bool, completion: @escaping @Sendable () -> Void) {
        let isNew = current != id
        if isNew {
            if let old = current { reportEnded(old, .remoteEnded) }
            current = id
            outgoing = false
            self.video = video
            prepareAudio()
        }
        let update = CXCallUpdate()
        update.remoteHandle = partnerHandle
        update.localizedCallerName = name.isEmpty ? partnerName : name
        update.hasVideo = video
        update.supportsHolding = false
        update.supportsGrouping = false
        update.supportsUngrouping = false
        update.supportsDTMF = false
        provider.reportNewIncomingCall(with: id, update: update) { [weak self] error in
            Task { @MainActor in
                if let self, error != nil, isNew, self.current == id {
                    self.current = nil
                    self.calls.markEnded(id)
                    self.notifyMissed(id)
                    self.calls.abandonIncoming(id: id)
                }
                completion()
            }
        }
        if isNew { startRingLimit(id) }
    }

    private func startRingLimit(_ id: UUID) {
        ringTimeout?.cancel()
        ringTimeout = Task {
            try? await Task.sleep(for: .seconds(60))
            guard !Task.isCancelled, current == id else { return }
            finishUnanswered(id)
        }
    }

    private func finishUnanswered(_ id: UUID) {
        ringTimeout?.cancel()
        current = nil
        reportEnded(id, .unanswered)
        notifyMissed(id)
        calls.abandonIncoming(id: id)
    }

    private func notifyMissed(_ id: UUID) {
        let content = UNMutableNotificationContent()
        content.title = "Missed call from \(partnerName)"
        content.sound = .default
        let request = UNNotificationRequest(identifier: id.uuidString, content: content, trigger: nil)
        UNUserNotificationCenter.current().add(request)
    }

    private func finish(_ attempt: UUID?, missed: Bool) {
        guard let id = current, attempt == nil || attempt == id else { return }
        ringTimeout?.cancel()
        current = nil
        reportEnded(id, missed ? .unanswered : .remoteEnded)
    }

    private func handle(_ event: CallStore.Event) {
        guard usesCallKit else { return }
        switch event {
        case let .incoming(call):
            guard current != call.id else { return }
            reportIncoming(id: call.id, name: partnerName, video: call.isVideo) {}
        case .outgoing:
            if let current { provider.reportOutgoingCall(with: current, startedConnectingAt: nil) }
        case .connected:
            if outgoing, let current { provider.reportOutgoingCall(with: current, connectedAt: nil) }
        case let .ended(call, attempt, missed):
            if missed, let id = call?.id { notifyMissed(id) }
            finish(attempt, missed: missed)
        case .sessionEnded:
            finish(nil, missed: false)
        }
    }
}

extension CallKitController: CXProviderDelegate {
    nonisolated func providerDidReset(_: CXProvider) {
        MainActor.assumeIsolated {
            if let current { calls.markEnded(current) }
            current = nil
            ringTimeout?.cancel()
            Task { await calls.end() }
        }
    }

    nonisolated func provider(_ provider: CXProvider, perform action: CXStartCallAction) {
        MainActor.assumeIsolated {
            guard calls.phase == .idle else { return action.fail() }
            prepareAudio()
            action.fulfill()
            let update = CXCallUpdate()
            update.localizedCallerName = partnerName
            update.hasVideo = action.isVideo
            provider.reportCall(with: action.callUUID, updated: update)
            Task { await calls.startCall(video: action.isVideo, id: action.callUUID) }
        }
    }

    nonisolated func provider(_: CXProvider, perform action: CXAnswerCallAction) {
        MainActor.assumeIsolated {
            ringTimeout?.cancel()
            prepareAudio()
            action.fulfill()
            answer(action.callUUID)
        }
    }

    nonisolated func provider(_: CXProvider, perform action: CXEndCallAction) {
        MainActor.assumeIsolated {
            action.fulfill()
            hangUp(action.callUUID)
        }
    }

    nonisolated func provider(_: CXProvider, perform action: CXSetMutedCallAction) {
        MainActor.assumeIsolated {
            action.fulfill()
            Task { await calls.setMic(!action.isMuted) }
        }
    }

    nonisolated func provider(_: CXProvider, didActivate _: AVAudioSession) {
        MainActor.assumeIsolated {
            audioActive = true
            openEngine()
        }
    }

    nonisolated func provider(_: CXProvider, didDeactivate _: AVAudioSession) {
        MainActor.assumeIsolated {
            audioActive = false
            try? AudioManager.shared.setEngineAvailability(.none)
        }
    }
}

@MainActor
private final class BackgroundTask {
    private var id = UIBackgroundTaskIdentifier.invalid

    init() {
        id = UIApplication.shared.beginBackgroundTask { [weak self] in self?.end() }
    }

    func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
