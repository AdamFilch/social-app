import AVFoundation
import SwiftUI

struct SoundTrimmer: View {
    let levels: [Float]
    let durationMs: Int
    @Binding var start: Int
    @Binding var end: Int
    let playhead: Double?

    private var trimmable: Bool { durationMs >= 500 }

    var body: some View {
        VStack(spacing: 8) {
            GeometryReader { proxy in
                let width = proxy.size.width
                let inner = width - 20
                let startX = 10 + inner * fraction(start)
                let endX = 10 + inner * fraction(end)
                ZStack(alignment: .topLeading) {
                    WaveformTrack(levels: levels, mode: .playback(progress: playhead), height: 76)
                        .overlay {
                            ZStack(alignment: .topLeading) {
                                Color("Background").opacity(0.78).frame(width: startX)
                                Color("Background").opacity(0.78).frame(width: max(width - endX, 0)).offset(x: endX)
                                edge(width: endX - startX).offset(x: startX)
                                edge(width: endX - startX).offset(x: startX, y: 73)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .allowsHitTesting(false)
                        }
                        .offset(y: 2)
                        .accessibilityHidden(true)
                    handle(label: "Start", value: start, position: startX) { point in
                        start = clampedStart(milliseconds(at: point, inner: inner))
                    } adjust: { step in
                        start = clampedStart(Double(start + step))
                    }
                    handle(label: "End", value: end, position: endX) { point in
                        end = clampedEnd(milliseconds(at: point, inner: inner))
                    } adjust: { step in
                        end = clampedEnd(Double(end + step))
                    }
                }
            }
            .frame(height: 80)
            .coordinateSpace(.named("trimmer"))
            .disabled(!trimmable)
            HStack {
                Text("start \(Text(seconds(start)).bold().foregroundStyle(Color("TextPrimary")))")
                Spacer()
                Text("end \(Text(seconds(end)).bold().foregroundStyle(Color("TextPrimary")))")
            }
            .font(.footnote.monospaced())
            .foregroundStyle(Color("TextSecondary"))
            .accessibilityHidden(true)
        }
    }

    private func edge(width: CGFloat) -> some View {
        Rectangle().fill(Color("Outline")).frame(width: max(width, 0), height: 3)
    }

    private func handle(
        label: String,
        value: Int,
        position: CGFloat,
        drag: @escaping (CGFloat) -> Void,
        adjust: @escaping (Int) -> Void
    ) -> some View {
        RoundedRectangle(cornerRadius: 8, style: .continuous)
            .fill(Color("Accent"))
            .overlay(
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .strokeBorder(Color("Outline"), lineWidth: 2.5)
            )
            .overlay(Capsule().fill(Color("OnAccent")).frame(width: 3, height: 22))
            .frame(width: 20, height: 80)
            .frame(width: 44, height: 80)
            .contentShape(.rect)
            .offset(x: position - 22)
            .gesture(
                DragGesture(minimumDistance: 0, coordinateSpace: .named("trimmer"))
                    .onChanged { drag($0.location.x) }
            )
            .accessibilityElement()
            .accessibilityLabel(label)
            .accessibilityValue(String(format: "%.1f seconds", Double(value) / 1000))
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: adjust(100)
                case .decrement: adjust(-100)
                @unknown default: break
                }
            }
    }

    private func fraction(_ value: Int) -> CGFloat {
        CGFloat(value) / CGFloat(max(durationMs, 1))
    }

    private func milliseconds(at point: CGFloat, inner: CGFloat) -> Double {
        Double((point - 10) / max(inner, 1)) * Double(durationMs)
    }

    private func clampedStart(_ raw: Double) -> Int {
        max(min(snap(raw), (end - 500) / 100 * 100), 0)
    }

    private func clampedEnd(_ raw: Double) -> Int {
        min(max(snap(raw), start + 500), durationMs)
    }

    private func snap(_ raw: Double) -> Int {
        if raw >= Double(durationMs - 50) { return durationMs }
        return min(max(Int((raw / 100).rounded()) * 100, 0), durationMs)
    }

    private func seconds(_ value: Int) -> String {
        String(format: "%.1f s", Double(value) / 1000)
    }
}

func waveformLevels(of url: URL) -> [Float] {
    guard let file = try? AVAudioFile(forReading: url),
          let buffer = AVAudioPCMBuffer(
              pcmFormat: file.processingFormat,
              frameCapacity: AVAudioFrameCount(file.length)
          ),
          (try? file.read(into: buffer)) != nil,
          let samples = buffer.floatChannelData?[0] else { return [] }
    let frames = Int(buffer.frameLength)
    let bucket = max(Int(file.processingFormat.sampleRate * 0.05), 1)
    return stride(from: 0, to: frames, by: bucket).map { offset in
        let count = min(bucket, frames - offset)
        var sum: Float = 0
        for index in offset ..< (offset + count) {
            sum += samples[index] * samples[index]
        }
        let decibels = 20 * log10(max((sum / Float(count)).squareRoot(), 1e-6))
        return (max(decibels, -50) + 50) / 50
    }
}
