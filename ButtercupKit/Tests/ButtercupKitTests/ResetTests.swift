@testable import ButtercupKit
import Foundation
import Supabase
import SwiftData
import Testing

@MainActor
struct ResetTests {
    private let client = SupabaseClient(supabaseURL: URL(string: "http://127.0.0.1:54321")!, supabaseKey: "key")

    @Test func outboxResetClearsQueueAndNotes() throws {
        let container = try ModelContainer(
            for: OutboxAction.self, Note.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        let outbox = Outbox(client: client, container: container)
        let id = UUID()
        outbox.context.insert(OutboxAction(sendNote: .init(noteId: id, imagePath: "notes/\(id).heic")))
        outbox.context.insert(Note(id: id, imagePath: "notes/\(id).heic"))
        try outbox.context.save()
        outbox.reset()
        #expect(try outbox.context.fetchCount(FetchDescriptor<OutboxAction>()) == 0)
        #expect(try outbox.context.fetchCount(FetchDescriptor<Note>()) == 0)
    }

    @Test func soundsResetClearsCacheAndDirectory() throws {
        let sounds = SoundsStore(client: client)
        try FileManager.default.createDirectory(at: SoundsStore.directory, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: SoundsStore.directory.appending(path: "a.m4a"))
        sounds.reset()
        #expect(sounds.cached == nil)
        #expect(!FileManager.default.fileExists(atPath: SoundsStore.directory.path()))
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

    @Test func failedLeaveKeepsIntentUntilServerConfirmsStillPaired() {
        #expect(SessionStore.keepsLeaveIntent(paired: nil))
        #expect(SessionStore.keepsLeaveIntent(paired: false))
        #expect(!SessionStore.keepsLeaveIntent(paired: true))
    }
}
