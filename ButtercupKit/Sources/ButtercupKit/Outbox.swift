import Foundation
import Network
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

        func apply(to current: [UUID]) -> [UUID] {
            Self.apply(ids, to: current)
        }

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

private extension StorageError {
    var isDuplicate: Bool {
        statusCode == "409" || error == "Duplicate" || message.localizedCaseInsensitiveContains("already exists")
    }
}

@MainActor
public final class Outbox {
    public static let appGroup = "group.com.adamfilchoir.buttercup"
    public static let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!

    public var isOnline: Bool { monitor.currentPath.status == .satisfied }
    public var onOnline: (() -> Void)?
    var onDropped: ((UUID, OutboxAction.Kind) -> Void)?

    let container: ModelContainer
    var context: ModelContext { container.mainContext }
    let client: SupabaseClient
    private let monitor = NWPathMonitor()
    private var flushing = false
    private var again = false

    public init(client: SupabaseClient, container: ModelContainer) {
        self.client = client
        self.container = container
        monitor.pathUpdateHandler = { [weak self] path in
            guard path.status == .satisfied else { return }
            Task { @MainActor in
                self?.onOnline?()
                await self?.flush()
            }
        }
        monitor.start(queue: .main)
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
        repeat {
            again = false
            let actions = (try? context.fetch(FetchDescriptor<OutboxAction>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
            var soundsBlocked = false
            for action in actions {
                if action.kind.isSound, soundsBlocked { continue }
                action.attempts += 1
                do {
                    try await perform(action)
                    context.delete(action)
                } catch {
                    switch Self.failure(of: action.kind, error) {
                    case .drop: drop(action)
                    case .hold: soundsBlocked = true
                    case .skip: break
                    }
                }
                try? context.save()
            }
        } while again
        flushing = false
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

    private func perform(_ action: OutboxAction) async throws {
        switch action.kind {
        case .sendNote:
            let note: OutboxAction.SendNote = try payload(of: action)
            let sender = try await client.auth.session.user.id
            let path = "\(sender.uuidString.lowercased())/\(note.noteId.uuidString.lowercased()).heic"
            let data = try Data(contentsOf: Self.directory.appending(path: note.imagePath))
            do {
                try await client.storage.from("notes").upload(path, data: data, options: FileOptions(contentType: "image/heic", upsert: false))
            } catch let error as StorageError where error.isDuplicate {}
            do {
                try await client.from("notes").insert(["id": note.noteId.uuidString, "sender_id": sender.uuidString, "image_path": path]).execute()
            } catch let error as PostgrestError where error.code == "23505" {}
        case .uploadSound:
            try await upload(payload(of: action))
        case .updateSound:
            let edit: OutboxAction.UpdateSound = try payload(of: action)
            try await requireSignedIn(edit.senderId)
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
            try await client.from("sounds").delete().eq("id", value: sound.soundId.uuidString.lowercased()).execute()
            _ = try await client.storage.from("sounds").remove(paths: [sound.audioPath])
        case .reorderSounds:
            let reorder: OutboxAction.ReorderSounds = try payload(of: action)
            try await requireSignedIn(reorder.senderId)
            struct Row: Decodable { let id: UUID }
            let current: [Row] = try await client.from("sounds").select("id").order("position").execute().value
            let ids = reorder.apply(to: current.map(\.id)).map { $0.uuidString.lowercased() }
            try await client.rpc("reorder_sounds", params: ["ordered_ids": ids]).execute()
        }
    }

    private func requireSignedIn(_ sender: UUID) async throws {
        guard try await client.auth.session.user.id == sender else { throw OtherSender() }
    }

    private func upload(_ sound: OutboxAction.UploadSound) async throws {
        try await requireSignedIn(sound.senderId)
        let id = sound.soundId.uuidString.lowercased()
        let path = "\(sound.senderId.uuidString.lowercased())/\(id).m4a"
        let data = try Data(contentsOf: Self.directory.appending(path: sound.filePath))
        do {
            let options = FileOptions(contentType: "audio/mp4", upsert: false)
            try await client.storage.from("sounds").upload(path, data: data, options: options)
        } catch let error as StorageError where error.isDuplicate {}
        let row: [String: AnyJSON] = [
            "id": .string(id),
            "sender_id": .string(sound.senderId.uuidString.lowercased()),
            "title": .string(sound.title),
            "audio_path": .string(path),
            "duration_ms": .integer(sound.durationMs),
            "trim_end_ms": .integer(sound.durationMs),
        ]
        do {
            try await client.from("sounds").insert(row).execute()
        } catch let error as PostgrestError where error.code == "23505" {}
    }
}
