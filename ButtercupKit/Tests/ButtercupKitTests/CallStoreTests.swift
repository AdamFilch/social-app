@testable import ButtercupKit
import Foundation
import Supabase
import Testing

private struct Box: @unchecked Sendable { let proto: URLProtocol }

private class Stub: URLProtocol, @unchecked Sendable {
    nonisolated(unsafe) static var paths: [String] = []
    nonisolated(unsafe) static var bodies: [String] = []
    nonisolated(unsafe) static var onAnswer: (@Sendable () async -> Void)?

    override class func canInit(with _: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}

    override func startLoading() {
        let path = request.url?.lastPathComponent ?? ""
        let body = request.httpBody ?? request.httpBodyStream.map { stream in
            stream.open()
            defer { stream.close() }
            var data = Data()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while stream.hasBytesAvailable {
                let count = stream.read(&buffer, maxLength: buffer.count)
                if count <= 0 { break }
                data.append(buffer, count: count)
            }
            return data
        }
        Self.paths.append(path)
        Self.bodies.append(String(data: body ?? Data(), encoding: .utf8) ?? "")
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        let box = Box(proto: self)
        Task {
            if path == "answer-call" { await Self.onAnswer?() }
            let one = "11111111-1111-1111-1111-111111111111"
            let json = #"{"call":{"id":"\#(one)","room_name":"r","caller_id":"\#(one)","#
                + #""callee_id":"22222222-2222-2222-2222-222222222222","kind":"audio","status":"answered","#
                + #""created_at":"2026-01-01T00:00:00Z"},"token":"t","livekit_url":"ws://127.0.0.1:1"}"#
            box.proto.client?.urlProtocol(box.proto, didReceive: response, cacheStoragePolicy: .notAllowed)
            box.proto.client?.urlProtocol(box.proto, didLoad: Data(json.utf8))
            box.proto.client?.urlProtocolDidFinishLoading(box.proto)
        }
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
        Stub.onAnswer = { await store.end() }
        let id = try #require(UUID(uuidString: "11111111-1111-1111-1111-111111111111"))

        await store.answer(id: id)

        #expect(store.phase == .idle)
        #expect(Stub.paths.filter { $0 == "end-call" }.count == 1)
        #expect(Stub.bodies.last?.contains("\"ended\"") == true)
        Stub.onAnswer = nil
    }
}
