import Foundation
import Network
import Observation
import Supabase
import SwiftData

@Model
public final class OutboxAction {
    public enum Kind: String, Codable, CaseIterable, Sendable {
        case sendNote, uploadSound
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

    @Attribute(.unique) public var id: UUID
    public var kind: Kind
    public var payload: Data
    public var createdAt: Date
    public var attempts: Int

    public init(sendNote: SendNote) {
        id = UUID()
        kind = .sendNote
        payload = (try? JSONEncoder().encode(sendNote)) ?? Data()
        createdAt = .now
        attempts = 0
    }

    public init(uploadSound: UploadSound) {
        id = UUID()
        kind = .uploadSound
        payload = (try? JSONEncoder().encode(uploadSound)) ?? Data()
        createdAt = .now
        attempts = 0
    }
}

private struct OtherSender: Error {}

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
    @ObservationIgnored var onDropped: ((UUID) -> Void)?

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
            for action in actions {
                action.attempts += 1
                do {
                    try await perform(action, generation: started)
                    guard started == generation else { break }
                    context.delete(action)
                } catch {
                    guard started == generation else { break }
                    if action.kind == .uploadSound, Self.isPermanent(error) { drop(action) }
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

    static func isPermanent(_ error: Error) -> Bool {
        switch error {
        case let error as PostgrestError: ["23502", "23503", "23514", "42501"].contains(error.code)
        case let error as StorageError: error.message.localizedCaseInsensitiveContains("row-level security")
        case let error as CocoaError: error.code == .fileReadNoSuchFile
        default: false
        }
    }

    private func drop(_ action: OutboxAction) {
        let sound = try? JSONDecoder().decode(OutboxAction.UploadSound.self, from: action.payload)
        context.delete(action)
        if let sound { onDropped?(sound.soundId) }
    }

    private func perform(_ action: OutboxAction, generation started: Int) async throws {
        switch action.kind {
        case .sendNote:
            try await send(JSONDecoder().decode(OutboxAction.SendNote.self, from: action.payload), generation: started)
        case .uploadSound:
            let sound = try JSONDecoder().decode(OutboxAction.UploadSound.self, from: action.payload)
            try await upload(sound, generation: started)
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
        guard try await client.auth.session.user.id == sound.senderId else { throw OtherSender() }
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
}
