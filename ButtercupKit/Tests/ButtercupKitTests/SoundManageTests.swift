@testable import ButtercupKit
import Foundation
import Supabase
import Testing

@MainActor
struct SoundManageTests {
    private let sounds = ["A", "B", "C"].enumerated().map { position, title in
        SoundRecord(id: UUID(), senderId: UUID(), title: title, audioPath: "", durationMs: 3000, position: position)
    }

    private var ids: [UUID] { sounds.map(\.id) }

    @Test func reorderPutsUnknownSoundsFirst() {
        let order = OutboxAction.ReorderSounds(ids: [ids[2], ids[1]])

        #expect(order.apply(to: ids) == [ids[0], ids[2], ids[1]])
    }

    @Test func reorderIgnoresSoundsThatAreGone() {
        let order = OutboxAction.ReorderSounds(ids: [ids[1], UUID(), ids[0]])

        #expect(order.apply(to: [ids[0], ids[1]]) == [ids[1], ids[0]])
    }

    @Test func queuedUpdateShowsOnItsSoundOnly() {
        let edit = OutboxAction.UpdateSound(
            soundId: ids[1],
            title: "Meow",
            emoji: "🐱",
            trimStartMs: 100,
            trimEndMs: 900
        )

        let list = SoundsStore.overlay([.update(edit)], on: sounds)

        #expect(list[1] == sounds[1].edited(title: "Meow", emoji: "🐱", trimStartMs: 100, trimEndMs: 900))
        #expect([list[0], list[2]] == [sounds[0], sounds[2]])
    }

    @Test func queuedDeleteAndReorderApplyInOrder() {
        let order = OutboxAction.ReorderSounds(ids: [ids[2], ids[1], ids[0]])

        let list = SoundsStore.overlay([.delete(ids[1]), .reorder(order)], on: sounds)

        #expect(list.map(\.id) == [ids[2], ids[0]])
    }

    @Test(arguments: [OutboxAction.Kind.uploadSound, .updateSound, .deleteSound, .reorderSounds])
    func soundActionIsDroppedWhenPermanentAndHeldWhenRetryable(kind: OutboxAction.Kind) {
        #expect(Outbox.failure(of: kind, PostgrestError(code: "23514", message: "rejected")) == .drop)
        #expect(Outbox.failure(of: kind, BadPayload()) == .drop)
        #expect(Outbox.failure(of: kind, URLError(.notConnectedToInternet)) == .hold)
    }

    @Test func anotherAccountsUploadNeitherDropsNorBlocks() {
        #expect(Outbox.failure(of: .uploadSound, OtherSender()) == .skip)
    }

    @Test func notesNeverDropOrBlock() {
        #expect(Outbox.failure(of: .sendNote, BadPayload()) == .skip)
        #expect(Outbox.failure(of: .sendNote, URLError(.notConnectedToInternet)) == .skip)
    }
}
