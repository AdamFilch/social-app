import Foundation
import Observation
import Supabase

public struct Invite: Sendable, Equatable {
    public let code: String
    public let expiresAt: Date
    public var display: String { InviteCode.display(code) }
    public var url: URL { URL(string: "buttercup://invite/\(code)")! }
}

@Observable @MainActor
public final class SessionStore {
    public enum State: Equatable {
        case loading, offline, signedOut, needsName, unpaired, ready
    }

    public static let tints = ["NotePaperBlue", "NotePaperPink", "NotePaperGreen", "NotePaperLilac", "NotePaperYellow"]

    public let client: SupabaseClient
    public private(set) var state: State = .loading
    public private(set) var me: Profile?
    public private(set) var partner: Profile?
    public private(set) var pairedAt: Date?
    public var inviteError: String?
    public var pendingPreview: InvitePreview?
    public var prefill: String?
    public var celebration: PairCelebration?
    public var linkWhilePaired = false
    public private(set) var endedPartner: Profile?
    public private(set) var endedTint: String?
    public var onPairEnded: (@MainActor () -> Void)?
    @ObservationIgnored var beforeSignOut: [@MainActor () async -> Void] = []
    @ObservationIgnored var onSessionEnd: [@MainActor () -> Void] = []
    public private(set) var signingOut = false
    public private(set) var previewing = false
    public private(set) var accepting = false
    private var restoredHint: Bool?
    private var unpairedSince = Date()
    private var leftOnPurpose = false
    private var leaving = false
    private var epoch = 0
    private var pendingInviteCode: String? {
        get { UserDefaults.standard.string(forKey: "pendingInviteCode") }
        set {
            if let newValue { UserDefaults.standard.set(newValue, forKey: "pendingInviteCode") } else { UserDefaults.standard.removeObject(forKey: "pendingInviteCode") }
        }
    }

    public convenience init() {
        let info = Bundle.main.infoDictionary ?? [:]
        self.init(client: SupabaseClient(
            supabaseURL: URL(string: info["SUPABASE_URL"] as? String ?? "")!,
            supabaseKey: info["SUPABASE_ANON_KEY"] as? String ?? "",
            options: .init(global: .init(session: SignedRequestsOnly.network()))
        ))
    }

    public init(client: SupabaseClient) {
        self.client = client
        if client.auth.currentSession != nil { loadCache() }
    }

    public var isSignedIn: Bool { client.auth.currentSession != nil }

    @discardableResult
    public func refresh() async -> Bool {
        let was = state
        let started = epoch
        let user: User
        do {
            user = try await client.auth.session.user
        } catch {
            guard started == epoch else { return false }
            if client.auth.currentSession != nil {
                restore()
                return false
            }
            epoch += 1
            leftOnPurpose = false
            me = nil
            partner = nil
            pairedAt = nil
            endedPartner = nil
            endedTint = nil
            pendingPreview = nil
            prefill = nil
            inviteError = nil
            celebration = nil
            Self.defaults?.removeObject(forKey: Self.savedKey)
            state = .signedOut
            if was != .signedOut { onPairEnded?() }
            onSessionEnd.forEach { $0() }
            return false
        }
        let fetched: [Profile]? = try? await client.from("profiles").select().execute().value
        guard started == epoch else { return false }
        guard let profiles = fetched, profiles.contains(where: { $0.id == user.id }) else {
            restore()
            return false
        }
        let pairs: [[String: Date]]? = try? await client.from("pairs").select("created_at").is("ended_at", value: nil).execute().value
        guard started == epoch else { return false }
        apply(profiles, user: user.id)
        pairedAt = pairs?.first?["created_at"]
        save()
        applyState(was: was)
        return partner != nil
    }

    private func applyState(was: State) {
        if me?.displayName.isEmpty ?? true {
            state = .needsName
        } else if partner == nil {
            if state != .unpaired { unpairedSince = .now }
            state = .unpaired
            if let code = pendingInviteCode {
                pendingInviteCode = nil
                prefill = InviteCode.display(code)
            }
        } else {
            pendingInviteCode = nil
            pendingPreview = nil
            inviteError = nil
            if was == .unpaired, celebration == nil {
                celebration = PairCelebration(restored: restoredHint ?? ((pairedAt ?? .now) < unpairedSince))
            }
            state = .ready
            Task { await pickTintIfNeeded() }
        }
    }

    public func signInWithApple(idToken: String, nonce: String, givenName: String?) async throws {
        try await client.auth.signInWithIdToken(credentials: .init(provider: .apple, idToken: idToken, nonce: nonce))
        if let givenName, !givenName.isEmpty {
            try await client.auth.update(user: .init(data: ["given_name": .string(givenName)]))
        }
        await refresh()
    }

    #if DEBUG
        public func signIn(email: String, password: String) async throws {
            try await client.auth.signIn(email: email, password: password)
            await refresh()
        }
    #endif

    public func saveName(_ name: String, tint: String) async throws {
        guard let me else { return }
        try await client.from("profiles")
            .update(["display_name": name, "time_zone": TimeZone.current.identifier, "avatar_tint": tint])
            .eq("id", value: me.id)
            .execute()
        await refresh()
    }

    public var appleGivenName: String? {
        client.auth.currentUser?.userMetadata["given_name"]?.stringValue
    }

    public func invite(new: Bool = false) async throws -> Invite {
        let reply: PairingReply = try await client.rpc("pair_invite", params: ["p_new": new]).execute().value
        guard let code = reply.code, let expiresAt = reply.expiresAt else { throw URLError(.badServerResponse) }
        return Invite(code: code, expiresAt: expiresAt)
    }

    public func isPaired() async -> Bool? {
        guard let rows: [[String: String]] = try? await client.from("pairs").select("id").is("ended_at", value: nil).execute().value else { return nil }
        return !rows.isEmpty
    }

    @discardableResult
    public func preview(_ input: String) async -> InvitePreview? {
        inviteError = nil
        guard let code = InviteCode.parse(input) else {
            inviteError = "That's not a buttercup code. Check it and try again"
            return nil
        }
        previewing = true
        defer { previewing = false }
        let started = epoch
        let reply: PairingReply
        do {
            reply = try await client.rpc("invite_preview", params: ["p_code": code]).execute().value
        } catch {
            guard started == epoch else { return nil }
            inviteError = "Couldn't check that code. Check your connection and try again"
            return nil
        }
        guard started == epoch else { return nil }
        if let error = reply.error {
            await fail(error)
            return nil
        }
        guard let name = reply.inviterName else { return nil }
        let preview = InvitePreview(code: code, inviterName: name, inviterTint: reply.inviterTint)
        pendingPreview = preview
        return preview
    }

    public func openInvite(_ url: URL) async {
        guard url.scheme == "buttercup", url.host() == "invite", let code = InviteCode.parse(url.absoluteString) else { return }
        if state == .ready { await refresh() }
        if state == .ready {
            linkWhilePaired = true
        } else if state == .unpaired {
            prefill = InviteCode.display(code)
        } else {
            pendingInviteCode = code
        }
    }

    public func acceptInvite(_ code: String) async {
        inviteError = nil
        accepting = true
        defer { accepting = false }
        let started = epoch
        let reply: PairingReply
        do {
            reply = try await client.rpc("accept_invite", params: ["p_code": code]).execute().value
        } catch {
            guard started == epoch else { return }
            pendingPreview = nil
            inviteError = "Couldn't check that code. Check your connection and try again"
            return
        }
        guard started == epoch else { return }
        pendingPreview = nil
        if let error = reply.error {
            await fail(error)
            return
        }
        restoredHint = reply.restored
        await refresh()
        restoredHint = nil
    }

    private func fail(_ error: String) async {
        if error == "already_paired" {
            await refresh()
            if state == .signedOut { return }
            if state == .ready { return }
        }
        inviteError = switch error {
        case "invite_not_found": "No invite with that code. Check it and try again"
        case "invite_expired": "That code has expired. Ask them for a new one"
        case "invite_used": "That code's already been used. Ask them for a new one"
        case "cannot_pair_self": "That's your own code. Enter the one on their phone"
        case "rate_limited": "Too many tries. Wait a few minutes."
        case "already_paired": "They're already paired with someone else"
        default: "Couldn't check that code. Check your connection and try again"
        }
    }

    public func signOut() async {
        guard !signingOut else { return }
        signingOut = true
        defer { signingOut = false }
        epoch += 1
        leftOnPurpose = false
        endedPartner = nil
        endedTint = nil
        pendingInviteCode = nil
        pendingPreview = nil
        celebration = nil
        inviteError = nil
        prefill = nil
        for step in beforeSignOut {
            await step()
        }
        let client = client
        await giveUp(after: .seconds(5)) { try? await client.auth.signOut() }
        await refresh()
    }

    private func pickTintIfNeeded() async {
        guard let me, let partner else { return }
        let collides = me.avatarTint == partner.avatarTint && me.createdAt > partner.createdAt
        guard me.avatarTint == nil || collides,
              let tint = Self.tints.first(where: { $0 != partner.avatarTint }) else { return }
        _ = try? await client.from("profiles").update(["avatar_tint": tint]).eq("id", value: me.id).execute()
    }
}

extension SessionStore {
    private func apply(_ profiles: [Profile], user: UUID) {
        let previousPartner = partner
        let previousTint = shownTints().partner
        me = profiles.first { $0.id == user }
        partner = profiles.first { $0.id != user }
        if let previousPartner, partner?.id != previousPartner.id {
            epoch += 1
            endedPartner = leftOnPurpose ? nil : previousPartner
            if endedPartner != nil { endedTint = previousTint }
            leftOnPurpose = false
            onPairEnded?()
        }
        if partner != nil {
            if previousPartner == nil { epoch += 1 }
            endedPartner = nil
            endedTint = nil
            if !leaving { leftOnPurpose = false }
        }
    }

    public func shownTints() -> (me: String?, partner: String?) {
        guard let me, let partner else { return (me?.avatarTint, partner?.avatarTint) }
        func shown(_ one: Profile, _ other: Profile) -> String? {
            guard one.avatarTint == other.avatarTint, one.createdAt > other.createdAt else { return one.avatarTint }
            return Self.tints.first { $0 != other.avatarTint }
        }
        return (shown(me, partner), shown(partner, me))
    }

    public func leavePair() async throws {
        _ = try await client.auth.session
        let started = epoch
        leaving = true
        defer { leaving = false }
        leftOnPurpose = true
        save()
        do {
            try await client.rpc("leave_pair").execute()
        } catch {
            let paired = await isPaired()
            guard started == epoch else { return }
            leftOnPurpose = paired != true
            save()
            if paired != false { throw error }
        }
        guard started == epoch else { return }
        epoch += 1
        leftOnPurpose = false
        partner = nil
        pairedAt = nil
        save()
        unpairedSince = .now
        state = .unpaired
        onPairEnded?()
        await refresh()
    }

    public func dismissEnded() {
        endedPartner = nil
        endedTint = nil
        save()
    }

    private struct Saved: Codable {
        let me: Profile?
        let partner: Profile?
        let pairedAt: Date?
        var endedPartner: Profile?
        var endedTint: String?
        var leftOnPurpose: Bool?
    }

    private func save() {
        let saved = Saved(
            me: me, partner: partner, pairedAt: pairedAt,
            endedPartner: endedPartner, endedTint: endedTint, leftOnPurpose: leftOnPurpose
        )
        Self.defaults?.set(try? JSONEncoder().encode(saved), forKey: Self.savedKey)
    }

    private static let savedKey = "session"
    private static let defaults = UserDefaults(suiteName: Outbox.appGroup)

    private func restore() {
        if state == .signedOut {
            state = .offline
            return
        }
        guard state == .loading || state == .offline else { return }
        if !loadCache() { state = .offline }
    }

    @discardableResult
    private func loadCache() -> Bool {
        guard let data = Self.defaults?.data(forKey: Self.savedKey),
              let saved = try? JSONDecoder().decode(Saved.self, from: data) else { return false }
        me = saved.me
        partner = saved.partner
        pairedAt = saved.pairedAt
        endedPartner = saved.endedPartner
        endedTint = saved.endedTint
        leftOnPurpose = saved.leftOnPurpose ?? false
        state = me?.displayName.isEmpty ?? true ? .needsName : partner == nil ? .unpaired : .ready
        if state == .unpaired { unpairedSince = .now }
        return true
    }
}
