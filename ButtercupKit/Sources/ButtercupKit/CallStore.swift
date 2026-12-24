import AVFAudio
import Foundation
@_exported import LiveKit
import Observation
import Supabase

@Observable @MainActor
public final class CallStore: NSObject {
    public enum Phase: Equatable, Sendable {
        case idle, outgoing, incoming, connecting, active, reconnecting
    }

    public enum Failure: Equatable, Sendable {
        case unreachable, busy
    }

    public private(set) static var holdsAudioSession = false
    public private(set) var phase: Phase = .idle {
        didSet { Self.holdsAudioSession = phase != .idle && phase != .incoming }
    }

    public private(set) var call: Call?
    public private(set) var history: [Call]?
    public private(set) var connectedAt: Date?
    public private(set) var remoteVideo: VideoTrack?
    public private(set) var localVideo: VideoTrack?
    public private(set) var micOn = true
    public private(set) var cameraOn = false
    public private(set) var front = true
    public var failure: Failure?
    public var showsCallScreen: Bool {
        (phase == .outgoing && call != nil) || [.connecting, .active, .reconnecting].contains(phase)
    }

    public var onEvent: (@MainActor (Event) -> Void)?
    public var videoSource: ((BufferCapturer) -> Void)?
    public var videoStop: (() -> Void)?
    public var micBlocked: () -> Bool = { AVAudioApplication.shared.recordPermission == .denied }

    var connect: @MainActor (Room, String, String) async throws -> Void = { try await $0.connect(url: $1, token: $2) }
    private let session: SessionStore
    private var room: Room?
    private var timeout: Task<Void, Never>?
    private var listening = false
    private var reconnecting = false
    @ObservationIgnored private var endedIDs: Set<UUID> = []

    public init(session: SessionStore) {
        self.session = session
        super.init()
        session.beforeSignOut.append { [weak self] in await self?.hangUpForSignOut() }
    }

    public func listen() async {
        guard !listening else { return }
        listening = true
        let channel = session.client.channel("calls")
        let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "calls")
        try? await channel.subscribeWithError()
        for await change in changes {
            let row: Call? = switch change {
            case let .insert(action): try? action.decodeRecord(as: Call.self, decoder: AnyJSON.decoder)
            case let .update(action): try? action.decodeRecord(as: Call.self, decoder: AnyJSON.decoder)
            default: nil
            }
            if let row { await apply(row) }
        }
        await session.client.removeChannel(channel)
        listening = false
    }

    public func resync() async {
        guard let me = session.me?.id else { return }
        let query = session.client.from("calls").select()
        let rows: [Call]? = if let call {
            try? await query.eq("id", value: call.id).execute().value
        } else {
            try? await query.eq("callee_id", value: me).eq("status", value: "ringing").execute().value
        }
        for row in rows ?? [] { await apply(row) }
    }

    public func loadHistory() async {
        history = try? await session.client.from("calls").select()
            .order("created_at", ascending: false)
            .limit(50)
            .execute()
            .value
    }

    public func startCall(video: Bool) async {
        guard phase == .idle else { return }
        phase = .outgoing
        let response: Response
        do {
            response = try await invoke("start-call", ["kind": video ? "video" : "audio"])
        } catch {
            if phase == .outgoing, call == nil { await fail(error) }
            return
        }
        if response.incoming == true {
            await apply(response.call)
            if phase == .outgoing, call == nil { leave() }
            return
        }
        guard phase == .outgoing, call == nil else { return await endStale(response.call, reason: "cancelled") }
        call = response.call
        onEvent?(.outgoing(response.call))
        timeout = Task {
            try? await Task.sleep(for: .seconds(45))
            guard !Task.isCancelled, phase == .outgoing else { return }
            timeout = nil
            await end("missed")
        }
        do {
            try await join(response, camera: video)
        } catch {
            if call?.id == response.call.id { await fail(error) }
        }
    }

    @discardableResult
    public func answer(id: UUID) async -> Bool {
        if let call, call.id != id { leave() }
        guard phase == .idle || phase == .incoming || (phase == .outgoing && call == nil) else { return call?.id == id }
        phase = .connecting
        do {
            let response = try await invoke("answer-call", ["call_id": id.uuidString])
            guard phase == .connecting else {
                await endStale(response.call, reason: "ended")
                return true
            }
            call = response.call
            try await join(response, camera: response.call.isVideo)
        } catch {
            guard call?.id == id || (call == nil && phase == .connecting) else { return true }
            if errorCode(error) == "call_not_ringing" {
                markEnded(id)
                leave()
            } else {
                await fail(error)
            }
        }
        return true
    }

    public func end(_ reason: String? = nil) async {
        guard let call else { return leave() }
        let fallback = switch phase {
        case .outgoing: "cancelled"
        case .incoming: "declined"
        default: "ended"
        }
        let reason = reason ?? fallback
        leave()
        do {
            _ = try await invoke("end-call", ["call_id": call.id.uuidString, "reason": reason])
        } catch {
            if !Task.isCancelled { failure = .unreachable }
        }
        await loadHistory()
    }

    public func end(callID: UUID) async {
        markEnded(callID)
        if call?.id == callID || (call == nil && phase == .connecting) { return await end() }
        _ = try? await invoke("end-call", ["call_id": callID.uuidString, "reason": "declined"])
        await loadHistory()
    }

    public func abandonIncoming() { if phase == .incoming { leave() } }

    public func setMic(_ enabled: Bool) async {
        micOn = enabled && !micBlocked()
        guard let room else { return }
        do {
            try await room.localParticipant.setMicrophone(enabled: micOn)
        } catch {
            micOn = false
        }
    }

    public func toggleCamera() async {
        await setCamera(!cameraOn)
    }

    public func flipCamera() async {
        #if !targetEnvironment(simulator)
            front.toggle()
            if cameraOn { await setCamera(true) }
        #endif
    }

    private func setCamera(_ on: Bool) async {
        guard let room else { return }
        videoStop?()
        for publication in room.localParticipant.videoTracks {
            if let publication = publication as? LocalTrackPublication {
                try? await room.localParticipant.unpublish(publication: publication)
            }
        }
        do {
            if on, front, let videoSource {
                let track = await LocalVideoTrack.createBufferTrack(name: "camera", source: .camera)
                if let capturer = track.capturer as? BufferCapturer { videoSource(capturer) }
                try await room.localParticipant.publish(videoTrack: track)
            } else if on {
                try await room.localParticipant.setCamera(enabled: true, captureOptions: CameraCaptureOptions(position: front ? .front : .back))
            }
            cameraOn = on
        } catch {
            cameraOn = false
        }
        sync()
    }

    private func apply(_ row: Call) async {
        if row.status == "ringing", row.calleeId == session.me?.id, !hasEnded(row.id),
           phase == .idle || (phase == .outgoing && call == nil)
        {
            call = row
            phase = .incoming
            onEvent?(.incoming(row))
            return
        }
        if row.id == call?.id {
            call = row
            if !row.isActive {
                leave(missed: phase == .incoming && row.endedUnanswered)
            } else if row.status == "answered", phase == .incoming {
                leave()
            } else if row.status == "answered", phase == .outgoing {
                phase = .connecting
                sync()
            }
        }
        if !row.isActive { await loadHistory() }
    }

    private func fail(_ error: Error) async {
        failure = errorCode(error) == "busy" ? .busy : .unreachable
        await end()
    }
}

extension CallStore {
    public func markEnded(_ id: UUID) { endedIDs.insert(id) }

    public func hasEnded(_ id: UUID) -> Bool { endedIDs.contains(id) }

    private func hangUpForSignOut() async {
        await giveUp(after: .seconds(5)) { await self.end() }
        failure = nil
    }

    private func invoke(_ name: String, _ body: [String: String]) async throws -> Response {
        try await session.client.functions.invoke(name, options: .init(body: body), decoder: AnyJSON.decoder)
    }

    private func errorCode(_ error: Error) -> String? {
        guard case let FunctionsError.httpError(_, data) = error else { return nil }
        return try? JSONDecoder().decode(ErrorBody.self, from: data).error
    }

    private func join(_ response: Response, camera: Bool) async throws {
        guard let token = response.token, let url = response.livekitUrl else { throw URLError(.badServerResponse) }
        let room = Room(delegate: self)
        self.room = room
        try await connect(room, url, token)
        guard self.room === room else { return await room.disconnect() }
        micOn = micOn && !micBlocked()
        let wanted = micOn
        do {
            try await room.localParticipant.setMicrophone(enabled: wanted)
            if micOn != wanted { try await room.localParticipant.setMicrophone(enabled: micOn) }
        } catch {
            micOn = false
        }
        if camera { await setCamera(true) }
        sync()
    }

    private func sync() {
        guard let room else { return }
        let partner = room.remoteParticipants.values.first
        remoteVideo = partner?.videoTracks.first { $0.isSubscribed && !$0.isMuted }?.track as? VideoTrack
        localVideo = room.localParticipant.videoTracks.first { !$0.isMuted }?.track as? VideoTrack
        guard [.connecting, .active, .reconnecting].contains(phase) else { return }
        if partner != nil, room.connectionState == .connected, !reconnecting {
            guard phase != .active else { return }
            timeout?.cancel()
            phase = .active
            connectedAt = connectedAt ?? .now
            onEvent?(.connected)
        } else if phase == .active {
            phase = .reconnecting
            timeout = Task {
                try? await Task.sleep(for: .seconds(30))
                guard !Task.isCancelled, phase == .reconnecting else { return }
                timeout = nil
                await end("ended")
            }
        }
    }

    private func leave(missed: Bool = false) {
        timeout?.cancel()
        timeout = nil
        let room = room
        self.room = nil
        let ended = call
        if let ended { markEnded(ended.id) }
        call = nil
        phase = .idle
        connectedAt = nil
        remoteVideo = nil
        localVideo = nil
        micOn = true
        cameraOn = false
        front = true
        reconnecting = false
        videoStop?()
        if let room { Task { await room.disconnect() } }
        onEvent?(.ended(ended, missed: missed))
    }

    private func endStale(_ call: Call, reason: String) async {
        guard phase == .idle else { return }
        markEnded(call.id)
        _ = try? await invoke("end-call", ["call_id": call.id.uuidString, "reason": reason])
    }

    public enum Event: Sendable {
        case incoming(Call)
        case outgoing(Call)
        case connected
        case ended(Call?, missed: Bool)
    }

    private struct Response: Decodable {
        let call: Call
        let token: String?
        let livekitUrl: String?
        let incoming: Bool?

        enum CodingKeys: String, CodingKey {
            case call, token, incoming
            case livekitUrl = "livekit_url"
        }
    }

    private struct ErrorBody: Decodable {
        let error: String
    }
}

extension CallStore: RoomDelegate {
    private nonisolated func changed() {
        Task { @MainActor in sync() }
    }

    private nonisolated func reconnect(_ on: Bool) {
        Task { @MainActor in
            reconnecting = on
            sync()
        }
    }

    public nonisolated func room(_: Room, didStartReconnectWithMode _: ReconnectMode) { reconnect(true) }
    public nonisolated func room(_: Room, didCompleteReconnectWithMode _: ReconnectMode) { reconnect(false) }
    public nonisolated func room(_: Room, didUpdateConnectionState _: ConnectionState, from _: ConnectionState) { changed() }
    public nonisolated func room(_: Room, participantDidConnect _: RemoteParticipant) { changed() }
    public nonisolated func room(_: Room, participantDidDisconnect _: RemoteParticipant) { changed() }
    public nonisolated func room(_: Room, participant _: RemoteParticipant, didSubscribeTrack _: RemoteTrackPublication) { changed() }
    public nonisolated func room(_: Room, participant _: RemoteParticipant, didUnsubscribeTrack _: RemoteTrackPublication) { changed() }
    public nonisolated func room(_: Room, participant _: Participant, trackPublication _: TrackPublication, didUpdateIsMuted _: Bool) { changed() }
    public nonisolated func room(_: Room, participant _: LocalParticipant, didPublishTrack _: LocalTrackPublication) { changed() }
}
