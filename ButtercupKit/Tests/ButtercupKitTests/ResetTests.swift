@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

extension SignedInTests {
    @Test func outboxResetClearsQueueAndNotes() async throws {
        let container = try ModelContainer(
            for: OutboxAction.self, Note.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let outbox = try await Outbox(client: signedIn(paired: true).client, container: container)
        let id = UUID()
        outbox.context.insert(OutboxAction(sendNote: .init(noteId: id, imagePath: "notes/\(id).heic")))
        outbox.context.insert(Note(id: id, imagePath: "notes/\(id).heic"))
        try outbox.context.save()
        outbox.reset()
        #expect(try outbox.context.fetchCount(FetchDescriptor<OutboxAction>()) == 0)
        #expect(try outbox.context.fetchCount(FetchDescriptor<Note>()) == 0)
    }

    @Test func soundsResetClearsCacheQueueAndRecording() async throws {
        let session = try await signedIn(paired: true)
        let app = try stores(session)
        let (notes, sounds) = (app.notes, app.sounds)
        Server.failing = ["/storage/v1/object/sounds": 500]
        let draft = SoundsStore.recordings.appending(path: "draft.m4a")
        try FileManager.default.createDirectory(at: SoundsStore.recordings, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: draft)
        try sounds.save(fileURL: draft, title: "Meow", durationMs: 1000)
        _ = try await sounds.sounds()
        sounds.uploadFailed = true

        notes.reset()
        sounds.reset()

        #expect(sounds.cached == nil)
        #expect(sounds.pending.isEmpty)
        #expect(sounds.all == nil)
        #expect(!sounds.uploadFailed)
        #expect(!FileManager.default.fileExists(atPath: SoundsStore.directory.path()))
        #expect(!FileManager.default.fileExists(atPath: SoundsStore.recordings.path()))
    }

    @Test func endedShownOnlyToThePartnerWhoWasLeft() throws {
        let json = #"{"id":"11111111-1111-1111-1111-111111111111","display_name":"Sam","time_zone":"UTC","#
            + #""avatar_tint":null,"created_at":"2026-01-01T00:00:00Z"}"#
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let sam = try decoder.decode(Profile.self, from: Data(json.utf8))
        #expect(SessionStore.ended(previous: sam, current: nil, leftOnPurpose: false)?.displayName == "Sam")
        #expect(SessionStore.ended(previous: sam, current: nil, leftOnPurpose: true) == nil)
        #expect(SessionStore.ended(previous: sam, current: sam, leftOnPurpose: false) == nil)
        #expect(SessionStore.ended(previous: nil, current: nil, leftOnPurpose: false) == nil)
    }
}
