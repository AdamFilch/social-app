@testable import ButtercupKit
import Foundation
import Supabase
import Testing

let firstUser = "11111111-1111-1111-1111-111111111111"
let secondUser = "22222222-2222-2222-2222-222222222222"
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
    nonisolated(unsafe) static var hold: Set<String> = []
    nonisolated(unsafe) static var held: [() -> Void] = []
    nonisolated(unsafe) static var endStatus = 200
    nonisolated(unsafe) static var answered = false
    nonisolated(unsafe) static var status = "ringing"
    nonisolated(unsafe) static var incoming = false

    static func reset() {
        requests = []
        user = firstUser
        deleteStatus = 204
        expiresAt = 4_102_444_800
        hang = []
        hold = []
        held = []
        endStatus = 200
        answered = false
        status = "ringing"
        incoming = false
    }

    static func sent(_ prefix: String) -> [String] { requests.filter { $0.hasPrefix(prefix) } }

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

    private func json(_ path: String, _ body: String) -> String {
        let user = #"{"id":"\#(Self.user)","aud":"authenticated","app_metadata":{},"user_metadata":{},"#
            + #""created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}"#
        let id = body.lowercased().contains(callB.uuidString.lowercased()) ? callB : callA
        let room = #""token":"t","livekit_url":"ws://127.0.0.1:1""#
        return switch path {
        case "token":
            #"{"access_token":"a","token_type":"bearer","expires_in":3600,"refresh_token":"r","#
                + #""expires_at":\#(Self.expiresAt),"user":\#(user)}"#
        case "profiles":
            #"[{"id":"\#(Self.user)","display_name":"A","time_zone":"UTC","created_at":"2026-01-01T00:00:00Z"}]"#
        case "calls": "[\(call(callA))]"
        case "start-call": #"{"call":\#(call(callA)),"incoming":\#(Self.incoming),\#(room)}"#
        case "answer-call": #"{"call":\#(call(id)),\#(room)}"#
        case "end-call": #"{"call":\#(call(id))}"#
        default: "[]"
        }
    }

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? ""
        let path = url.lastPathComponent
        let body = readBody()
        Self.requests.append("\(method) \(path) \(url.query() ?? "") \(body)")
        if Self.hang.contains("\(method) \(path)") { return }
        if Self.hold.contains("\(method) \(path)") {
            nonisolated(unsafe) let loop = CFRunLoopGetCurrent()
            let loader = self
            Self.held.append {
                CFRunLoopPerformBlock(loop, CFRunLoopMode.commonModes.rawValue) { loader.respond(url, method, body) }
                CFRunLoopWakeUp(loop)
            }
            return
        }
        respond(url, method, body)
    }

    private func respond(_ url: URL, _ method: String, _ body: String) {
        let path = url.lastPathComponent
        let refused = Self.answered && path == "end-call" && !body.contains(#""ended""#)
        let code = refused ? 409 : method == "DELETE" ? Self.deleteStatus : path == "end-call" ? Self.endStatus : 200
        guard let response = HTTPURLResponse(url: url, statusCode: code, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        let reply = refused ? #"{"error":"invalid_transition"}"# : json(path, body)
        client?.urlProtocol(self, didLoad: Data(reply.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
@Suite(.serialized)
struct SignedInTests {
    func signedIn(expiresAt: Int = 4_102_444_800) async throws -> SessionStore {
        Server.reset()
        Server.expiresAt = expiresAt
        UserDefaults.standard.removeObject(forKey: DeviceRegistrar.tokenKey)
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
}
