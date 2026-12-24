@testable import ButtercupKit
import Foundation
import Supabase
import Testing

private class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var paths: [String] = []
    nonisolated(unsafe) static var bodies: [String] = []

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    private func readBody() -> String {
        guard let stream = request.httpBodyStream else { return "" }
        stream.open()
        defer { stream.close() }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 4096)
        while stream.hasBytesAvailable {
            let count = stream.read(&buffer, maxLength: buffer.count)
            if count <= 0 { break }
            data.append(buffer, count: count)
        }
        return String(data: data, encoding: .utf8) ?? ""
    }

    override func startLoading() {
        let path = request.url?.lastPathComponent ?? ""
        Self.paths.append(path)
        Self.bodies.append(readBody())
        if path == "answer-call" { Thread.sleep(forTimeInterval: 0.3) }
        let one = "11111111-1111-1111-1111-111111111111"
        let json = #"{"call":{"id":"\#(one)","room_name":"r","caller_id":"\#(one)","#
            + #""callee_id":"22222222-2222-2222-2222-222222222222","kind":"audio","status":"answered","#
            + #""created_at":"2026-01-01T00:00:00Z"},"token":"t","livekit_url":"ws://127.0.0.1:1"}"#
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(json.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

@MainActor
@Suite(.serialized)
struct CallStoreTests {
    @Test func hangingUpBeforeAnswerReturnsEndsTheCall() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [Stub.self]
        let client = try SupabaseClient(
            supabaseURL: #require(URL(string: "http://127.0.0.1:1")),
            supabaseKey: "key",
            options: .init(global: .init(session: URLSession(configuration: config)))
        )
        let store = CallStore(session: SessionStore(client: client))
        Stub.paths = []
        Stub.bodies = []
        let id = try #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))

        let answering = Task { await store.answer(id: id) }
        while store.phase != .connecting { await Task.yield() }
        await store.end()
        _ = await answering.value

        #expect(store.phase == .idle)
        #expect(store.failure == nil)
        #expect(store.hasEnded(id))
        #expect(Stub.paths == ["answer-call", "end-call"])
        #expect(Stub.bodies.last?.contains("\"ended\"") == true)
    }
}
