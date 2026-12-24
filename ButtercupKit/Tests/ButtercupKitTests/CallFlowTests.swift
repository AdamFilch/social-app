@testable import ButtercupKit
import Foundation
import Testing

extension SignedInTests {
    @Test func aDeclinedCallDoesNotRingAgain() async throws {
        let store = try await CallStore(session: signedIn())

        await store.end(callID: callA)
        await store.resync()

        #expect(store.hasEnded(callA))
        #expect(store.phase == .idle)
    }

    @Test func answeringASecondCallDropsTheHeldOne() async throws {
        let store = try await CallStore(session: signedIn())
        let first = Task { await store.answer(id: callA) }
        await until { store.call?.id == callA }

        let second = Task { await store.answer(id: callB) }
        await until { store.call?.id == callB }

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(Server.sent("POST answer-call").count == 2)
        first.cancel()
        second.cancel()
    }

    @Test func answeringWhileStartingACallAnswersIt() async throws {
        let store = try await CallStore(session: signedIn())
        Server.slow = ["start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { store.phase == .outgoing }

        let answering = Task { await store.answer(id: callB) }
        await until { store.call?.id == callB }
        await starting.value

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(Server.sent("POST end-call").isEmpty)
        answering.cancel()
    }

    @Test func anAnswerThatCannotProceedSaysSo() async throws {
        let store = try await CallStore(session: signedIn())
        Server.slow = ["answer-call"]
        let first = Task { await store.answer(id: callA) }
        await until { store.phase == .connecting }

        let proceeded = await store.answer(id: callB)

        #expect(!proceeded)
        first.cancel()
    }

    @Test func decliningAnotherCallKeepsTheHeldOne() async throws {
        let store = try await CallStore(session: signedIn())
        await store.resync()

        await store.end(callID: callB)

        #expect(store.call?.id == callA)
        #expect(Server.sent("POST end-call").contains { $0.contains(callB.uuidString) })
    }

    @Test func cancellingBeforeACollidingCallReturnsStillShowsIt() async throws {
        let store = try await CallStore(session: signedIn())
        Server.incoming = true
        Server.slow = ["start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { store.phase == .outgoing }

        await store.end()
        await starting.value

        #expect(store.phase == .incoming)
        #expect(store.call?.id == callA)
        #expect(Server.sent("POST end-call").isEmpty)
    }

    @Test func anAnswerOnAnotherPhoneStopsTheRinging() async throws {
        let store = try await CallStore(session: signedIn())
        await store.resync()
        Server.status = "answered"

        await store.resync()

        #expect(store.phase == .idle)
    }

    @Test func thisPhonesOwnAnsweredRowKeepsTheCall() async throws {
        let store = try await CallStore(session: signedIn())
        await store.resync()
        let answering = Task { await store.answer(id: callA) }
        await until { store.phase == .connecting }
        Server.status = "answered"

        await store.resync()

        #expect(store.phase == .connecting)
        answering.cancel()
    }

    @Test func mutingBeforeTheCallConnectsIsRemembered() async throws {
        let store = try await CallStore(session: signedIn())
        store.micBlocked = { false }

        await store.setMic(false)

        #expect(!store.micOn)
    }

    @Test func aBlockedMicrophoneStaysOff() async throws {
        let store = try await CallStore(session: signedIn())
        store.micBlocked = { true }

        await store.setMic(true)

        #expect(!store.micOn)
    }
}
