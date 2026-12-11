import Testing
@testable import ButtercupKit

struct InviteCodeTests {
    @Test(arguments: ["K7MQ2P", "k7m-q2p", "K7M Q2P", "  K7M-Q2P\n", "buttercup://invite/K7MQ2P"])
    func parsesValidForms(input: String) {
        #expect(InviteCode.parse(input) == "K7MQ2P")
    }

    @Test(arguments: ["", "hello", "K0M-Q2P", "K7MQ2", "K7MQ2PX", "https://example.com", "https://example.com/invite/K7MQ2P", "buttercup://other/K7MQ2P", "ILO-234", "sunday friend"])
    func rejectsInvalidForms(input: String) {
        #expect(InviteCode.parse(input) == nil)
    }

    @Test(arguments: ["Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P", "Join with k7m-q2p please"])
    func findsCodeInsideText(input: String) {
        #expect(InviteCode.parse(input) == "K7MQ2P")
    }

    @Test func ignoresTextWithoutCode() {
        #expect(InviteCode.parse("Pair with me on buttercup: hello") == nil)
    }

    @Test func displayInsertsDash() {
        #expect(InviteCode.display("K7MQ2P") == "K7M-Q2P")
        #expect(InviteCode.display("K7M") == "K7M")
    }
}
