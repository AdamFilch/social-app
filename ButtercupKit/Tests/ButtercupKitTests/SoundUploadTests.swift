@testable import ButtercupKit
import Foundation
import Supabase
import Testing

@MainActor
struct SoundUploadTests {
    @Test func titleOverTheDatabaseLimitInScalarsIsCutBeforeUpload() {
        let title = "Night night my love ❤️❤️❤️❤️❤️❤️"
        #expect(title.count == 26)
        #expect(SoundRecord.titleLength(title) == 32)

        let limited = SoundRecord.limitedTitle(title)

        #expect(limited == "Night night my love ❤️❤️❤️❤️❤️")
        #expect(SoundRecord.titleLength(limited) == 30)
    }

    @Test(arguments: ["Test meow", "  猫 ñ 🐱  ", String(repeating: "a", count: 30)])
    func titleWithinTheLimitIsKept(title: String) {
        #expect(SoundRecord.limitedTitle(title) == title)
    }

    @Test func longTitleStopsAtThirty() {
        #expect(SoundRecord.limitedTitle(String(repeating: "a", count: 36)).count == 30)
    }

    @Test(arguments: ["23514", "42501"])
    func rejectedRowsAreNotRetried(code: String) {
        #expect(Outbox.isPermanent(PostgrestError(code: code, message: "rejected")))
    }

    @Test func rejectedFilesAndMissingFilesAreNotRetried() {
        let denied = StorageError(statusCode: "403", message: "new row violates row-level security policy")
        #expect(Outbox.isPermanent(denied))
        #expect(Outbox.isPermanent(CocoaError(.fileReadNoSuchFile)))
    }

    @Test func networkAndSessionErrorsAreRetried() {
        #expect(!Outbox.isPermanent(URLError(.notConnectedToInternet)))
        #expect(!Outbox.isPermanent(PostgrestError(code: "PGRST301", message: "JWT expired")))
        #expect(!Outbox.isPermanent(StorageError(statusCode: "403", message: "jwt expired")))
    }

    @Test func pendingSoundsShowOnlyForTheirSender() {
        let mine = UUID()
        let pending = [UUID(), mine].map {
            SoundRecord(id: UUID(), senderId: $0, title: "Meow", audioPath: "", durationMs: 1000)
        }

        #expect(SoundsStore.sent(pending, by: mine).map(\.senderId) == [mine])
        #expect(SoundsStore.sent(pending, by: nil).isEmpty)
    }

    @Test(arguments: [0, 1, 99])
    func clipWithoutAudioIsNotSaved(durationMs: Int) {
        #expect(throws: SoundsStore.SaveError.noAudio) {
            try SoundsStore.checkAudio(durationMs: durationMs)
        }
    }

    @Test(arguments: [100, 300, 10000])
    func shortClipIsStillSaved(durationMs: Int) throws {
        try SoundsStore.checkAudio(durationMs: durationMs)
    }
}
