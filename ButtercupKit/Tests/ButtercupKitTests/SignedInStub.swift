@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

let firstUser = "11111111-1111-1111-1111-111111111111"
let secondUser = "22222222-2222-2222-2222-222222222222"
let thirdUser = "99999999-9999-9999-9999-999999999999"
let callA = UUID()
let callB = UUID()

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
    nonisolated(unsafe) static var deleteStatus = 204
    nonisolated(unsafe) static var expiresAt = 4_102_444_800
    nonisolated(unsafe) static var hang: Set<String> = []
    nonisolated(unsafe) static var slow: Set<String> = []
    nonisolated(unsafe) static var hold: Set<String> = []
    nonisolated(unsafe) static var held: [() -> Void] = []
    nonisolated(unsafe) static var endStatus = 200
    nonisolated(unsafe) static var status = "ringing"
    nonisolated(unsafe) static var incoming = false
    nonisolated(unsafe) static var ringing = callA
    nonisolated(unsafe) static var paired = false
    nonisolated(unsafe) static var partner = secondUser
    nonisolated(unsafe) static var blank = false
    nonisolated(unsafe) static var notPaired = false
    nonisolated(unsafe) static var failing: [String: Int] = [:]
    nonisolated(unsafe) static var paths: [String] = []

    static func reset() {
        requests = []
        user = firstUser
        deleteStatus = 204
        expiresAt = 4_102_444_800
        hang = []
        slow = []
        hold = []
        held = []
        endStatus = 200
        status = "ringing"
        incoming = false
        ringing = callA
        paired = false
        partner = secondUser
        blank = false
        notPaired = false
        failing = [:]
        paths = []
    }

    static func sent(_ prefix: String) -> [String] { requests.filter { $0.hasPrefix(prefix) } }

    static func hit(_ fragment: String) -> [String] { paths.filter { $0.contains(fragment) } }

    static func release() {
        let waiting = held
        held = []
        hold = []
        waiting.forEach { $0() }
    }

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func readBody() -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var buffer = [UInt8](repeating: 0, count: 4096)
        let count = stream.read(&buffer, maxLength: buffer.count)
        return String(bytes: buffer.prefix(max(count, 0)), encoding: .utf8) ?? ""
    }

    private func call(_ id: UUID) -> String {
        #"{"id":"\#(id.uuidString)","room_name":"r","caller_id":"\#(secondUser)","callee_id":"\#(Self.user)","#
            + #""kind":"audio","status":"\#(Self.status)","created_at":"2026-01-01T00:00:00Z"}"#
    }

    private func profile(_ id: String, _ name: String) -> String {
        #"{"id":"\#(id)","display_name":"\#(name)","time_zone":"UTC","created_at":"2026-01-01T00:00:00Z"}"#
    }

    private func sound(_ id: String) -> String {
        #"{"id":"\#(id)","sender_id":"\#(Self.user)","title":"Meow","audio_path":"\#(Self.user)/\#(id).m4a","#
            + #""duration_ms":1000,"trim_start_ms":0,"trim_end_ms":1000,"position":0}"#
    }

    private func profiles(_ paired: Bool) -> String {
        if Self.blank { return "[]" }
        return "[\(profile(Self.user, "A"))\(paired ? "," + profile(Self.partner, "Sam") : "")]"
    }

    private static let fixed = [
        "invite_preview": #"{"inviter_name":"Sam"}"#,
        "accept_invite": #"{"error":"invite_used"}"#,
    ]

    private func named(_ body: String) -> UUID {
        body.lowercased().contains(callB.uuidString.lowercased()) ? callB : callA
    }

    private func json(_ path: String, _ body: String, _ paired: Bool) -> String {
        let user = #"{"id":"\#(Self.user)","aud":"authenticated","app_metadata":{},"user_metadata":{},"#
            + #""created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}"#
        let id = named(body)
        let room = #""token":"t","livekit_url":"ws://127.0.0.1:1""#
        return switch path {
        case "token":
            #"{"access_token":"a","token_type":"bearer","expires_in":3600,"refresh_token":"r","#
                + #""expires_at":\#(Self.expiresAt),"user":\#(user)}"#
        case "profiles":
            profiles(paired)
        case "pairs": paired ? #"[{"created_at":"2026-01-01T00:00:00Z"}]"# : "[]"
        case "sounds": "[\(sound(UUID().uuidString)),\(sound(UUID().uuidString))]"
        case "calls": "[\(call(Self.ringing))]"
        case "start-call": #"{"call":\#(call(callA)),"incoming":\#(Self.incoming),\#(room)}"#
        case "answer-call": #"{"call":\#(call(id)),\#(room)}"#
        case "end-call": #"{"call":\#(call(id))}"#
        default: Self.fixed[path] ?? "[]"
        }
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? ""
        let path = url.lastPathComponent
        let body = readBody()
        let full = "\(method) \(url.path)"
        let paired = Self.paired
        Self.requests.append("\(method) \(path) \(url.query() ?? "") \(body)")
        Self.paths.append(full)
        if Self.hang.contains("\(method) \(path)") { return }
        if Self.slow.contains(path) { Thread.sleep(forTimeInterval: 0.3) }
        let exact = "\(method) \(path)"
        if Self.hold.contains(where: { $0 == exact || full.contains($0) }) {
            nonisolated(unsafe) let loop = CFRunLoopGetCurrent()
            let loader = self
            nonisolated(unsafe) let answer = { loader.respond(url, method, body, paired) }
            Self.held.append {
                CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { answer() }
                CFRunLoopWakeUp(loop)
            }
            return
        }
        respond(url, method, body, paired)
    }

    private func refusal(_ url: URL, _ method: String) -> (Int, String)? {
        guard !url.path.hasPrefix("/auth/"),
              request.value(forHTTPHeaderField: "Authorization") == "Bearer key" else { return nil }
        if url.path.contains("/rpc/") { return (401, #"{"code":"42501","message":"permission denied"}"#) }
        return method == "GET" ? (200, "[]") : (403, #"{"code":"42501","message":"row-level security"}"#)
    }

    private func reply(_ url: URL, _ method: String, _ body: String, _ paired: Bool) -> (Int, String) {
        let path = url.lastPathComponent
        if let refused = refusal(url, method) { return refused }
        let normal = method == "DELETE" ? Self.deleteStatus : path == "end-call" ? Self.endStatus : 200
        let code = Self.failing.first { "\(method) \(url.path)".contains($0.key) }?.value ?? normal
        if code == 409 { return (code, #"{"statusCode":"409","error":"Duplicate","message":"already exists"}"#) }
        if Self.notPaired, method == "POST", url.path.hasPrefix("/rest/v1/"), !url.path.contains("/rpc/") {
            return (400, #"{"code":"P0001","message":"not_paired"}"#)
        }
        if method == "DELETE" { return (code, "[]") }
        let upload = method == "POST" && url.path.contains("/storage/")
        return (code, upload ? #"{"Key":"k","Id":"i"}"# : json(path, body, paired))
    }

    private func respond(_ url: URL, _ method: String, _ body: String, _ paired: Bool) {
        let (code, reply) = reply(url, method, body, paired)
        guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

struct Stores {
    let notes: NotesStore
    let sounds: SoundsStore
}

@MainActor
@Suite(.serialized)
struct SignedInTests {
    func signedIn(expiresAt: Int = 4_102_444_800, paired: Bool = false) async throws -> SessionStore {
        Server.reset()
        Server.paired = paired
        Server.expiresAt = expiresAt
        UserDefaults.standard.removeObject(forKey: DeviceRegistrar.tokenKey)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Server.self]
        let network = SignedRequestsOnly.network(config)
        let client = try SupabaseClient(
            supabaseURL: #require(URL(string: "http://127.0.0.1:1")),
            supabaseKey: "key",
            options: .init(auth: .init(storage: MemoryStorage()), global: .init(session: network))
        )
        let session = SessionStore(client: client)
        try await session.signIn(email: "a@example.com", password: "password")
        return session
    }

    func callStore() async throws -> CallStore {
        let store = try await CallStore(session: signedIn())
        store.connect = { _, _, _ in try await Task.sleep(for: .seconds(30)) }
        return store
    }

    func until(_ condition: () -> Bool) async {
        let end = ContinuousClock.now + .seconds(15)
        while !condition(), ContinuousClock.now < end {
            try? await Task.sleep(for: .milliseconds(10))
        }
    }

    func stores(_ session: SessionStore) throws -> Stores {
        let container = try ModelContainer(
            for: OutboxAction.self, Note.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let notes = NotesStore(outbox: Outbox(client: session.client, container: container))
        let sounds = SoundsStore(client: session.client, outbox: notes.outbox)
        let calls = CallStore(session: session)
        notes.outbox.canSend = { await session.refresh() }
        session.onPairEnded = {
            calls.reset()
            notes.reset()
            sounds.reset()
        }
        return Stores(notes: notes, sounds: sounds)
    }

    func held() async {
        await until { !Server.held.isEmpty }
        #expect(!Server.held.isEmpty)
    }

    func settle() async {
        try? await Task.sleep(for: .seconds(1))
    }
}
