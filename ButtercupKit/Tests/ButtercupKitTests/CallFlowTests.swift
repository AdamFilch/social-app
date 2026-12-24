@testable import ButtercupKit
import Foundation
import Testing

extension SignedInTests {
    @Test func aDeclinedCallDoesNotRingAgain() async throws {
        let store = try await callStore()

        await store.end(callID: callA)
        await store.resync()

        #expect(store.hasEnded(callA))
        #expect(store.phase == .idle)
    }

    @Test func answeringASecondCallDropsTheHeldOne() async throws {
        let store = try await callStore()
        Task { await store.answer(id: callA) }
        await until { store.call?.id == callA }

        Task { await store.answer(id: callB) }
        await until { store.call?.id == callB }

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(Server.sent("POST answer-call").count == 2)
    }

    @Test func answeringWhileStartingACallAnswersIt() async throws {
        let store = try await callStore()
        Server.slow = ["start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { store.phase == .outgoing }

        Task { await store.answer(id: callB) }
        await until { store.call?.id == callB }
        await starting.value

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(Server.sent("POST end-call").isEmpty)
    }

    @Test func anAnswerThatCannotProceedSaysSo() async throws {
        let store = try await callStore()
        Server.slow = ["answer-call"]
        Task { await store.answer(id: callA) }
        await until { store.phase == .connecting }

        let proceeded = await store.answer(id: callB)

        #expect(!proceeded)
    }

    @Test func decliningAnotherCallKeepsTheHeldOne() async throws {
        let store = try await callStore()
        await store.resync()

        await store.end(callID: callB)

        #expect(store.call?.id == callA)
        #expect(Server.sent("POST end-call").contains { $0.contains(callB.uuidString) })
    }

    @Test func cancellingBeforeACollidingCallReturnsStillShowsIt() async throws {
        let store = try await callStore()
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
        let store = try await callStore()
        await store.resync()
        Server.status = "answered"

        await store.resync()

        #expect(store.phase == .idle)
    }

    @Test func thisPhonesOwnAnsweredRowKeepsTheCall() async throws {
        let store = try await callStore()
        await store.resync()
        Task { await store.answer(id: callA) }
        await until { store.phase == .connecting }
        Server.status = "answered"

        await store.resync()

        #expect(store.phase == .connecting)
    }

    @Test func mutingBeforeTheCallConnectsIsRemembered() async throws {
        let store = try await callStore()
        store.micBlocked = { false }

        await store.setMic(false)

        #expect(!store.micOn)
    }

    @Test func aBlockedMicrophoneStaysOff() async throws {
        let store = try await callStore()
        store.micBlocked = { true }

        await store.setMic(true)

        #expect(!store.micOn)
    }
}
