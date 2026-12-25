import Foundation

public struct Profile: Codable, Sendable, Identifiable {
    public let id: UUID
    public let displayName: String
    public let timeZone: String
    public let avatarTint: String?
    public let createdAt: Date

    enum CodingKeys: String, CodingKey {
        case id
        case displayName = "display_name"
        case timeZone = "time_zone"
        case avatarTint = "avatar_tint"
        case createdAt = "created_at"
    }
}

public struct InvitePreview: Sendable, Equatable, Identifiable {
    public let code: String
    public let inviterName: String
    public let inviterTint: String?
    public var id: String { code }
}

public struct PairCelebration: Sendable, Equatable {
    public var restored: Bool
}

struct PairingReply: Decodable {
    let error: String?
    let code: String?
    let expiresAt: Date?
    let inviterName: String?
    let inviterTint: String?
    let restored: Bool?

    enum CodingKeys: String, CodingKey {
        case error, code, restored
        case expiresAt = "expires_at"
        case inviterName = "inviter_name"
        case inviterTint = "inviter_tint"
    }
}
