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
}
