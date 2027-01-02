import Foundation
@_exported import LiveKit
import Supabase

struct CallResponse: Decodable {
    let call: Call
    let token: String?
    let livekitUrl: String?
    let incoming: Bool?

    enum CodingKeys: String, CodingKey {
        case call, token, incoming
        case livekitUrl = "livekit_url"
    }
}

struct CallErrorBody: Decodable {
    let error: String
}

extension CallStore {
    public enum Event: Sendable {
        case incoming(Call)
        case outgoing(Call)
        case connected
        case ended(Call?, attempt: UUID, missed: Bool)
        case sessionEnded
    }

    typealias Deliver = @MainActor @Sendable (Call?) async -> Void
    typealias Follow = @MainActor (SupabaseClient, @escaping Deliver) async -> Void

    static func followCalls(_ client: SupabaseClient, deliver: @escaping Deliver) async {
        let channel = client.channel("calls")
        let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "calls")
        let listening = channel.onSystem { Task { await deliver(nil) } }
        try? await channel.subscribeWithError()
        for await change in changes {
            let row: Call? = switch change {
            case let .insert(action): try? action.decodeRecord(as: Call.self, decoder: AnyJSON.decoder)
            case let .update(action): try? action.decodeRecord(as: Call.self, decoder: AnyJSON.decoder)
            default: nil
            }
            if let row { await deliver(row) }
        }
        listening.cancel()
        await client.removeChannel(channel)
    }
}

public extension CallStore {
    private nonisolated func changed() {
        Task { @MainActor in sync() }
    }

    private nonisolated func reconnect(_ source: Room, _ active: Bool) {
        Task { @MainActor in
            guard source === room else { return }
            reconnecting = active
            sync()
        }
    }

    nonisolated func room(_ room: Room, didStartReconnectWithMode _: ReconnectMode) {
        reconnect(room, true)
    }

    nonisolated func room(_ room: Room, didCompleteReconnectWithMode _: ReconnectMode) {
        reconnect(room, false)
    }

    nonisolated func room(_: Room, didUpdateConnectionState _: ConnectionState, from _: ConnectionState) {
        changed()
    }

    nonisolated func room(_: Room, participantDidConnect _: RemoteParticipant) {
        changed()
    }

    nonisolated func room(_: Room, participantDidDisconnect _: RemoteParticipant) {
        changed()
    }

    nonisolated func room(_: Room, participant _: RemoteParticipant, didSubscribeTrack _: RemoteTrackPublication) {
        changed()
    }

    nonisolated func room(_: Room, participant _: RemoteParticipant, didUnsubscribeTrack _: RemoteTrackPublication) {
        changed()
    }

    nonisolated func room(
        _: Room,
        participant _: Participant,
        trackPublication _: TrackPublication,
        didUpdateIsMuted _: Bool
    ) {
        changed()
    }

    nonisolated func room(_: Room, participant _: LocalParticipant, didPublishTrack _: LocalTrackPublication) {
        changed()
    }
}
