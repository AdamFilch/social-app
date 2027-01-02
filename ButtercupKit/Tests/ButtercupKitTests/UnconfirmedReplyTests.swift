@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

extension SignedInTests {
    private func queued(_ outbox: Outbox) throws -> Int {
        try outbox.context.fetchCount(FetchDescriptor<OutboxAction>())
    }

    private var stored: SoundRecord {
        SoundRecord(id: callA, senderId: callB, title: "Meow", audioPath: "a.m4a", durationMs: 1000)
    }

    private nonisolated static let changes: [(OutboxAction.Kind, String)] = [
        (.updateSound, "PATCH /rest/v1/sounds"),
        (.deleteSound, "DELETE /rest/v1/sounds"),
        (.reorderSounds, "POST /rest/v1/rpc/reorder_sounds"),
    ]

    private func queue(_ kind: OutboxAction.Kind, _ app: Stores) throws {
        switch kind {
        case .sendNote:
            _ = try app.notes.send(imageData: Data("x".utf8))
        case .uploadSound:
            let file = FileManager.default.temporaryDirectory.appending(path: "clip.m4a")
            try Data("x".utf8).write(to: file)
            try app.sounds.save(fileURL: file, title: "Meow", durationMs: 1000)
        case .updateSound:
            app.sounds.update(stored, title: "Purr", emoji: nil, trimStartMs: 0, trimEndMs: 900)
        case .deleteSound:
            app.sounds.delete(stored)
        case .reorderSounds:
            app.sounds.reorder([stored.id])
        }
    }

    private func flushed(_ outbox: Outbox, after request: String) async {
        await until { !Server.hit(request).isEmpty && !outbox.flushing }
        #expect(!Server.hit(request).isEmpty)
        #expect(!outbox.flushing)
    }

    private func loseTheLeaveReply(_ session: SessionStore) async {
        Server.failing = ["/rpc/leave_pair": 500, "/rest/v1/profiles": 500, "/rest/v1/pairs": 500]
        await #expect(throws: (any Error).self) { try await session.leavePair() }
        Server.failing = [:]
    }

    private func partnerLeaves(_ session: SessionStore) async {
        Server.paired = false
        await session.refresh()
    }

    @Test(arguments: [500, 429])
    func leaveWithAnExpiredTokenKeepsThePair(status: Int) async throws {
        let session = try await signedIn(expiresAt: 0, paired: true)
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.failing = ["/auth/v1/token": status]

        await #expect(throws: (any Error).self) { try await session.leavePair() }

        #expect(session.partner != nil)
        #expect(resets == 0)
        #expect(await session.isPaired() == nil)
        await #expect(throws: PostgrestError.self) { try await session.client.from("pairs").select().execute() }

        Server.failing = [:]
        await partnerLeaves(session)

        #expect(session.endedPartner?.displayName == "Sam")
        session.dismissEnded()
    }

    @Test func lostLeaveReplyThenRelaunchShowsNoBanner() async throws {
        let session = try await signedIn(paired: true)
        await loseTheLeaveReply(session)

        let relaunched = SessionStore(client: session.client)
        await partnerLeaves(relaunched)

        #expect(relaunched.state == .unpaired)
        #expect(relaunched.endedPartner == nil)
    }

    @Test func leaveThatFailedStillShowsALaterBanner() async throws {
        let session = try await signedIn(paired: true)
        Server.failing = ["/rpc/leave_pair": 500]
        await #expect(throws: (any Error).self) { try await session.leavePair() }
        Server.failing = [:]

        let relaunched = SessionStore(client: session.client)
        await partnerLeaves(relaunched)

        #expect(relaunched.endedPartner?.displayName == "Sam")
        relaunched.dismissEnded()
    }

    @Test func pairSeenAfterALostLeaveShowsALaterBanner() async throws {
        let session = try await signedIn(paired: true)
        await loseTheLeaveReply(session)

        await session.refresh()
        await partnerLeaves(session)

        #expect(session.endedPartner?.displayName == "Sam")
        session.dismissEnded()
    }

    @Test func refreshDuringALeaveKeepsTheIntent() async throws {
        let session = try await signedIn(paired: true)
        Server.hold = ["/rpc/leave_pair"]
        let leaving = Task { try await session.leavePair() }
        await held()
        await session.refresh()

        let relaunched = SessionStore(client: session.client)
        await partnerLeaves(relaunched)

        #expect(relaunched.endedPartner == nil)
        Server.release()
        try await leaving.value
    }

    @Test func profilesReplyWithoutMeIsIgnored() async throws {
        let session = try await signedIn(paired: true)
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.blank = true

        await session.refresh()

        #expect(session.partner != nil)
        #expect(resets == 0)
    }

    @Test func profilesReadBeforePairingDoNotEndIt() async throws {
        let session = try await signedIn()
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.hold = ["/rest/v1/profiles"]
        let stale = Task { await session.refresh() }
        await held()
        Server.hold = []
        Server.paired = true
        await session.refresh()

        Server.release()
        _ = await stale.value

        #expect(session.partner != nil)
        #expect(session.endedPartner == nil)
        #expect(resets == 0)
    }

    @Test func aDifferentPartnerEndsTheOldPair() async throws {
        let session = try await signedIn(paired: true)
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.partner = thirdUser

        await session.refresh()

        #expect(session.partner?.id.uuidString == thirdUser)
        #expect(session.endedPartner == nil)
        #expect(resets == 1)
    }

    @Test(arguments: [OutboxAction.Kind.sendNote, .uploadSound])
    func queueIsNotSentOnceThePartnerHasLeft(kind: OutboxAction.Kind) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.failing = ["/storage/v1/object/": 500]
        try queue(kind, app)
        await flushed(app.notes.outbox, after: "POST /storage/v1/object/")
        Server.failing = [:]
        Server.paired = false
        Server.paths = []

        await app.notes.outbox.flush()

        #expect(Server.hit("POST /storage/v1/object/").isEmpty)
        #expect(Server.hit("POST /rest/v1/").isEmpty)
        #expect(try queued(app.notes.outbox) == 0)
        session.dismissEnded()
    }

    @Test(arguments: [OutboxAction.Kind.sendNote, .uploadSound])
    func queueWaitsForAConfirmedPairThenSends(kind: OutboxAction.Kind) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.failing = ["/rest/v1/profiles": 500]
        Server.paths = []
        try queue(kind, app)
        await flushed(app.notes.outbox, after: "GET /rest/v1/profiles")

        #expect(Server.hit("POST /storage/v1/object/").isEmpty)
        #expect(try queued(app.notes.outbox) == 1)

        Server.failing = [:]
        await app.notes.outbox.flush()

        #expect(Server.hit("POST /storage/v1/object/").count == 1)
        #expect(try queued(app.notes.outbox) == 0)
    }

    @Test(arguments: [OutboxAction.Kind.sendNote, .uploadSound])
    func notPairedDropsTheActionAndItsUpload(kind: OutboxAction.Kind) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        var asked = 0
        app.notes.outbox.onNotPaired = { asked += 1 }
        Server.notPaired = true

        try queue(kind, app)
        await flushed(app.notes.outbox, after: "DELETE /storage/v1/object/")

        #expect(Server.hit("DELETE /storage/v1/object/").count == 1)
        #expect(try queued(app.notes.outbox) == 0)
        #expect(asked == 1)
    }

    @Test(arguments: changes)
    func soundChangeWaitsForAConfirmedPairThenSends(kind: OutboxAction.Kind, request: String) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.failing = ["/rest/v1/profiles": 500]
        Server.paths = []
        try queue(kind, app)
        await flushed(app.notes.outbox, after: "GET /rest/v1/profiles")

        #expect(Server.hit(request).isEmpty)
        #expect(try queued(app.notes.outbox) == 1)

        Server.failing = [:]
        await app.notes.outbox.flush()

        #expect(Server.hit(request).count == 1)
        #expect(try queued(app.notes.outbox) == 0)
    }

    @Test(arguments: changes)
    func soundChangeIsNotSentOnceThePartnerHasLeft(kind: OutboxAction.Kind, request: String) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.failing = ["/rest/v1/profiles": 500]
        Server.paths = []
        try queue(kind, app)
        await flushed(app.notes.outbox, after: "GET /rest/v1/profiles")
        Server.failing = [:]
        Server.paired = false

        await app.notes.outbox.flush()

        #expect(Server.hit(request).isEmpty)
        #expect(try queued(app.notes.outbox) == 0)
        session.dismissEnded()
    }

    @Test func resetDuringAReorderSendsNoOrder() async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.hold = ["GET /rest/v1/sounds"]
        try queue(.reorderSounds, app)
        await held()

        app.notes.reset()
        app.sounds.reset()
        Server.release()
        await settle()

        #expect(Server.hit("POST /rest/v1/rpc/reorder_sounds").isEmpty)
    }

    @Test func resetDuringADuplicateUploadKeepsTheStoredFile() async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        Server.failing = ["POST /storage/v1/object/notes": 409]
        Server.hold = ["POST /storage/v1/object/notes"]
        try queue(.sendNote, app)
        await held()

        app.notes.reset()
        Server.release()
        await settle()

        #expect(Server.hit("DELETE /storage/v1/object/notes").isEmpty)
    }

    @Test func callHistoryIsKeptWhenTheReloadFails() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        await calls.loadHistory()
        #expect(calls.history?.count == 1)
        Server.failing = ["/rest/v1/calls": 500]

        await calls.loadHistory()

        #expect(calls.history?.count == 1)
    }

    @Test(arguments: [
        ("/auth/v1/token", false),
        ("/realtime/v1/websocket", false),
        ("/rest/v1/notes", true),
        ("/storage/v1/object/notes/x", true),
        ("/functions/v1/start-call", true),
    ])
    func onlyAnonymousDataRequestsAreRefused(path: String, refused: Bool) throws {
        var request = try URLRequest(url: #require(URL(string: "http://127.0.0.1:1" + path)))
        request.setValue("key", forHTTPHeaderField: "apikey")
        request.setValue("Bearer key", forHTTPHeaderField: "Authorization")
        #expect(SignedRequestsOnly.canInit(with: request) == refused)

        request.setValue("Bearer user-token", forHTTPHeaderField: "Authorization")
        #expect(!SignedRequestsOnly.canInit(with: request))
    }

    @Test func aLinkOpenedAfterThePartnerLeftFillsThePairScreen() async throws {
        let session = try await signedIn(paired: true)
        #expect(session.state == .ready)
        Server.paired = false

        try await session.openInvite(#require(URL(string: "buttercup://invite/ABC234")))

        #expect(session.prefill == InviteCode.display("ABC234"))
        #expect(!session.linkWhilePaired)
    }

    @Test func aSessionThatEndsByItselfClearsTheInvite() async throws {
        let session = try await signedIn()
        session.prefill = "ABC 234"
        session.inviteError = "x"
        session.pendingPreview = InvitePreview(code: "ABC234", inviterName: "Sam", inviterTint: nil)
        session.celebration = PairCelebration(restored: false)
        try await session.client.auth.signOut()

        await session.refresh()

        #expect(session.state == .signedOut)
        #expect(session.prefill == nil)
        #expect(session.inviteError == nil)
        #expect(session.pendingPreview == nil)
        #expect(session.celebration == nil)
    }

    @Test func privateMediaNeverReachesAHttpCache() async throws {
        let url = try #require(URL(string: "http://127.0.0.1:1/storage/v1/object/notes/old.heic"))
        let response = try #require(HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil))
        let cache = URLCache(memoryCapacity: 1_000_000, diskCapacity: 0)
        cache.storeCachedResponse(
            CachedURLResponse(response: response, data: Data("x".utf8)), for: URLRequest(url: url)
        )
        await until { cache.cachedResponse(for: URLRequest(url: url)) != nil }
        #expect(cache.cachedResponse(for: URLRequest(url: url)) != nil)

        let network = SignedRequestsOnly.network(purging: cache)

        await until { cache.cachedResponse(for: URLRequest(url: url)) == nil }
        #expect(cache.cachedResponse(for: URLRequest(url: url)) == nil)
        #expect(network.configuration.urlCache == nil)
    }
}
