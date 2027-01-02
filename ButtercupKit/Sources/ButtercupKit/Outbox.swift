import Foundation
import Network
import Observation
import Supabase
import SwiftData

@Model
public final class OutboxAction {
    public enum Kind: String, Codable, Sendable {
        case sendNote, uploadSound, updateSound, deleteSound, reorderSounds

        var isSound: Bool { self != .sendNote }
    }

    public struct SendNote: Codable {
        public let noteId: UUID
        public let imagePath: String
    }

    public struct UploadSound: Codable {
        public let soundId: UUID
        public let senderId: UUID
        public let filePath: String
        public let title: String
        public let durationMs: Int

        public init(soundId: UUID, senderId: UUID, filePath: String, title: String, durationMs: Int) {
            self.soundId = soundId
            self.senderId = senderId
            self.filePath = filePath
            self.title = title
            self.durationMs = durationMs
        }
    }

    public struct UpdateSound: Codable {
        public let soundId: UUID
        public let senderId: UUID
        public let title: String
        public let emoji: String?
        public let trimStartMs: Int
        public let trimEndMs: Int
    }

    public struct DeleteSound: Codable {
        public let soundId: UUID
        public let senderId: UUID
        public let audioPath: String
    }

    public struct ReorderSounds: Codable {
        public let senderId: UUID
        public let ids: [UUID]

        static func apply(_ ids: [UUID], to current: [UUID]) -> [UUID] {
            var unranked = Set(current)
            let ranked = ids.filter { unranked.remove($0) != nil }
            return current.filter(unranked.contains) + ranked
        }

        public static func apply(_ ids: [UUID], to sounds: [SoundRecord]) -> [SoundRecord] {
            let byID = Dictionary(sounds.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
            return apply(ids, to: sounds.map(\.id)).compactMap { byID[$0] }
        }
    }

    @Attribute(.unique) public var id: UUID
    public var kind: Kind
    public var payload: Data
    public var createdAt: Date
    public var attempts: Int

    public init(kind: Kind, payload: some Encodable) {
        id = UUID()
        self.kind = kind
        self.payload = (try? JSONEncoder().encode(payload)) ?? Data()
        createdAt = .now
        attempts = 0
    }
}

struct OtherSender: Error {}
struct BadPayload: Error {}

private struct Delivery {
    let table: String
    let path: String
    let file: String
    let contentType: String
    let row: [String: AnyJSON]
}

private extension StorageError {
    var isDuplicate: Bool {
        statusCode == "409" || error == "Duplicate" || message.localizedCaseInsensitiveContains("already exists")
    }
}

@Observable @MainActor
public final class Outbox {
    public static let appGroup = "group.com.adamfilchoir.buttercup"
    public static let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!

    public private(set) var isOnline = false
    @ObservationIgnored public var canSend: (() async -> Bool)?
    @ObservationIgnored public var onOnline: (() -> Void)?
    @ObservationIgnored public var onNotPaired: (() -> Void)?
    @ObservationIgnored var onDropped: ((UUID, OutboxAction.Kind) -> Void)?

    @ObservationIgnored let container: ModelContainer
    var context: ModelContext { container.mainContext }
    @ObservationIgnored let client: SupabaseClient
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private(set) var flushing = false
    @ObservationIgnored private var again = false
    @ObservationIgnored private var notPaired = false
    @ObservationIgnored private var generation = 0

    public init(client: SupabaseClient, container: ModelContainer) {
        self.client = client
        self.container = container
        monitor.pathUpdateHandler = { [weak self] path in
            let online = path.status == .satisfied
            Task { @MainActor in
                self?.isOnline = online
                guard online else { return }
                self?.onOnline?()
                await self?.flush()
            }
        }
        monitor.start(queue: .main)
        isOnline = monitor.currentPath.status == .satisfied
    }

    public func enqueue(_ action: OutboxAction) {
        context.insert(action)
        try? context.save()
        Task { await flush() }
    }

    public func flush() async {
        guard !flushing else {
            again = true
            return
        }
        flushing = true
        notPaired = false
        let started = generation
        repeat {
            again = false
            let actions = (try? context.fetch(FetchDescriptor<OutboxAction>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
            guard !actions.isEmpty, await canSend?() ?? true, started == generation else { break }
            var soundsBlocked = false
            for action in actions {
                if action.kind.isSound, soundsBlocked { continue }
                action.attempts += 1
                do {
                    try await perform(action, generation: started)
                    guard started == generation else { break }
                    context.delete(action)
                } catch {
                    guard started == generation else { break }
                    soundsBlocked = blocksSounds(action, after: error) || soundsBlocked
                }
                try? context.save()
            }
        } while again && started == generation
        flushing = false
        if again { Task { await flush() } }
        if notPaired { onNotPaired?() }
    }

    public func reset() {
        generation += 1
        try? context.delete(model: OutboxAction.self)
        try? context.delete(model: Note.self)
        try? context.save()
        try? FileManager.default.removeItem(at: Self.directory.appending(path: "notes"))
    }

    enum Failure { case drop, hold, skip }

    static func failure(of kind: OutboxAction.Kind, _ error: Error) -> Failure {
        guard kind.isSound, !(error is OtherSender) else { return .skip }
        return isPermanent(error) ? .drop : .hold
    }

    static func isPermanent(_ error: Error) -> Bool {
        switch error {
        case let error as PostgrestError: ["23502", "23503", "23514", "42501"].contains(error.code)
        case let error as StorageError: error.message.localizedCaseInsensitiveContains("row-level security")
        case let error as CocoaError: error.code == .fileReadNoSuchFile
        case is BadPayload: true
        default: false
        }
    }

    private func blocksSounds(_ action: OutboxAction, after error: Error) -> Bool {
        let failure = Self.failure(of: action.kind, error)
        if failure == .drop { drop(action) }
        return failure == .hold
    }

    private func drop(_ action: OutboxAction) {
        let (id, kind) = (action.id, action.kind)
        context.delete(action)
        onDropped?(id, kind)
    }

    private func payload<T: Decodable>(of action: OutboxAction) throws -> T {
        do {
            return try JSONDecoder().decode(T.self, from: action.payload)
        } catch {
            throw BadPayload()
        }
    }

    private func perform(_ action: OutboxAction, generation started: Int) async throws {
        switch action.kind {
        case .sendNote:
            try await send(payload(of: action), generation: started)
        case .uploadSound:
            try await upload(payload(of: action), generation: started)
        case .updateSound:
            let edit: OutboxAction.UpdateSound = try payload(of: action)
            try await requireSignedIn(edit.senderId)
            guard started == generation else { return }
            let values: [String: AnyJSON] = [
                "title": .string(edit.title),
                "emoji": edit.emoji.map(AnyJSON.string) ?? .null,
                "trim_start_ms": .integer(edit.trimStartMs),
                "trim_end_ms": .integer(edit.trimEndMs),
            ]
            let id = edit.soundId.uuidString.lowercased()
            try await client.from("sounds").update(values).eq("id", value: id).execute()
        case .deleteSound:
            let sound: OutboxAction.DeleteSound = try payload(of: action)
            try await requireSignedIn(sound.senderId)
            guard started == generation else { return }
            try await client.from("sounds").delete().eq("id", value: sound.soundId.uuidString.lowercased()).execute()
            _ = try await client.storage.from("sounds").remove(paths: [sound.audioPath])
        case .reorderSounds:
            let reorder: OutboxAction.ReorderSounds = try payload(of: action)
            try await requireSignedIn(reorder.senderId)
            struct Row: Decodable { let id: UUID }
            let current: [Row] = try await client.from("sounds").select("id").order("position").execute().value
            guard started == generation else { return }
            let ranked = OutboxAction.ReorderSounds.apply(reorder.ids, to: current.map(\.id))
            let ids = ranked.map { $0.uuidString.lowercased() }
            try await client.rpc("reorder_sounds", params: ["ordered_ids": ids]).execute()
        }
    }

    private func send(_ note: OutboxAction.SendNote, generation started: Int) async throws {
        let sender = try await client.auth.session.user.id
        let path = "\(sender.uuidString.lowercased())/\(note.noteId.uuidString.lowercased()).heic"
        let row: [String: AnyJSON] = [
            "id": .string(note.noteId.uuidString),
            "sender_id": .string(sender.uuidString),
            "image_path": .string(path),
        ]
        let delivery = Delivery(table: "notes", path: path, file: note.imagePath, contentType: "image/heic", row: row)
        try await deliver(delivery, generation: started)
    }

    private func upload(_ sound: OutboxAction.UploadSound, generation started: Int) async throws {
        try await requireSignedIn(sound.senderId)
        let id = sound.soundId.uuidString.lowercased()
        let path = "\(sound.senderId.uuidString.lowercased())/\(id).m4a"
        let row: [String: AnyJSON] = [
            "id": .string(id),
            "sender_id": .string(sound.senderId.uuidString.lowercased()),
            "title": .string(sound.title),
            "audio_path": .string(path),
            "duration_ms": .integer(sound.durationMs),
            "trim_end_ms": .integer(sound.durationMs),
        ]
        let delivery = Delivery(table: "sounds", path: path, file: sound.filePath, contentType: "audio/mp4", row: row)
        try await deliver(delivery, generation: started)
    }

    private func deliver(_ delivery: Delivery, generation started: Int) async throws {
        guard started == generation else { return }
        let bucket = client.storage.from(delivery.table)
        let data = try Data(contentsOf: Self.directory.appending(path: delivery.file))
        var uploaded = true
        do {
            let options = FileOptions(contentType: delivery.contentType, upsert: false)
            try await bucket.upload(delivery.path, data: data, options: options)
        } catch let error as StorageError where error.isDuplicate {
            uploaded = false
        }
        guard started == generation else {
            if uploaded { _ = try? await bucket.remove(paths: [delivery.path]) }
            return
        }
        do {
            try await client.from(delivery.table).insert(delivery.row).execute()
        } catch let error as PostgrestError where error.code == "23505" {
        } catch let error as PostgrestError where error.message == "not_paired" {
            _ = try? await bucket.remove(paths: [delivery.path])
            notPaired = true
        }
    }

    private func requireSignedIn(_ sender: UUID) async throws {
        guard try await client.auth.session.user.id == sender else { throw OtherSender() }
    }
}
