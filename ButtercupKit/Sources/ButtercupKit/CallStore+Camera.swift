import LiveKit

extension CallStore {
    func publishCamera(in room: Room) async throws {
        guard front, let videoSource else {
            let options = CameraCaptureOptions(position: front ? .front : .back)
            try await room.localParticipant.setCamera(enabled: true, captureOptions: options)
            return
        }
        let track = await LocalVideoTrack.createBufferTrack(name: "camera", source: .camera)
        guard self.room === room else { return }
        if let capturer = track.capturer as? BufferCapturer { videoSource(capturer) }
        try await room.localParticipant.publish(videoTrack: track)
    }
}
