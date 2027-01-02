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
    static let tokenKey = "registeredApnsToken"
    var uploadWait: Duration = .seconds(2)
    var removalLimit: Duration = .seconds(5)

    private let session: SessionStore
    private let env: String
    private var apnsToken: String?
    private var voipToken: String?
    private var uploading: Task<Void, Never>?

    public init(session: SessionStore, production: Bool) {
        self.session = session
        env = production ? "production" : "sandbox"
        session.beforeSignOut.append { [weak self] in await self?.remove() }
    }

    public func set(apns: String? = nil, voip: String? = nil) async {
        apnsToken = apns ?? apnsToken
        voipToken = voip ?? voipToken
        await upload()
    }

    public func upload() async {
        guard !session.signingOut, let apnsToken, let voipToken, let userID = session.me?.id else { return }
        let row = Row(userId: userID, apnsToken: apnsToken, voipToken: voipToken, apnsEnv: env)
        let previous = uploading
        let upload = Task {
            await previous?.value
            guard !session.signingOut else { return }
            do {
                try await session.client.from("devices").upsert(row, onConflict: "user_id,apns_token").execute()
                UserDefaults.standard.set(apnsToken, forKey: Self.tokenKey)
            } catch {}
        }
        uploading = upload
        await upload.value
    }

    private func remove() async {
        let deadline = ContinuousClock.now + removalLimit
        if let uploading {
            await giveUp(after: uploadWait) { await uploading.value }
            uploading.cancel()
        }
        guard let token = apnsToken ?? UserDefaults.standard.string(forKey: Self.tokenKey),
              let userID = session.me?.id else { return }
        let client = session.client
        await giveUp(after: deadline - .now) {
            _ = try? await client.from("devices").delete()
                .eq("user_id", value: userID)
                .eq("apns_token", value: token)
                .execute()
        }
    }
}
