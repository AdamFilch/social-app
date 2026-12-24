@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

let firstUser = "11111111-1111-1111-1111-111111111111"
let secondUser = "22222222-2222-2222-2222-222222222222"
let callA = UUID()

private struct MemoryStorage: AuthLocalStorage {
    final class Box: @unchecked Sendable {
        var values: [String: Data] = [:]
    }

    let box = Box()
    func store(key: String, value: Data) throws { box.values[key] = value }
    func retrieve(key: String) throws -> Data? { box.values[key] }
    func remove(key: String) throws { box.values[key] = nil }
}

class Server: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var user = firstUser
    nonisolated(unsafe) static var expiresAt = 4_102_444_800
    nonisolated(unsafe) static var paired = true
    nonisolated(unsafe) static var failing: [String: Int] = [:]
    nonisolated(unsafe) static var hold: Set<String> = []
    nonisolated(unsafe) static var held: [() -> Void] = []

    static func reset() {
        requests = []
        user = firstUser
        expiresAt = 4_102_444_800
        paired = true
        failing = [:]
        hold = []
        held = []
    }

    static func sent(_ fragment: String) -> [String] { requests.filter { $0.contains(fragment) } }

    static func release() {
        let waiting = held
        held = []
        hold = []
        waiting.forEach { $0() }
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func profile(_ id: String, _ name: String) -> String {
        #"{"id":"\#(id)","display_name":"\#(name)","time_zone":"UTC","created_at":"2026-01-01T00:00:00Z"}"#
    }

    private var call: String {
        #"{"id":"\#(callA.uuidString)","room_name":"r","caller_id":"\#(secondUser)","callee_id":"\#(Self.user)","#
            + #""kind":"audio","status":"ringing","created_at":"2026-01-01T00:00:00Z"}"#
    }

    private func sound(_ id: String) -> String {
        #"{"id":"\#(id)","sender_id":"\#(Self.user)","title":"Meow","audio_path":"\#(Self.user)/\#(id).m4a","#
            + #""duration_ms":1000,"trim_start_ms":0,"trim_end_ms":1000,"position":0}"#
    }

    private func json(_ path: String) -> String {
        let user = #"{"id":"\#(Self.user)","aud":"authenticated","app_metadata":{},"user_metadata":{},"#
            + #""created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}"#
        let partner = Self.paired ? "," + profile(secondUser, "Sam") : ""
        return switch path {
        case "token":
            #"{"access_token":"a","token_type":"bearer","expires_in":3600,"refresh_token":"r","#
                + #""expires_at":\#(Self.expiresAt),"user":\#(user)}"#
        case "profiles": "[\(profile(Self.user, "A"))\(partner)]"
        case "calls": "[\(call)]"
        case "sounds": "[\(sound(UUID().uuidString)),\(sound(UUID().uuidString))]"
        case "invite_preview": #"{"inviter_name":"Sam"}"#
        case "accept_invite": #"{"error":"invite_used"}"#
        case "start-call", "answer-call": #"{"call":\#(call),"token":"t","livekit_url":"ws://127.0.0.1:1"}"#
        default: "[]"
        }
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let key = "\(request.httpMethod ?? "") \(url.path)"
        Self.requests.append(key)
        let code = Self.failing.first { key.contains($0.key) }?.value ?? 200
        let reply = key.contains("POST /storage/") ? #"{"Key":"k","Id":"i"}"# : json(url.lastPathComponent)
        let body = Data((code == 200 ? reply : #"{"message":"down"}"#).utf8)
        guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)
        else { return }
        let deliver: () -> Void = { [self] in
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: body)
            client?.urlProtocolDidFinishLoading(self)
        }
        guard Self.hold.contains(where: { key.contains($0) }) else { return deliver() }
        nonisolated(unsafe) let loop = CFRunLoopGetCurrent()
        nonisolated(unsafe) let later = deliver
        Self.held.append {
            CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { later() }
            CFRunLoopWakeUp(loop)
        }
    }
}

struct Stores {
    let notes: NotesStore
    let sounds: SoundsStore
}

@MainActor
@Suite(.serialized)
struct SignedInTests {
    func signedIn(expiresAt: Int = 4_102_444_800) async throws -> SessionStore {
        Server.reset()
        Server.expiresAt = expiresAt
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Server.self]
        let network = URLSession(configuration: config)
        let client = try SupabaseClient(
            supabaseURL: #require(URL(string: "http://127.0.0.1:1")),
            supabaseKey: "key",
            options: .init(auth: .init(storage: MemoryStorage()), global: .init(session: network))
        )
        let session = SessionStore(client: client)
        try await session.signIn(email: "a@example.com", password: "password")
        return session
    }

    func stores(_ session: SessionStore) throws -> Stores {
        let container = try ModelContainer(
            for: OutboxAction.self, Note.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let notes = NotesStore(outbox: Outbox(client: session.client, container: container))
        let sounds = SoundsStore(client: session.client, outbox: notes.outbox)
        let calls = CallStore(session: session)
        session.onPairEnded = {
            calls.reset()
            notes.reset()
            sounds.reset()
        }
        return Stores(notes: notes, sounds: sounds)
    }

    func until(_ condition: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(5)
        while !condition(), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func held() async {
        await until { !Server.held.isEmpty }
        #expect(!Server.held.isEmpty)
    }

    func settle() async {
        try? await Task.sleep(for: .seconds(1))
    }
}
