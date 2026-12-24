import Foundation
import Supabase

private struct Row: Encodable {
    let userId: UUID
    let apnsToken: String
    let voipToken: String
    let apnsEnv: String

    enum CodingKeys: String, CodingKey {
        case userId = "user_id", apnsToken = "apns_token", voipToken = "voip_token", apnsEnv = "apns_env"
    }
}

@MainActor
public final class DeviceRegistrar {
    private let session: SessionStore
    private let env: String
    private var apnsToken: String?
    private var voipToken: String?

    public init(session: SessionStore, production: Bool) {
        self.session = session
        env = production ? "production" : "sandbox"
        session.beforeSignOut = { [weak self] in await self?.remove() }
    }

    public func set(apns: String? = nil, voip: String? = nil) async {
        apnsToken = apns ?? apnsToken
        voipToken = voip ?? voipToken
        await upload()
    }

    public func upload() async {
        guard let apnsToken, let voipToken, let userID = session.me?.id else { return }
        let row = Row(userId: userID, apnsToken: apnsToken, voipToken: voipToken, apnsEnv: env)
        _ = try? await session.client.from("devices").upsert(row, onConflict: "user_id,apns_token").execute()
    }

    private func remove() async {
        guard let apnsToken, let userID = session.me?.id else { return }
        let delete = Task {
            _ = try? await session.client.from("devices").delete()
                .eq("user_id", value: userID)
                .eq("apns_token", value: apnsToken)
                .execute()
        }
        let limit = Task {
            try? await Task.sleep(for: .seconds(5))
            delete.cancel()
        }
        await delete.value
        limit.cancel()
    }
}
