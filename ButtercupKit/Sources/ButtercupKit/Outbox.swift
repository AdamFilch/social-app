import Foundation
import Network
import Observation
import Supabase
import SwiftData

@Model
public final class OutboxAction {
    public enum Kind: String, Codable {
        case sendNote
    }

    public struct SendNote: Codable {
        public let noteId: UUID
        public let imagePath: String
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
}

@Observable @MainActor
public final class Outbox {
    public static let appGroup = "group.com.adamfilchoir.buttercup"
    public static let directory = FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)!

    public private(set) var isOnline = false
    @ObservationIgnored public var onOnline: (() -> Void)?
    @ObservationIgnored public var onNotPaired: (() -> Void)?

    @ObservationIgnored let container: ModelContainer
    var context: ModelContext { container.mainContext }
    @ObservationIgnored let client: SupabaseClient
    @ObservationIgnored private let monitor = NWPathMonitor()
    @ObservationIgnored private var flushing = false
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
            for action in actions {
                guard started == generation else { break }
                action.attempts += 1
                do {
                    try await perform(action)
                    guard started == generation else { break }
                    context.delete(action)
                } catch {}
                guard started == generation else { break }
                try? context.save()
            }
        } while again && started == generation
        flushing = false
        if notPaired { onNotPaired?() }
    }

    public func reset() {
        generation += 1
        try? context.delete(model: OutboxAction.self)
        try? context.delete(model: Note.self)
        try? context.save()
        try? FileManager.default.removeItem(at: Self.directory.appending(path: "notes"))
    }

    private func perform(_ action: OutboxAction) async throws {
        switch action.kind {
        case .sendNote:
            let note = try JSONDecoder().decode(OutboxAction.SendNote.self, from: action.payload)
            let sender = try await client.auth.session.user.id
            let path = "\(sender.uuidString.lowercased())/\(note.noteId.uuidString.lowercased()).heic"
            let data = try Data(contentsOf: Self.directory.appending(path: note.imagePath))
            do {
                try await client.storage.from("notes").upload(path, data: data, options: FileOptions(contentType: "image/heic", upsert: false))
            } catch let error as StorageError where error.statusCode == "409" || error.error == "Duplicate" || error.message.localizedCaseInsensitiveContains("already exists") {}
            do {
                try await client.from("notes").insert(["id": note.noteId.uuidString, "sender_id": sender.uuidString, "image_path": path]).execute()
            } catch let error as PostgrestError where error.code == "23505" {
            } catch let error as PostgrestError where error.message == "not_paired" {
                _ = try? await client.storage.from("notes").remove(paths: [path])
                notPaired = true
            }
        }
    }
}
