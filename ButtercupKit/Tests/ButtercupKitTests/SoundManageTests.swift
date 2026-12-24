@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

@MainActor
struct SoundManageTests {
    private let sounds = ["A", "B", "C"].enumerated().map { position, title in
        SoundRecord(id: UUID(), senderId: UUID(), title: title, audioPath: "", durationMs: 3000, position: position)
    }

    private var ids: [UUID] { sounds.map(\.id) }

    @Test func reorderPutsUnknownSoundsFirst() {
        let order = OutboxAction.ReorderSounds(senderId: UUID(), ids: [ids[2], ids[1]])

        #expect(order.apply(to: ids) == [ids[0], ids[2], ids[1]])
    }

    @Test func reorderIgnoresSoundsThatAreGone() {
        let order = OutboxAction.ReorderSounds(senderId: UUID(), ids: [ids[1], UUID(), ids[0]])

        #expect(order.apply(to: [ids[0], ids[1]]) == [ids[1], ids[0]])
    }

    @Test func queuedUpdateShowsOnItsSoundOnly() {
        let edit = OutboxAction.UpdateSound(
            soundId: ids[1],
            senderId: UUID(),
            title: "Meow",
            emoji: "🐱",
            trimStartMs: 100,
            trimEndMs: 900
        )

        let list = SoundsStore.overlay([.update(edit)], on: sounds)

        #expect(list[1] == sounds[1].edited(title: "Meow", emoji: "🐱", trimStartMs: 100, trimEndMs: 900))
        #expect([list[0], list[2]] == [sounds[0], sounds[2]])
    }

    @Test func queuedDeleteAndReorderApplyInOrder() {
        let order = OutboxAction.ReorderSounds(senderId: UUID(), ids: [ids[2], ids[1], ids[0]])

        let list = SoundsStore.overlay([.delete(ids[1]), .reorder(order)], on: sounds)

        #expect(list.map(\.id) == [ids[2], ids[0]])
    }

    @Test(arguments: [OutboxAction.Kind.uploadSound, .updateSound, .deleteSound, .reorderSounds])
    func soundActionIsDroppedWhenPermanentAndHeldWhenRetryable(kind: OutboxAction.Kind) {
        #expect(Outbox.failure(of: kind, PostgrestError(code: "23514", message: "rejected")) == .drop)
        #expect(Outbox.failure(of: kind, BadPayload()) == .drop)
        #expect(Outbox.failure(of: kind, URLError(.notConnectedToInternet)) == .hold)
    }

    @Test func anotherAccountsUploadNeitherDropsNorBlocks() {
        #expect(Outbox.failure(of: .uploadSound, OtherSender()) == .skip)
    }

    @Test func notesNeverDropOrBlock() {
        #expect(Outbox.failure(of: .sendNote, BadPayload()) == .skip)
        #expect(Outbox.failure(of: .sendNote, URLError(.notConnectedToInternet)) == .skip)
    }

    @Test func queuedChangesShowOnlyForTheAccountThatMadeThem() {
        let adam = UUID()
        let other = UUID()
        let queued = [
            SoundsStore.Queued(id: UUID(), sender: adam, change: .delete(ids[0])),
            SoundsStore.Queued(id: UUID(), sender: other, change: .delete(ids[1])),
        ]

        let shown = { (user: UUID?) in
            SoundsStore.overlay(SoundsStore.changes(in: queued, by: user), on: sounds).map(\.id)
        }

        #expect(shown(adam) == [ids[1], ids[2]])
        #expect(shown(other) == [ids[0], ids[2]])
        #expect(shown(nil) == ids)
    }

    @Test(arguments: [OutboxAction.Kind.updateSound, .deleteSound, .reorderSounds])
    func changeIsHeldWhileSignedOut(kind: OutboxAction.Kind) async throws {
        let attempts = try await flushTwo(kind, signedIn: nil)

        #expect(attempts.first > 0)
        #expect(attempts.second == 0)
    }

    @Test(arguments: [OutboxAction.Kind.updateSound, .deleteSound, .reorderSounds])
    func anotherAccountsChangeIsSkippedAndKept(kind: OutboxAction.Kind) async throws {
        let attempts = try await flushTwo(kind, signedIn: UUID())

        #expect(attempts.first > 0)
        #expect(attempts.second > 0)
    }

    private func flushTwo(_ kind: OutboxAction.Kind, signedIn: UUID?) async throws -> (first: Int, second: Int) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [AcceptingServer.self]
        let client = try SupabaseClient(
            supabaseURL: #require(URL(string: "http://127.0.0.1:1")),
            supabaseKey: "test",
            options: .init(
                auth: .init(storage: StoredSession(user: signedIn), autoRefreshToken: false),
                global: .init(session: URLSession(configuration: configuration))
            )
        )
        let container = try ModelContainer(
            for: OutboxAction.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let outbox = Outbox(client: client, container: container)
        let actions = (0 ..< 2).map { _ in action(kind, sender: UUID()) }
        actions.forEach(container.mainContext.insert)

        await outbox.flush()

        #expect(try container.mainContext.fetchCount(FetchDescriptor<OutboxAction>()) == 2)
        return (actions[0].attempts, actions[1].attempts)
    }

    private func action(_ kind: OutboxAction.Kind, sender: UUID) -> OutboxAction {
        switch kind {
        case .updateSound:
            OutboxAction(kind: kind, payload: OutboxAction.UpdateSound(
                soundId: ids[0],
                senderId: sender,
                title: "Meow",
                emoji: nil,
                trimStartMs: 0,
                trimEndMs: 900
            ))
        case .deleteSound:
            OutboxAction(
                kind: kind,
                payload: OutboxAction.DeleteSound(soundId: ids[0], senderId: sender, audioPath: "")
            )
        default:
            OutboxAction(kind: kind, payload: OutboxAction.ReorderSounds(senderId: sender, ids: ids))
        }
    }
}

private final class AcceptingServer: URLProtocol {
    override static func canInit(with _: URLRequest) -> Bool { true }

    override static func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url,
              let response = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)
        else { return }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data("[]".utf8))
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

private struct StoredSession: AuthLocalStorage {
    let user: UUID?

    func store(key _: String, value _: Data) throws {}

    func remove(key _: String) throws {}

    func retrieve(key _: String) throws -> Data? {
        guard let user else { return nil }
        return try JSONEncoder().encode(Session(
            accessToken: "token",
            tokenType: "bearer",
            expiresIn: 3600,
            expiresAt: Date.distantFuture.timeIntervalSince1970,
            refreshToken: "refresh",
            user: User(
                id: user,
                appMetadata: [:],
                userMetadata: [:],
                aud: "authenticated",
                createdAt: .now,
                updatedAt: .now
            )
        ))
    }
}
