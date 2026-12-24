@testable import ButtercupKit
import Foundation
import Supabase
import Testing

private let first = "11111111-1111-1111-1111-111111111111"
private let second = "22222222-2222-2222-2222-222222222222"

private struct MemoryStorage: AuthLocalStorage {
    final class Box: @unchecked Sendable {
        var values: [String: Data] = [:]
    }

    let box = Box()
    func store(key: String, value: Data) throws { box.values[key] = value }
    func retrieve(key: String) throws -> Data? { box.values[key] }
    func remove(key: String) throws { box.values[key] = nil }
}

private class Server: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var requests: [String] = []
    nonisolated(unsafe) static var user = first
    nonisolated(unsafe) static var deleteStatus = 204

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        guard let url = request.url else { return }
        let method = request.httpMethod ?? ""
        var body = ""
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            let count = stream.read(&buffer, maxLength: buffer.count)
            body = String(bytes: buffer.prefix(max(count, 0)), encoding: .utf8) ?? ""
            stream.close()
        }
        Self.requests.append("\(method) \(url.lastPathComponent) \(url.query() ?? "") \(body)")
        let user = #"{"id":"\#(Self.user)","aud":"authenticated","app_metadata":{},"user_metadata":{},"#
            + #""created_at":"2026-01-01T00:00:00Z","updated_at":"2026-01-01T00:00:00Z"}"#
        let profile = #"[{"id":"\#(Self.user)","display_name":"A","time_zone":"UTC","#
            + #""created_at":"2026-01-01T00:00:00Z"}]"#
        let token = #"{"access_token":"a","token_type":"bearer","expires_in":3600,"# +
            #""expires_at":4102444800,"refresh_token":"r","user":\#(user)}"#
        let call = #"[{"id":"\#(second)","room_name":"r","caller_id":"\#(second)","callee_id":"\#(Self.user)","#
            + #""kind":"audio","status":"ringing","created_at":"2026-01-01T00:00:00Z"}]"#
        let json = switch url.lastPathComponent {
        case "token": token
        case "profiles": profile
        case "calls": call
        default: "[]"
        }
        let status = method == "DELETE" ? Self.deleteStatus : 200
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
@Suite(.serialized)
struct SignOutTests {
    private func signedIn() async throws -> SessionStore {
        Server.requests = []
        Server.user = first
        Server.deleteStatus = 204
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

    @Test(arguments: [204, 500])
    func signOutRemovesThisDeviceAndTheNextAccountRegisters(deleteStatus: Int) async throws {
        let session = try await signedIn()
        let devices = DeviceRegistrar(session: session, production: false)
        await devices.set(apns: "aaa", voip: "vvv")
        Server.deleteStatus = deleteStatus
        Server.requests = []

        await session.signOut()

        let delete = try #require(Server.requests.firstIndex { $0.hasPrefix("DELETE devices") })
        let logout = try #require(Server.requests.firstIndex { $0.hasPrefix("POST logout") })
        #expect(delete < logout)
        #expect(Server.requests[delete].contains("apns_token=eq.aaa"))
        #expect(Server.requests[delete].lowercased().contains("user_id=eq.\(first)"))
        #expect(!session.isSignedIn)

        Server.user = second
        try await session.signIn(email: "b@example.com", password: "password")
        Server.requests = []
        await devices.upload()
        #expect(Server.requests.contains { $0.hasPrefix("POST devices") && $0.lowercased().contains(second) })
    }

    @Test func aDeclinedCallDoesNotRingAgain() async throws {
        let store = try await CallStore(session: signedIn())
        let id = try #require(UUID(uuidString: second))

        await store.end(callID: id)
        await store.resync()

        #expect(store.hasEnded(id))
        #expect(store.phase == .idle)
    }
}
