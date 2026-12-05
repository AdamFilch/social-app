import Foundation

public enum InviteCode {
    private static let alphabet = Set("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    public static func parse(_ input: String) -> String? {
        var text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let url = URL(string: text), url.scheme != nil {
            guard url.scheme == "buttercup", url.host() == "invite" else { return nil }
            text = url.lastPathComponent
        }
        let code = String(text.filter { $0 != "-" && !$0.isWhitespace }.uppercased())
        return code.count == 6 && code.allSatisfy(alphabet.contains) ? code : nil
    }

    public static func display(_ code: String) -> String {
        code.count == 6 ? "\(code.prefix(3))-\(code.suffix(3))" : code
    }
}

#if DEBUG
extension InviteCode {
    public static func selfCheck() {
        for input in ["K7MQ2P", "k7m-q2p", "K7M Q2P", "  K7M-Q2P\n", "buttercup://invite/K7MQ2P"] {
            assert(parse(input) == "K7MQ2P", input)
        }
        for input in ["", "hello", "K0M-Q2P", "K7MQ2", "K7MQ2PX", "https://example.com", "https://example.com/invite/K7MQ2P", "buttercup://other/K7MQ2P", "ILO-234"] {
            assert(parse(input) == nil, input)
        }
        assert(display("K7MQ2P") == "K7M-Q2P")
    }
}
#endif
