@testable import ButtercupKit
import Foundation
import Testing

extension SignedInTests {
    @Test func hangingUpBeforeAnswerReturnsEndsTheCall() async throws {
        let store = try await callStore()
        Server.requests = []
        Server.hold = ["POST answer-call"]
        let answering = Task { await store.answer(id: callA) }
        await until { Server.held.count == 1 }

        await store.end()
        Server.release()
        _ = await answering.value

        #expect(store.phase == .idle)
        #expect(store.failure == nil)
        #expect(store.hasEnded(callA))
        #expect(Server.requests.count == 2)
        #expect(Server.sent("POST answer-call").count == 1)
        #expect(Server.sent("POST end-call").count == 1)
        #expect(Server.sent("POST end-call").allSatisfy { $0.contains(callA.uuidString) && $0.contains("\"ended\"") })
    }

    @Test func aNewCallClearsTheLastFailure() async throws {
        let store = try await callStore()
        store.failure = .unreachable
        Server.hold = ["POST start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { Server.held.count == 1 }

        #expect(store.failure == nil)

        await store.end()
        Server.release()
        await starting.value
    }

    @Test func answeringClearsTheLastFailure() async throws {
        let store = try await callStore()
        store.failure = .busy
        Server.hold = ["POST answer-call"]
        let answering = Task { await store.answer(id: callA) }
        await until { Server.held.count == 1 }

        #expect(store.failure == nil)

        await store.end()
        Server.release()
        _ = await answering.value
    }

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
        Server.hold = ["POST start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { Server.held.count == 1 }

        Task { await store.answer(id: callB) }
        await until { store.call?.id == callB }
        Server.release()
        await starting.value

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(Server.sent("POST end-call").allSatisfy { $0.contains(callA.uuidString) && $0.contains("cancelled") })
        #expect(Server.sent("POST end-call").count == 1)
    }

    @Test func aNewAnswerReplacesTheOneInFlight() async throws {
        let store = try await callStore()
        Server.hold = ["POST answer-call"]
        let first = Task { await store.answer(id: callA) }
        await until { Server.held.count == 1 }
        let second = Task { await store.answer(id: callB) }
        await until { Server.held.count == 2 }

        Server.release()
        await until { !Server.sent("POST end-call").isEmpty && store.call != nil }

        #expect(store.call?.id == callB)
        #expect(store.phase == .connecting)
        #expect(store.failure == nil)
        #expect(Server.sent("POST end-call").allSatisfy { $0.contains(callA.uuidString) && $0.contains("ended") })
        first.cancel()
        second.cancel()
        _ = await first.value
        _ = await second.value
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
        Server.hold = ["POST start-call"]
        let starting = Task { await store.startCall(video: false) }
        await until { Server.held.count == 1 }

        await store.end()
        Server.release()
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

    private func throwsWhenDropped(_ store: CallStore) {
        store.connect = { [weak store] room, _, _ in
            let end = ContinuousClock.now + .seconds(5)
            while store?.room === room, ContinuousClock.now < end {
                try await Task.sleep(for: .milliseconds(10))
            }
            throw URLError(.cancelled)
        }
    }

    @Test func aDroppedCallsFailureDoesNotEndTheRedialBeingAnswered() async throws {
        let store = try await callStore()
        throwsWhenDropped(store)
        let first = Task { await store.answer(id: callA) }
        await until { store.room != nil }
        Server.hold = ["POST answer-call"]
        let second = Task { await store.answer(id: callB) }
        _ = await first.value
        await until { !Server.held.isEmpty }

        #expect(store.phase == .connecting)
        #expect(store.failure == nil)

        Server.release()
        await until { store.call?.id == callB }
        #expect(store.call?.id == callB)
        second.cancel()
    }

    @Test func aDroppedCallsFailureDoesNotEndTheRedialBeingConnected() async throws {
        let store = try await callStore()
        throwsWhenDropped(store)
        let first = Task { await store.answer(id: callA) }
        await until { store.room != nil }

        let second = Task { await store.answer(id: callB) }
        _ = await first.value
        await until { store.call?.id == callB && store.room != nil }

        #expect(store.phase == .connecting)
        #expect(store.failure == nil)
        second.cancel()
    }

    @Test func decliningARedialKeepsTheCallBeingAnswered() async throws {
        let store = try await callStore()
        Server.hold = ["POST answer-call"]
        let answering = Task { await store.answer(id: callA) }
        await until { !Server.held.isEmpty }

        await store.end(callID: callB)

        #expect(store.phase == .connecting)
        #expect(Server.sent("POST end-call").contains { $0.contains(callB.uuidString) && $0.contains("declined") })
        answering.cancel()
    }

    @Test func callingBackAtOnceStillEndsTheAbandonedCall() async throws {
        let store = try await callStore()
        Server.hold = ["POST answer-call"]
        let answering = Task { await store.answer(id: callB) }
        await until { !Server.held.isEmpty }
        await store.end()
        let calling = Task { await store.startCall(video: false) }
        await until { store.call?.id == callA }

        Server.release()
        _ = await answering.value

        #expect(Server.sent("POST end-call").contains { $0.contains(callB.uuidString) })
        #expect(store.call?.id == callA)
        calling.cancel()
    }

    @Test func hangingUpWhileAnsweringShowsNoAlert() async throws {
        let store = try await callStore()
        await store.resync()
        Server.hold = ["POST answer-call"]
        let answering = Task { await store.answer(id: callA) }
        await until { !Server.held.isEmpty }
        Server.endStatus = 409

        await store.end()

        #expect(store.failure == nil)
        answering.cancel()
    }

    @Test func callingBackAfterADeclineThatNeverArrivedDeclinesAgain() async throws {
        let store = try await callStore()
        Server.endStatus = 500
        await store.end(callID: callA)
        Server.incoming = true
        Server.requests = []

        await store.startCall(video: false)

        #expect(Server.sent("POST end-call").contains { $0.contains("declined") })
        #expect(Server.sent("POST start-call").count == 2)
        #expect(store.failure == .unreachable)
        #expect(store.phase == .idle)
    }

    @Test func aMicrophoneFailureFromADroppedCallLeavesTheNextOneUnmuted() async throws {
        let store = try await callStore()
        store.micBlocked = { false }
        store.connect = { _, _, _ in }
        var fails: [CheckedContinuation<Void, Never>] = []
        store.publishMicrophone = { [weak store] _, _ in
            guard store?.call?.id == callA else { return }
            await withCheckedContinuation { fails.append($0) }
            throw URLError(.cancelled)
        }
        let first = Task { await store.answer(id: callA) }
        await until { !fails.isEmpty }
        await store.end()
        await store.answer(id: callB)

        fails.forEach { $0.resume() }
        _ = await first.value

        #expect(store.call?.id == callB)
        #expect(store.micOn)
    }

    @Test func unmutingWhileStillConnectingJoinsUnmuted() async throws {
        let store = try await callStore()
        store.micBlocked = { false }
        let answering = Task { await store.answer(id: callA) }
        await until { store.room != nil }

        await store.setMic(false)
        await store.setMic(true)

        #expect(store.micOn)
        answering.cancel()
    }

    @Test func aRingMissedWhileSubscribingIsFetched() async throws {
        let store = try await callStore()
        store.follow = { _, deliver in await deliver(nil) }

        await store.listen()

        #expect(store.phase == .incoming)
        #expect(store.call?.id == callA)
    }
}
