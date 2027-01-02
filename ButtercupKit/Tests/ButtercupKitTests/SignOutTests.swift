@testable import ButtercupKit
import Foundation
import Testing

extension SignedInTests {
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
        #expect(Server.requests[delete].lowercased().contains("user_id=eq.\(firstUser)"))
        #expect(!session.isSignedIn)

        Server.user = secondUser
        try await session.signIn(email: "b@example.com", password: "password")
        Server.requests = []
        await devices.upload()
        #expect(Server.sent("POST devices").contains { $0.lowercased().contains(secondUser) })
    }

    @Test func signOutDeletesTheLastRegisteredTokenBeforeApnsReturns() async throws {
        let session = try await signedIn()
        do {
            let earlier = DeviceRegistrar(session: session, production: false)
            await earlier.set(apns: "aaa", voip: "vvv")
        }
        let relaunched = DeviceRegistrar(session: session, production: false)
        Server.requests = []

        await session.signOut()

        #expect(Server.sent("DELETE devices").contains { $0.contains("apns_token=eq.aaa") })
        withExtendedLifetime(relaunched) {}
    }

    @Test func removingTheDeviceGivesUpWhenTheTokenRefreshStalls() async throws {
        let session = try await signedIn(expiresAt: 1_000_000_000)
        let devices = DeviceRegistrar(session: session, production: false)
        await devices.set(apns: "aaa", voip: "vvv")
        Server.hang = ["POST token", "DELETE devices"]

        let took = await ContinuousClock().measure {
            for step in session.beforeSignOut {
                await step()
            }
        }

        #expect(took < .seconds(7))
        withExtendedLifetime(devices) {}
    }

    @Test func signOutFinishesWhenTheServerNeverAnswers() async throws {
        let session = try await signedIn()
        Server.hang = ["POST logout"]

        let took = await ContinuousClock().measure { await session.signOut() }

        #expect(took < .seconds(7))
        #expect(!session.isSignedIn)
        #expect(session.state == .signedOut)
    }

    @Test func signOutDeclinesARingingCallFirst() async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        await store.resync()
        #expect(store.phase == .incoming)
        Server.requests = []

        await session.signOut()

        let end = try #require(Server.requests.firstIndex { $0.hasPrefix("POST end-call") })
        let logout = try #require(Server.requests.firstIndex { $0.hasPrefix("POST logout") })
        #expect(end < logout)
        #expect(Server.requests[end].contains("declined"))
        #expect(store.phase == .idle)
    }

    @Test(arguments: ["start-call", "answer-call"], [false, true])
    func signOutEndsACallStillBeingPlacedBeforeLogout(request: String, hungUpFirst: Bool) async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        Server.requests = []
        Server.hold = ["POST \(request)"]
        let placing = Task {
            if request == "start-call" { await store.startCall(video: false) } else { await store.answer(id: callA) }
        }
        await until { !Server.held.isEmpty }
        if hungUpFirst { await store.end() }
        let leaving = Task { await session.signOut() }
        try await Task.sleep(for: .milliseconds(300))

        Server.release()
        await leaving.value
        await placing.value

        let end = try #require(Server.requests.firstIndex { $0.hasPrefix("POST end-call") })
        let logout = try #require(Server.requests.firstIndex { $0.hasPrefix("POST logout") })
        #expect(end < logout)
        #expect(Server.requests[end].contains(callA.uuidString))
        #expect(Server.requests[end].contains(request == "start-call" ? "cancelled" : "ended"))
        #expect(!session.isSignedIn)
        #expect(store.phase == .idle)
        #expect(store.call == nil)
    }

    @Test(arguments: [false, true])
    func signOutEndsACallThePartnerAnsweredBeforeTheReply(hungUpFirst: Bool) async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        Server.requests = []
        Server.answered = true
        Server.hold = ["POST start-call"]
        let placing = Task { await store.startCall(video: false) }
        await until { !Server.held.isEmpty }
        if hungUpFirst { await store.end() }
        let leaving = Task { await session.signOut() }
        try await Task.sleep(for: .milliseconds(300))

        Server.release()
        await leaving.value
        await placing.value

        let ended = try #require(Server.requests.firstIndex {
            $0.hasPrefix("POST end-call") && $0.contains(#""ended""#)
        })
        let logout = try #require(Server.requests.firstIndex { $0.hasPrefix("POST logout") })
        #expect(ended < logout)
        #expect(Server.sent("POST end-call").count == 2)
        #expect(store.failure == nil)
    }

    @Test(arguments: ["cancelled", "missed", "declined"])
    func aRefusedHangUpEndsTheAnsweredCallUnlessDeclining(reason: String) async throws {
        let store = try await callStore()
        await store.resync()
        Server.requests = []
        Server.answered = true

        await store.end(reason)

        #expect(Server.sent("POST end-call").count == (reason == "declined" ? 1 : 2))
        #expect(Server.sent("POST end-call").contains { $0.contains(#""ended""#) } == (reason != "declined"))
        #expect(store.failure == nil)
    }

    @Test func aRefusedHangUpLeavesTheRedialledCallAlone() async throws {
        let store = try await callStore()
        let first = Task { await store.startCall(video: false) }
        await until { store.call?.id == callA }
        Server.hold = ["POST end-call"]
        let hangingUp = Task { await store.end() }
        await until { !Server.held.isEmpty }
        let redial = Task { await store.startCall(video: false) }
        await until { store.call?.id == callA }

        Server.answered = true
        Server.release()
        await hangingUp.value

        #expect(!Server.sent("POST end-call").contains { $0.contains(#""ended""#) })
        #expect(store.call?.id == callA)
        first.cancel()
        redial.cancel()
    }

    @Test func signOutGivesUpOnACallThatIsNeverPlaced() async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        Server.hang = ["POST start-call"]
        let placing = Task { await store.startCall(video: false) }
        await until { !Server.sent("POST start-call").isEmpty }

        let took = await ContinuousClock().measure { await session.signOut() }

        #expect(took < .seconds(7))
        #expect(!session.isSignedIn)
        #expect(store.phase == .idle)
        #expect(store.failure == nil)
        placing.cancel()
    }

    @Test func aCollidingCallDuringSignOutIsDeclinedWithoutRinging() async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        var rang = false
        store.onEvent = { if case .incoming = $0 { rang = true } }
        Server.incoming = true
        Server.hold = ["POST start-call"]
        let placing = Task { await store.startCall(video: false) }
        await until { !Server.held.isEmpty }
        let leaving = Task { await session.signOut() }
        try await Task.sleep(for: .milliseconds(300))

        Server.release()
        await leaving.value
        await placing.value

        let end = try #require(Server.requests.firstIndex { $0.hasPrefix("POST end-call") })
        let logout = try #require(Server.requests.firstIndex { $0.hasPrefix("POST logout") })
        #expect(end < logout)
        #expect(Server.requests[end].contains("declined"))
        #expect(!rang)
        #expect(store.phase == .idle)
        #expect(store.call == nil)
    }

    @Test func aRingDuringSignOutDoesNotReachTheNextAccount() async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        Server.hold = ["POST logout"]
        let leaving = Task { await session.signOut() }
        await until { !Server.held.isEmpty }

        await store.resync()

        #expect(store.phase == .idle)
        #expect(await !store.answer(id: callA))
        Server.release()
        await leaving.value
        #expect(store.phase == .idle)
        #expect(store.call == nil)
    }

    @Test func aSessionThatEndsByItselfClearsTheCall() async throws {
        let session = try await signedIn()
        let store = CallStore(session: session)
        await store.resync()
        await store.loadHistory()
        #expect(store.phase == .incoming)

        try await session.client.auth.signOut()
        await session.refresh()

        #expect(store.phase == .idle)
        #expect(store.history == nil)
    }

    @Test func signOutWaitsForAnUploadBeforeDeleting() async throws {
        let session = try await signedIn()
        let devices = DeviceRegistrar(session: session, production: false)
        devices.uploadWait = .seconds(60)
        devices.removalLimit = .seconds(60)
        Server.hold = ["POST devices"]
        let uploading = Task { await devices.set(apns: "ccc", voip: "vvv") }
        await until { !Server.held.isEmpty }
        let leaving = Task { await session.signOut() }
        try await Task.sleep(for: .milliseconds(300))

        #expect(!Server.sent("DELETE devices").contains { $0.contains("apns_token=eq.ccc") })

        Server.release()
        await uploading.value
        await leaving.value
        #expect(Server.sent("DELETE devices").contains { $0.contains("apns_token=eq.ccc") })
    }
}
