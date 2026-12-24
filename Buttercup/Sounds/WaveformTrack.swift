import SwiftUI

struct WaveformTrack: View {
    enum Mode {
        case recording(elapsed: TimeInterval, limit: TimeInterval)
        case playback(progress: Double?)
    }

    let levels: [Float]
    let mode: Mode
    let height: CGFloat

    var body: some View {
        Canvas { context, size in
            let inner = size.width - 20
            switch mode {
            case let .recording(_, limit):
                let slots = Int((limit / 0.19).rounded())
                let slot = inner / CGFloat(slots)
                for index in 0 ..< slots {
                    let center = 10 + slot * (CGFloat(index) + 0.5)
                    if index < levels.count {
                        drawBar(level: levels[index], center: center, in: context, size: size)
                    } else {
                        let dot = CGRect(x: center - 2, y: size.height / 2 - 2, width: 4, height: 4)
                        context.fill(Path(ellipseIn: dot), with: .color(Color("TextSecondary").opacity(0.35)))
                    }
                }
            case let .playback(progress):
                let count = max(Int(inner / 5), 1)
                for index in 0 ..< count {
                    let start = levels.count * index / count
                    let end = max(levels.count * (index + 1) / count, start + 1)
                    let level = levels.isEmpty ? 0 : levels[start ..< min(end, levels.count)].max() ?? 0
                    let center = 10 + inner * (CGFloat(index) + 0.5) / CGFloat(count)
                    drawBar(level: level, center: center, in: context, size: size)
                }
                if let progress {
                    let playhead = CGRect(x: 10 + inner * progress - 1.25, y: 6, width: 2.5, height: size.height - 12)
                    context.fill(Path(roundedRect: playhead, cornerRadius: 1.25), with: .color(Color("Danger")))
                }
            }
        }
        .frame(height: height)
        .background(Color("Background"), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).strokeBorder(Color("Outline"), lineWidth: 2))
        .accessibilityElement()
        .accessibilityLabel(label)
        .accessibilityValue(value)
    }

    private func drawBar(level: Float, center: CGFloat, in context: GraphicsContext, size: CGSize) {
        let low: CGFloat = 4
        let bar = low + CGFloat(level) * (height * 0.75 - low)
        let rect = CGRect(x: center - 1.5, y: (size.height - bar) / 2, width: 3, height: bar)
        context.fill(Path(roundedRect: rect, cornerRadius: 1.5), with: .color(Color("TextPrimary")))
    }

    private var label: String {
        if case .recording = mode { "Recording" } else { "Recorded sound" }
    }

    private var value: String {
        if case let .recording(elapsed, limit) = mode { "\(Int(elapsed) / 2 * 2) of \(Int(limit)) seconds" } else { "" }
    }
}
