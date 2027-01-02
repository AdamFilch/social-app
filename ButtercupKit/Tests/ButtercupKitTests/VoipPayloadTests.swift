@testable import ButtercupKit
import Foundation
import Testing

struct VoipPayloadTests {
    let id = UUID()

    @Test func parsesRing() {
        let payload = VoipPayload(["type": "ring", "call_id": id.uuidString, "caller_name": "Adam", "kind": "video"])
        #expect(payload?.callID == id)
        #expect(payload?.kind == .ring(callerName: "Adam", video: true))
    }

    @Test func ringKindAudio() {
        let payload = VoipPayload(["type": "ring", "call_id": id.uuidString, "caller_name": "A", "kind": "audio"])
        #expect(payload?.kind == .ring(callerName: "A", video: false))
    }

    @Test func parsesCancel() {
        #expect(VoipPayload(["type": "cancel", "call_id": id.uuidString, "status": "missed"])?.kind == .cancel)
    }

    @Test(arguments: [
        ["type": "ring"],
        ["type": "ring", "call_id": "nope"],
        ["type": "other", "call_id": "11111111-1111-1111-1111-111111111111"],
        ["call_id": "11111111-1111-1111-1111-111111111111"],
    ])
    func rejectsMalformed(payload: [String: String]) {
        #expect(VoipPayload(payload) == nil)
    }
}

struct CallStatusTests {
    private func call(_ status: String) throws -> Call {
        let one = "11111111-1111-1111-1111-111111111111"
        let ids = #""caller_id":"\#(one)","callee_id":"22222222-2222-2222-2222-222222222222""#
        let json = #"{"id":"\#(one)","room_name":"r",\#(ids),"#
            + #""kind":"audio","status":"\#(status)","created_at":"2026-01-01T00:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(Call.self, from: Data(json.utf8))
    }

    @Test(arguments: [
        ("missed", true), ("cancelled", true), ("declined", false), ("ringing", false), ("answered", false),
    ])
    func endedUnanswered(status: String, expected: Bool) throws {
        #expect(try call(status).endedUnanswered == expected)
    }
}
