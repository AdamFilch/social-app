@testable import ButtercupKit
import Foundation
import Testing

extension SignedInTests {
    @Test func refreshAnsweredAfterLeavingDoesNotBringThePartnerBack() async throws {
        let session = try await signedIn(paired: true)
        Server.hold = ["/rest/v1/profiles"]
        let stale = Task { await session.refresh() }
        await held()
        Server.hold = []
        Server.paired = false

        try await session.leavePair()
        Server.release()
        _ = await stale.value

        #expect(session.partner == nil)
        #expect(session.state == .unpaired)
        #expect(session.endedPartner == nil)
    }

    @Test func refreshAnsweredAfterSignOutIsDropped() async throws {
        let session = try await signedIn(paired: true)
        Server.hold = ["/rest/v1/profiles"]
        let stale = Task { await session.refresh() }
        await held()
        Server.hold = []

        await session.signOut()
        Server.release()
        _ = await stale.value

        #expect(session.state == .signedOut)
        #expect(session.me == nil)
        #expect(session.partner == nil)
    }

    @Test func leaveAnsweredAfterSignOutStaysSignedOut() async throws {
        let session = try await signedIn(paired: true)
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.hold = ["/rpc/leave_pair"]
        let leaving = Task { try await session.leavePair() }
        await held()

        await session.signOut()
        Server.release()
        try await leaving.value

        #expect(session.state == .signedOut)
        #expect(resets == 1)
    }

    @Test func failedLeaveThatLandedShowsNoBanner() async throws {
        let session = try await signedIn(paired: true)
        Server.failing = ["/rpc/leave_pair": 500, "/rest/v1/profiles": 500, "/rest/v1/pairs": 500]
        await #expect(throws: (any Error).self) { try await session.leavePair() }
        #expect(session.partner != nil)
        Server.failing = [:]
        Server.paired = false

        await session.refresh()

        #expect(session.partner == nil)
        #expect(session.endedPartner == nil)
    }

    @Test func partnerLeavingShowsTheBanner() async throws {
        let session = try await signedIn(paired: true)
        Server.paired = false

        await session.refresh()

        #expect(session.endedPartner?.displayName == "Sam")
        session.dismissEnded()
    }

    @Test(arguments: [500, 429])
    func serverErrorDuringTokenRefreshKeepsTheSession(status: Int) async throws {
        let session = try await signedIn(expiresAt: 0, paired: true)
        var resets = 0
        session.onPairEnded = { resets += 1 }
        Server.failing = ["/auth/v1/token": status]

        await session.refresh()

        #expect(session.state == .ready)
        #expect(session.partner != nil)
        #expect(resets == 0)
    }

    @Test func previewAnsweredAfterSignOutIsDropped() async throws {
        let session = try await signedIn(paired: true)
        Server.hold = ["/rpc/invite_preview"]
        let preview = Task { await session.preview("ABCDEF") }
        await held()

        await session.signOut()
        Server.release()

        #expect(await preview.value == nil)
        #expect(session.pendingPreview == nil)
    }

    @Test func acceptAnsweredAfterSignOutShowsNoError() async throws {
        let session = try await signedIn(paired: true)
        Server.hold = ["/rpc/accept_invite"]
        let accept = Task { await session.acceptInvite("ABCDEF") }
        await held()

        await session.signOut()
        Server.release()
        await accept.value

        #expect(session.inviteError == nil)
    }

    @Test func queuedNoteAndSoundsAreNotSentByTheNextAccount() async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        let (notes, sounds) = (app.notes, app.sounds)
        Server.failing = ["/storage/v1/object/": 500]
        _ = try notes.send(imageData: Data("x".utf8))
        _ = try await sounds.sounds()
        await settle()

        await session.signOut()
        #expect(sounds.cached == nil)
        Server.failing = [:]
        Server.user = secondUser
        Server.paths = []
        try await session.signIn(email: "b@example.com", password: "password")
        await notes.outbox.flush()
        await settle()

        #expect(Server.hit("POST /storage/v1/object/").isEmpty)
        #expect(Server.hit("POST /rest/v1/notes").isEmpty)
        #expect(sounds.cached == nil)
    }

    @Test(arguments: ["notes", "sounds"])
    func resetDuringAnUploadWritesNoRow(table: String) async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        let (notes, sounds) = (app.notes, app.sounds)
        Server.hold = ["POST /storage/v1/object/\(table)"]
        if table == "notes" {
            _ = try notes.send(imageData: Data("x".utf8))
        } else {
            let file = FileManager.default.temporaryDirectory.appending(path: "clip.m4a")
            try Data("x".utf8).write(to: file)
            try sounds.save(fileURL: file, title: "Meow", durationMs: 1000)
        }
        await held()

        notes.reset()
        sounds.reset()
        Server.release()
        await until { !Server.hit("DELETE /storage/v1/object/\(table)").isEmpty }

        #expect(Server.hit("POST /rest/v1/\(table)").isEmpty)
        #expect(Server.hit("DELETE /storage/v1/object/\(table)").count == 1)
        #expect(sounds.pending.isEmpty)
        #expect(!sounds.uploadFailed)
    }

    @Test func resetStopsTheSoundDownloads() async throws {
        let session = try await signedIn(paired: true)
        let sounds = try stores(session).sounds
        Server.hold = ["GET /storage/v1/object/sounds"]
        _ = try await sounds.sounds()
        await held()

        sounds.reset()
        Server.release()
        await settle()

        #expect(Server.hit("GET /storage/v1/object/sounds").count == 1)
        #expect(!FileManager.default.fileExists(atPath: SoundsStore.directory.path()))
    }

    @Test func ringingRowFetchedBeforeResetIsIgnored() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        Server.hold = ["/rest/v1/calls"]
        let resync = Task { await calls.resync() }
        await held()

        calls.reset()
        Server.release()
        await resync.value

        #expect(calls.phase == .idle)
        #expect(calls.call == nil)
    }

    @Test func startThatFailsAfterResetShowsNoError() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        Server.failing = ["/functions/v1/start-call": 500]
        Server.hold = ["/functions/v1/start-call"]
        let start = Task { await calls.startCall(video: false) }
        await held()

        calls.reset()
        Server.release()
        await start.value

        #expect(calls.failure == nil)
    }

    @Test func answerThatFailsAfterResetShowsNoError() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        await calls.resync()
        Server.failing = ["/functions/v1/answer-call": 500]
        Server.hold = ["/functions/v1/answer-call"]
        let answer = Task { _ = await calls.answer(id: callA) }
        await held()

        calls.reset()
        Server.release()
        await answer.value

        #expect(calls.failure == nil)
    }

    @Test func answerReplyAfterResetLeavesTheNextRingAlone() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        await calls.resync()
        Server.hold = ["/functions/v1/answer-call"]
        let answer = Task { _ = await calls.answer(id: callA) }
        await held()

        calls.reset()
        Server.ringing = callB
        await calls.resync()
        Server.release()
        await answer.value

        #expect(calls.phase == .incoming)
        #expect(calls.call?.id == callB)
    }

    @Test func collidingRingAnsweredAfterResetIsIgnored() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        Server.incoming = true
        Server.hold = ["/functions/v1/start-call"]
        let start = Task { await calls.startCall(video: false) }
        await held()

        calls.reset()
        Server.release()
        await start.value

        #expect(calls.phase == .idle)
        #expect(calls.call == nil)
    }

    @Test func resetTellsCallKitTheSessionEnded() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        var ended = 0
        calls.onEvent = { if case .sessionEnded = $0 { ended += 1 } }

        calls.reset()

        #expect(ended == 1)
    }

    @Test func endThatFailsAfterResetShowsNoErrorAndRefetchesNothing() async throws {
        let calls = try await CallStore(session: signedIn(paired: true))
        await calls.resync()
        Server.failing = ["/functions/v1/end-call": 500]
        Server.hold = ["/functions/v1/end-call"]
        let end = Task { await calls.end() }
        await held()

        calls.reset()
        Server.paths = []
        Server.release()
        await end.value

        #expect(calls.failure == nil)
        #expect(calls.history == nil)
        #expect(Server.hit("GET /rest/v1/calls").isEmpty)
    }
}
