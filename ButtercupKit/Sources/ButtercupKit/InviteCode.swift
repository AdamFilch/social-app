import Foundation

public enum InviteCode {
    private static let alphabet = Set("23456789ABCDEFGHJKMNPQRSTUVWXYZ")

    public static func parse(_ input: String) -> String? {
        let text = input.trimmingCharacters(in: .whitespacesAndNewlines)
        if let link = text.range(of: "buttercup://", options: .caseInsensitive) {
            let candidate = String(text[link.lowerBound...].prefix { !$0.isWhitespace })
            return code(from: candidate)
        }
        if let whole = code(from: text) { return whole }
        for token in text.split(whereSeparator: \.isWhitespace) where token.count == 7 && token.dropFirst(3).first == "-" {
            if let found = code(from: String(token)) { return found }
        }
        return nil
    }

    private static func code(from input: String) -> String? {
        var text = input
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
    public extension InviteCode {
        static func selfCheck() {
            for input in ["K7MQ2P", "k7m-q2p", "K7M Q2P", "  K7M-Q2P\n", "buttercup://invite/K7MQ2P"] {
                assert(parse(input) == "K7MQ2P", input)
            }
            for input in ["", "hello", "K0M-Q2P", "K7MQ2", "K7MQ2PX", "https://example.com", "https://example.com/invite/K7MQ2P", "buttercup://other/K7MQ2P", "ILO-234"] {
                assert(parse(input) == nil, input)
            }
            assert(parse("Pair with me on buttercup: K7M-Q2P buttercup://invite/K7MQ2P") == "K7MQ2P")
            assert(parse("Join with k7m-q2p please") == "K7MQ2P")
            assert(parse("Pair with me on buttercup: hello") == nil)
            assert(parse("sunday friend") == nil)
            assert(display("K7MQ2P") == "K7M-Q2P")
        }
    }
#endif
