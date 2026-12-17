import Foundation

public struct VoipPayload: Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        case ring(callerName: String, video: Bool)
        case cancel
    }

    public let callID: UUID
    public let kind: Kind

    public init?(_ payload: [AnyHashable: Any]) {
        guard let id = (payload["call_id"] as? String).flatMap(UUID.init(uuidString:)) else { return nil }
        switch payload["type"] as? String {
        case "ring":
            let name = payload["caller_name"] as? String ?? ""
            kind = .ring(callerName: name, video: payload["kind"] as? String == "video")
        case "cancel": kind = .cancel
        default: return nil
        }
        callID = id
    }
}
