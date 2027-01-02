import AVFAudio
import Foundation
@_exported import LiveKit
import Observation
import Supabase

@Observable @MainActor
public final class CallStore: NSObject, RoomDelegate {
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
    var publishMicrophone: @MainActor (Room, Bool) async throws -> Void = {
        _ = try await $0.localParticipant.setMicrophone(enabled: $1)
    }

    var follow: Follow = CallStore.followCalls
    private let session: SessionStore
    private var attempt: UUID?
    private(set) var room: Room?
    private var joined = false
    private var timeout: Task<Void, Never>?
    private var listening = false
    var reconnecting = false
    @ObservationIgnored private var inFlight = 0
    @ObservationIgnored private var endedIDs: Set<UUID> = []

    public init(session: SessionStore) {
        self.session = session
        super.init()
        session.beforeSignOut.append { [weak self] in await self?.hangUpForSignOut() }
        session.onSessionEnd.append { [weak self] in self?.clearForSessionEnd() }
    }

    public func listen() async {
        guard !listening else { return }
        listening = true
        await follow(session.client) { [weak self] row in
            if let row { await self?.apply(row) } else { await self?.resync() }
        }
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
        let owner = session.me?.id
        let rows: [Call]? = try? await session.client.from("calls").select()
            .order("created_at", ascending: false)
            .limit(50)
            .execute()
            .value
        guard owner == session.me?.id else { return }
        history = rows
    }

    public func startCall(video: Bool, id: UUID = UUID()) async {
        guard phase == .idle, !session.signingOut else { return }
        failure = nil
        attempt = id
        phase = .outgoing
        let response: Response
        do {
            guard let reply = try await requestCall(video: video, attempt: id) else { return }
            response = reply
        } catch {
            if attempt == id { await fail(error) }
            return
        }
        if response.incoming == true, session.signingOut { return await endStale(response.call, reason: "declined") }
        if response.incoming == true { return await ringInstead(response.call, of: id) }
        guard attempt == id else { return await endStale(response.call, reason: "cancelled") }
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
            if attempt == id { await fail(error) }
        }
    }

    @discardableResult
    public func answer(id: UUID) async -> Bool {
        guard !session.signingOut else { return false }
        if attempt == id, phase != .incoming { return true }
        failure = nil
        if attempt != id { leave() }
        attempt = id
        phase = .connecting
        do {
            let response = try await invoke("answer-call", ["call_id": id.uuidString])
            guard attempt == id else {
                await endStale(response.call, reason: "ended")
                return true
            }
            call = response.call
            try await join(response, camera: response.call.isVideo)
        } catch {
            guard attempt == id else { return true }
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
        await send(reason, for: call.id)
        await loadHistory()
    }

    public func end(callID: UUID) async {
        markEnded(callID)
        if attempt == callID { return await end() }
        await send("declined", for: callID)
        await loadHistory()
    }

    public func abandonIncoming(id: UUID) { if attempt == id, phase == .incoming { leave() } }

    public func setMic(_ enabled: Bool) async {
        micOn = enabled && !micBlocked()
        await applyMic()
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

    private func applyMic() async {
        guard let room, joined else { return }
        var wanted: Bool
        repeat {
            wanted = micOn
            do {
                try await publishMicrophone(room, wanted)
            } catch {
                if self.room === room { micOn = false }
                return
            }
        } while self.room === room && micOn != wanted
    }

    private func setCamera(_ on: Bool) async {
        guard let room else { return }
        videoStop?()
        for publication in room.localParticipant.videoTracks {
            if let publication = publication as? LocalTrackPublication {
                try? await room.localParticipant.unpublish(publication: publication)
            }
        }
        guard self.room === room else { return }
        do {
            if on { try await publishCamera(in: room) }
            if self.room === room { cameraOn = on }
        } catch {
            if self.room === room { cameraOn = false }
        }
        sync()
    }

    private func publishCamera(in room: Room) async throws {
        guard front, let videoSource else {
            let options = CameraCaptureOptions(position: front ? .front : .back)
            try await room.localParticipant.setCamera(enabled: true, captureOptions: options)
            return
        }
        let track = await LocalVideoTrack.createBufferTrack(name: "camera", source: .camera)
        guard self.room === room else { return }
        if let capturer = track.capturer as? BufferCapturer { videoSource(capturer) }
        try await room.localParticipant.publish(videoTrack: track)
    }

    private func apply(_ row: Call) async {
        if row.status == "ringing", canRing(row) {
            attempt = row.id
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
        await giveUp(after: .seconds(5)) {
            await self.end()
            while self.inFlight > 0, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(20)) }
        }
        failure = nil
    }

    private func clearForSessionEnd() {
        leave()
        history = nil
        failure = nil
        onEvent?(.sessionEnded)
    }

    private func requestCall(video: Bool, attempt id: UUID) async throws -> Response? {
        let kind = ["kind": video ? "video" : "audio"]
        let reply = try await invoke("start-call", kind)
        guard attempt == id, reply.incoming == true, hasEnded(reply.call.id) else { return reply }
        await send("declined", for: reply.call.id)
        guard attempt == id else { return nil }
        return try await invoke("start-call", kind)
    }

    private func ringInstead(_ row: Call, of id: UUID) async {
        await apply(row)
        guard attempt == id else { return }
        if hasEnded(row.id) { failure = .unreachable }
        leave()
    }

    private func canRing(_ row: Call) -> Bool {
        let free = phase == .idle || (phase == .outgoing && call == nil)
        return free && !session.signingOut && row.calleeId == session.me?.id && !hasEnded(row.id)
    }

    private func send(_ reason: String, for id: UUID) async {
        _ = try? await invoke("end-call", ["call_id": id.uuidString, "reason": reason])
    }

    private func invoke(_ name: String, _ body: [String: String]) async throws -> Response {
        inFlight += 1
        defer { inFlight -= 1 }
        return try await session.client.functions.invoke(name, options: .init(body: body), decoder: AnyJSON.decoder)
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
        joined = true
        micOn = micOn && !micBlocked()
        await applyMic()
        if camera, self.room === room { await setCamera(true) }
        sync()
    }

    func sync() {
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
        guard let attempt else { return }
        self.attempt = nil
        joined = false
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
        onEvent?(.ended(ended, attempt: attempt, missed: missed))
    }

    private func endStale(_ call: Call, reason: String) async {
        guard attempt != call.id, self.call?.id != call.id else { return }
        markEnded(call.id)
        await send(reason, for: call.id)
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
