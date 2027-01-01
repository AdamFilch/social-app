import Foundation
import Observation
import Supabase
import SwiftData

public struct SoundRecord: Codable, Sendable, Identifiable, Equatable {
    public let id: UUID
    public let senderId: UUID
    public let title: String
    public let emoji: String?
    public let audioPath: String
    public let durationMs: Int
    public let trimStartMs: Int
    public let trimEndMs: Int
    public let position: Int

    public static let titleLimit = 30
    static let minimumDurationMs = 100

    public static func titleLength(_ title: String) -> Int {
        title.unicodeScalars.count
    }

    public static func limitedTitle(_ title: String) -> String {
        var title = title
        while titleLength(title) > titleLimit {
            title.removeLast()
        }
        return title
    }

    public init(
        id: UUID,
        senderId: UUID,
        title: String,
        emoji: String? = nil,
        audioPath: String,
        durationMs: Int,
        trimStartMs: Int = 0,
        trimEndMs: Int? = nil,
        position: Int = 0
    ) {
        self.id = id
        self.senderId = senderId
        self.title = title
        self.emoji = emoji
        self.audioPath = audioPath
        self.durationMs = durationMs
        self.trimStartMs = trimStartMs
        self.trimEndMs = trimEndMs ?? durationMs
        self.position = position
    }

    public func edited(title: String, emoji: String?, trimStartMs: Int, trimEndMs: Int) -> SoundRecord {
        SoundRecord(
            id: id,
            senderId: senderId,
            title: title,
            emoji: emoji,
            audioPath: audioPath,
            durationMs: durationMs,
            trimStartMs: trimStartMs,
            trimEndMs: trimEndMs,
            position: position
        )
    }

    enum CodingKeys: String, CodingKey {
        case id, title, emoji, position
        case senderId = "sender_id"
        case audioPath = "audio_path"
        case durationMs = "duration_ms"
        case trimStartMs = "trim_start_ms"
        case trimEndMs = "trim_end_ms"
    }
}

@Observable @MainActor
public final class SoundsStore {
    public static let directory = Outbox.directory.appending(path: "Sounds")
    public static let recordings = Outbox.directory.appending(path: "Recordings")
    private static let listURL = directory.appending(path: "list.json")

    public enum SaveError: Error { case signedOut, noAudio }

    private var epoch = 0

    enum Change {
        case upload(SoundRecord)
        case update(OutboxAction.UpdateSound)
        case delete(UUID)
        case reorder(OutboxAction.ReorderSounds)
    }

    struct Queued {
        let id: UUID
        let sender: UUID
        let change: Change
    }

    public private(set) var cached: [SoundRecord]?
    public var uploadFailed = false
    private var queued: [Queued] = []
    private let client: SupabaseClient
    private let outbox: Outbox

    public var pending: [SoundRecord] {
        queued.reversed().compactMap { if case let .upload(sound) = $0.change { sound } else { nil } }
    }

    public var all: [SoundRecord]? {
        let user = client.auth.currentUser?.id
        let mine = Self.sent(pending, by: user)
        guard cached != nil || !mine.isEmpty else { return nil }
        let known = Set((cached ?? []).map(\.id))
        let list = mine.filter { !known.contains($0.id) } + (cached ?? [])
        return Self.overlay(Self.changes(in: queued, by: user), on: list)
    }

    static func sent(_ sounds: [SoundRecord], by sender: UUID?) -> [SoundRecord] {
        sounds.filter { $0.senderId == sender }
    }

    static func changes(in queued: [Queued], by sender: UUID?) -> [Change] {
        queued.filter { $0.sender == sender }.map(\.change)
    }

    static func overlay(_ changes: [Change], on sounds: [SoundRecord]) -> [SoundRecord] {
        var list = sounds
        for change in changes {
            switch change {
            case .upload:
                break
            case let .update(edit):
                guard let index = list.firstIndex(where: { $0.id == edit.soundId }) else { continue }
                list[index] = list[index].edited(
                    title: edit.title,
                    emoji: edit.emoji,
                    trimStartMs: edit.trimStartMs,
                    trimEndMs: edit.trimEndMs
                )
            case let .delete(id):
                list.removeAll { $0.id == id }
            case let .reorder(order):
                list = OutboxAction.ReorderSounds.apply(order.ids, to: list)
            }
        }
        return list
    }

    public init(client: SupabaseClient, outbox: Outbox) {
        self.client = client
        self.outbox = outbox
        cached = (try? Data(contentsOf: Self.listURL)).flatMap { try? JSONDecoder().decode([SoundRecord].self, from: $0) }
        queued = waiting().compactMap(Self.queued)
        outbox.onDropped = { [weak self] id, kind in
            self?.queued.removeAll { $0.id == id }
            if kind == .uploadSound { self?.uploadFailed = true }
        }
    }

    private func waiting() -> [OutboxAction] {
        (try? outbox.context.fetch(FetchDescriptor<OutboxAction>(sortBy: [SortDescriptor(\.createdAt)]))) ?? []
    }

    private static func queued(_ action: OutboxAction) -> Queued? {
        let decoder = JSONDecoder()
        let entry: (sender: UUID, change: Change)? = switch action.kind {
        case .sendNote: nil
        case .uploadSound:
            (try? decoder.decode(OutboxAction.UploadSound.self, from: action.payload))
                .map { ($0.senderId, .upload(record($0))) }
        case .updateSound:
            (try? decoder.decode(OutboxAction.UpdateSound.self, from: action.payload))
                .map { ($0.senderId, .update($0)) }
        case .deleteSound:
            (try? decoder.decode(OutboxAction.DeleteSound.self, from: action.payload))
                .map { ($0.senderId, .delete($0.soundId)) }
        case .reorderSounds:
            (try? decoder.decode(OutboxAction.ReorderSounds.self, from: action.payload))
                .map { ($0.senderId, .reorder($0)) }
        }
        return entry.map { Queued(id: action.id, sender: $0.sender, change: $0.change) }
    }

    private func enqueue(_ kind: OutboxAction.Kind, _ payload: some Encodable) {
        let action = OutboxAction(kind: kind, payload: payload)
        if let entry = Self.queued(action) { queued.append(entry) }
        outbox.enqueue(action)
    }

    private static func record(_ sound: OutboxAction.UploadSound) -> SoundRecord {
        SoundRecord(
            id: sound.soundId,
            senderId: sound.senderId,
            title: sound.title,
            audioPath: "\(sound.senderId.uuidString.lowercased())/\(sound.soundId.uuidString.lowercased()).m4a",
            durationMs: sound.durationMs
        )
    }

    static func checkAudio(durationMs: Int) throws {
        guard durationMs >= SoundRecord.minimumDurationMs else { throw SaveError.noAudio }
    }

    public func save(fileURL: URL, title: String, durationMs: Int) throws {
        try Self.checkAudio(durationMs: durationMs)
        guard let sender = client.auth.currentUser?.id else { throw SaveError.signedOut }
        let id = UUID()
        let upload = OutboxAction.UploadSound(
            soundId: id,
            senderId: sender,
            filePath: "Sounds/\(id.uuidString.lowercased()).m4a",
            title: SoundRecord.limitedTitle(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            durationMs: min(durationMs, 10000)
        )
        let record = Self.record(upload)
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try FileManager.default.copyItem(at: fileURL, to: localURL(for: record))
        enqueue(.uploadSound, upload)
    }

    public func update(_ sound: SoundRecord, title: String, emoji: String?, trimStartMs: Int, trimEndMs: Int) {
        guard let sender = client.auth.currentUser?.id else { return }
        enqueue(.updateSound, OutboxAction.UpdateSound(
            soundId: sound.id,
            senderId: sender,
            title: SoundRecord.limitedTitle(title.trimmingCharacters(in: .whitespacesAndNewlines)),
            emoji: emoji,
            trimStartMs: trimStartMs,
            trimEndMs: trimEndMs
        ))
    }

    public func delete(_ sound: SoundRecord) {
        guard let sender = client.auth.currentUser?.id else { return }
        let payload = OutboxAction.DeleteSound(soundId: sound.id, senderId: sender, audioPath: sound.audioPath)
        enqueue(.deleteSound, payload)
    }

    public func reorder(_ ids: [UUID]) {
        guard let sender = client.auth.currentUser?.id else { return }
        enqueue(.reorderSounds, OutboxAction.ReorderSounds(senderId: sender, ids: ids))
    }

    public func reset() {
        epoch += 1
        cached = nil
        queued = []
        uploadFailed = false
        try? FileManager.default.removeItem(at: Self.directory)
        try? FileManager.default.removeItem(at: Self.recordings)
    }

    public func sounds() async throws -> [SoundRecord] {
        let started = epoch
        let stillWaiting = Set(waiting().map(\.id))
        let sentBefore = Set(queued.map(\.id)).subtracting(stillWaiting)
        let rows: [SoundRecord] = try await client.from("sounds")
            .select("id, sender_id, title, emoji, audio_path, duration_ms, trim_start_ms, trim_end_ms, position")
            .order("position")
            .execute()
            .value
        guard started == epoch else { return rows }
        cached = rows
        try? FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try? JSONEncoder().encode(rows).write(to: Self.listURL, options: .atomic)
        queued.removeAll { sentBefore.contains($0.id) }
        let keep = Set((rows + pending).map { localURL(for: $0).lastPathComponent } + [Self.listURL.lastPathComponent])
        let manager = FileManager.default
        let files = (try? manager.contentsOfDirectory(at: Self.directory, includingPropertiesForKeys: nil)) ?? []
        for url in files where !keep.contains(url.lastPathComponent) {
            try? FileManager.default.removeItem(at: url)
        }
        Task {
            for row in rows where started == epoch { _ = try? await file(for: row) }
        }
        return all ?? rows
    }

    public func localURL(for sound: SoundRecord) -> URL {
        Self.directory.appending(path: "\(sound.id.uuidString.lowercased()).m4a")
    }

    public func file(for sound: SoundRecord) async throws -> URL {
        let url = localURL(for: sound)
        if FileManager.default.fileExists(atPath: url.path()) { return url }
        let started = epoch
        let data = try await client.storage.from("sounds").download(path: sound.audioPath)
        guard started == epoch else { throw CancellationError() }
        try FileManager.default.createDirectory(at: Self.directory, withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        return url
    }

    public func changes() -> AsyncStream<Void> {
        let client = client
        return AsyncStream { continuation in
            let task = Task {
                let channel = client.channel("sounds")
                let changes = channel.postgresChange(AnyAction.self, schema: "public", table: "sounds")
                while await (try? channel.subscribeWithError()) == nil, !Task.isCancelled {
                    try? await Task.sleep(for: .seconds(5))
                }
                continuation.yield()
                for await _ in changes { continuation.yield() }
                await client.removeChannel(channel)
                continuation.finish()
            }
            continuation.onTermination = { _ in task.cancel() }
        }
    }
}
