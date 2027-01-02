import ButtercupKit
import SwiftUI

struct SoundsTab: View {
    @Environment(SessionStore.self) private var session
    @Environment(SoundsStore.self) private var store
    @Environment(CallStore.self) private var calls
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let soundsChanged: Int
    @Binding var recordOpen: Bool
    @Binding var deleting: SoundRecord?
    @State private var sounds: [SoundRecord]?
    @State private var editing: SoundRecord?
    @State private var dragging: UUID?
    @State private var dragLive = false
    @State private var providerCount = 0
    @State private var liveProviders: Set<Int> = []
    @State private var player = SoundPlayer()
    @State private var refresh = 0

    private var move: Animation? { reduceMotion ? nil : .easeOut(duration: 0.2) }
    private var fade: AnyTransition { reduceMotion ? .opacity.animation(.easeOut(duration: 0.2)) : .opacity }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout())) {
                    Text("Sounds")
                        .font(.largeTitle.weight(.heavy))
                        .foregroundStyle(Color("TextPrimary"))
                        .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
                    SettingsAvatarButton()
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: typeSize.isAccessibilitySize ? 2 : 3), spacing: 12) {
                    RecordTile(sticker: !recordOpen && deleting == nil) { recordOpen = true }
                        .onDrop(of: [.text], delegate: tileDrop(target: nil))
                    ForEach(sounds ?? []) { sound in
                        tile(sound)
                            .keyframeAnimator(
                                initialValue: 1.0,
                                trigger: reduceMotion ? sounds?.firstIndex { $0.id == sound.id } : nil
                            ) { tile, opacity in
                                tile.opacity(opacity)
                            } keyframes: { _ in
                                MoveKeyframe(0)
                                LinearKeyframe(1, duration: 0.2)
                            }
                            .transition(fade)
                    }
                }
                .padding(.trailing, 3)
                if sounds?.isEmpty == true {
                    VStack(spacing: 6) {
                        Text("No sounds yet. Record one for \(session.partner?.displayName ?? "")?")
                            .font(.headline)
                            .foregroundStyle(Color("TextPrimary"))
                        Text("Up to 10 seconds. Sounds you save show up for you both.")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(Color("TextSecondary"))
                    }
                    .multilineTextAlignment(.center)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, 12)
                    .padding(.top, 8)
                    .transition(fade)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 24)
        }
        .background(Color("Background"))
        .onDrop(of: [.text], delegate: tileDrop(target: nil, reorders: false))
        .sheet(item: $editing) { EditSoundSheet(sound: $0) }
        .sensoryFeedback(.error, trigger: player.failures)
        .onAppear { if sounds == nil { sounds = store.all } }
        .task(id: refresh) { await load() }
        .onChange(of: store.all) { _, rows in if let rows { show(rows) } }
        .onChange(of: soundsChanged) { refresh += 1 }
        .onChange(of: recordOpen) { _, open in if open { player.stop() } }
        .onChange(of: editing) { _, sound in if sound != nil { player.stop() } }
        .onChange(of: calls.phase) { _, phase in
            if phase != .idle {
                player.stop()
                editing = nil
            }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .active { refresh += 1 } else { dragLive = false } }
    }

    private func tile(_ sound: SoundRecord) -> some View {
        let playing = player.playingID == sound.id
        return TimelineView(.animation(paused: !playing)) { context in
            SoundTile(
                sound: sound,
                progress: playing ? player.progress(at: context.date) : nil,
                loading: player.loadingID == sound.id,
                failed: player.failedID == sound.id,
                slot: dragLive && dragging == sound.id
            ) { player.tap(sound, store: store) }
        }
        .accessibilityAction(named: "Edit") { edit(sound) }
        .accessibilityAction(named: "Delete") { delete(sound) }
        .accessibilityAction(named: "Move earlier") { move(sound, by: -1) }
        .accessibilityAction(named: "Move later") { move(sound, by: 1) }
        .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 20, style: .continuous))
        .contextMenu {
            if calls.phase == .idle {
                Button("Edit", systemImage: "pencil") { edit(sound) }
                Button("Delete", systemImage: "trash", role: .destructive) { delete(sound) }
            }
        }
        .onDrag {
            player.stop()
            if !dragLive, let rows = store.all { sounds = rows }
            dragLive = false
            dragging = sound.id
            let provider = DragProvider(object: sound.id.uuidString as NSString)
            providerCount += 1
            let id = providerCount
            liveProviders.insert(id)
            provider.onEnd = { endDrag(id) }
            return provider
        } preview: {
            SoundTile(sound: sound, progress: nil) {}
                .frame(width: 116, height: 108)
        }
        .onDrop(of: [.text], delegate: tileDrop(target: sound.id))
    }

    private func edit(_ sound: SoundRecord) {
        guard calls.phase == .idle else { return }
        dragging = nil
        editing = sound
    }

    private func delete(_ sound: SoundRecord) {
        guard calls.phase == .idle else { return }
        dragging = nil
        deleting = sound
    }

    private func tileDrop(target: UUID?, reorders: Bool = true) -> TileDrop {
        TileDrop(
            target: target,
            reorders: reorders,
            sounds: $sounds,
            dragging: dragging,
            animation: move,
            begin: { dragLive = true },
            commit: commit
        )
    }

    private func move(_ sound: SoundRecord, by offset: Int) {
        guard var ids = sounds?.map(\.id), let from = ids.firstIndex(of: sound.id),
              ids.indices.contains(from + offset) else { return }
        ids.swapAt(from, from + offset)
        store.reorder(ids)
    }

    private func endDrag(_ provider: Int) {
        liveProviders.remove(provider)
        guard !dragLive, !liveProviders.contains(where: { $0 > provider }) else { return }
        if let rows = store.all { withAnimation(move) { sounds = rows } }
    }

    private func commit() {
        guard dragging != nil else { return }
        let live = dragLive
        dragging = nil
        dragLive = false
        guard live, let ids = sounds?.map(\.id) else { return }
        if ids != store.all?.map(\.id) { store.reorder(ids) }
    }

    private func load() async {
        guard let rows = try? await store.sounds() else { return }
        show(store.all ?? rows)
    }

    private func show(_ incoming: [SoundRecord]) {
        var rows = incoming
        if dragLive, let local = sounds?.map(\.id) {
            rows = OutboxAction.ReorderSounds.apply(local, to: rows)
        }
        if let id = player.playingID ?? player.loadingID, !rows.contains(where: { $0.id == id }) { player.stop() }
        if let editing, !rows.contains(where: { $0.id == editing.id }) { self.editing = nil }
        if let deleting, !rows.contains(where: { $0.id == deleting.id }) { self.deleting = nil }
        withAnimation(move) { sounds = rows }
    }
}

private struct TileDrop: DropDelegate {
    let target: UUID?
    let reorders: Bool
    @Binding var sounds: [SoundRecord]?
    let dragging: UUID?
    let animation: Animation?
    let begin: () -> Void
    let commit: () -> Void

    func dropEntered(info _: DropInfo) {
        if dragging != nil { begin() }
        guard reorders, let dragging, var list = sounds,
              let from = list.firstIndex(where: { $0.id == dragging }) else { return }
        let destination = target.flatMap { id in list.firstIndex { $0.id == id } } ?? 0
        guard from != destination else { return }
        list.move(fromOffsets: [from], toOffset: destination > from ? destination + 1 : destination)
        withAnimation(animation) { sounds = list }
    }

    func dropUpdated(info _: DropInfo) -> DropProposal? {
        if dragging != nil { begin() }
        return DropProposal(operation: .move)
    }

    func performDrop(info _: DropInfo) -> Bool {
        let wasDragging = dragging != nil
        commit()
        return wasDragging
    }
}

private final class DragProvider: NSItemProvider {
    var onEnd: (@MainActor () -> Void)?

    deinit {
        let end = onEnd
        Task { @MainActor in end?() }
    }
}

struct DeleteSoundCard: View {
    @Environment(\.dynamicTypeSize) private var typeSize
    let sound: SoundRecord
    let close: () -> Void
    @Environment(SoundsStore.self) private var store
    @Environment(SessionStore.self) private var session
    @AccessibilityFocusState private var titleFocused: Bool

    private var buttonLayout: AnyLayout {
        typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(spacing: 12)) : AnyLayout(HStackLayout(spacing: 12))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("Delete “\(sound.title)”?")
                .font(.title3.weight(.heavy))
                .foregroundStyle(Color("TextPrimary"))
                .frame(maxWidth: .infinity, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
                .accessibilityFocused($titleFocused)
            Text("It goes for both of you. \(session.partner?.displayName ?? "Your partner") won't have it either.")
                .font(.body)
                .foregroundStyle(Color("TextPrimary"))
                .frame(maxWidth: .infinity, alignment: .leading)
            buttonLayout {
                Button(action: close) { Text("Keep it").frame(maxWidth: .infinity) }
                Button {
                    store.delete(sound)
                    close()
                } label: {
                    Label("Delete", systemImage: "trash")
                        .foregroundStyle(Color("Danger"))
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(PillButtonStyle(kind: .secondary))
        }
        .modifier(ScrollsWhenTall())
        .task { titleFocused = true }
    }
}
