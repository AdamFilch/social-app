import ButtercupKit
import CoreImage.CIFilterBuiltins
import SwiftUI

private let paper = Color(red: 0xFF / 255, green: 0xFD / 255, blue: 0xF5 / 255)
private let ink = Color(red: 0x1E / 255, green: 0x2A / 255, blue: 0x1A / 255)

struct PairCodeCard: View {
    enum Phase { case loading, ready, failed, expiredOffline }

    let invite: Invite?
    let phase: Phase
    let now: Date
    let newCodeBusy: Bool
    let newCodeFailed: Bool
    let onNewCode: () -> Void
    let onRetry: () -> Void
    @Environment(\.dynamicTypeSize) private var typeSize

    private var expired: Bool { phase == .expiredOffline }
    private var shown: Invite? { phase == .loading || phase == .failed ? nil : invite }

    var body: some View {
        VStack(spacing: 14) {
            Text("Your code")
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .accessibilityAddTraits(.isHeader)
            qrTile
            codeText
            expiryRow
            share
        }
        .padding(16)
        .background(Color("Surface"), in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Color("Outline"), lineWidth: 2.5))
    }

    private var qrTile: some View {
        ZStack {
            if let shown {
                QRTile(text: shown.url.absoluteString)
                    .opacity(expired ? 0.14 : 1)
                    .id(shown.code)
                    .transition(.opacity)
                if expired {
                    VStack(spacing: 6) {
                        Image(systemName: "arrow.clockwise").font(.title2.weight(.bold))
                        Text("This code expired").font(.subheadline.bold())
                    }
                    .foregroundStyle(ink)
                }
            } else if phase == .failed {
                VStack(spacing: 8) {
                    Text("Couldn't get a code").font(.subheadline.bold()).foregroundStyle(ink)
                    Button("Try again", action: onRetry).buttonStyle(PillButtonStyle(size: .small))
                }
            } else {
                ProgressView().tint(Color("TextSecondary"))
            }
        }
        .frame(width: 200, height: 200)
        .padding(12)
        .background(paper, in: .rect(cornerRadius: 20))
        .overlay(RoundedRectangle(cornerRadius: 20).strokeBorder(Color("Outline"), lineWidth: 2.5))
        .animation(.easeOut(duration: 0.15), value: shown?.code)
        .accessibilityElement(children: expired ? .ignore : .contain)
        .accessibilityHidden(!expired)
        .accessibilityLabel("Your code expired. You're offline.")
    }

    @ViewBuilder
    private var codeText: some View {
        if let shown {
            CodeText(text: shown.display, struck: expired)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .id(shown.code)
                .transition(.opacity)
                .animation(.easeOut(duration: 0.15), value: shown.code)
                .contextMenu {
                    Button("Copy code", systemImage: "doc.on.doc") { UIPasteboard.general.string = shown.code }
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("Your code, \(shown.code.map(String.init).joined(separator: ", "))")
                .accessibilityAction(named: "Copy code") { UIPasteboard.general.string = shown.code }
        } else {
            CodeText(text: "···-···", struck: false)
                .dynamicTypeSize(...DynamicTypeSize.accessibility2)
                .opacity(0.5)
                .accessibilityHidden(true)
        }
    }

    private var expiryRow: some View {
        (typeSize.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading, spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))) {
            Text(expiryText)
                .font(.subheadline.weight(.medium))
                .monospacedDigit()
                .foregroundStyle(Color(newCodeFailed ? "Danger" : "TextSecondary"))
                .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: onNewCode) {
                HStack(spacing: 6) {
                    if newCodeBusy { ProgressView() } else { Image(systemName: "arrow.clockwise") }
                    Text("New code")
                }
            }
            .buttonStyle(PillButtonStyle(size: .small))
            .disabled(newCodeBusy || phase == .loading || phase == .failed)
        }
        .frame(minHeight: 44)
        .animation(.easeOut(duration: 0.15), value: newCodeFailed)
    }

    private var expiryText: String {
        if newCodeFailed { return "Couldn't get a new code. Try again" }
        switch phase {
        case .loading: return "Getting your code…"
        case .failed: return ""
        case .expiredOffline: return "You're offline. A new code comes when you're back."
        case .ready:
            let minutes = max(1, Int(ceil((invite?.expiresAt.timeIntervalSince(now) ?? 0) / 60)))
            return "Expires in \(minutes) min"
        }
    }

    @ViewBuilder
    private var share: some View {
        let label = Label("Share link", systemImage: "square.and.arrow.up").frame(maxWidth: .infinity)
        if let shown, phase == .ready {
            ShareLink(item: "Pair with me on buttercup: \(shown.display) \(shown.url.absoluteString)") { label }
                .buttonStyle(PillButtonStyle(height: 52, sticker: true))
        } else {
            Button {} label: { label }
                .buttonStyle(PillButtonStyle(height: 52, sticker: true))
                .disabled(true)
        }
    }
}

private struct CodeText: View {
    let text: String
    let struck: Bool
    @ScaledMetric(relativeTo: .largeTitle) private var size = 38

    var body: some View {
        Text(text)
            .font(.system(size: size, weight: .heavy, design: .monospaced))
            .monospacedDigit()
            .strikethrough(struck, pattern: .solid, color: Color("TextSecondary"))
            .foregroundStyle(Color(struck ? "TextSecondary" : "TextPrimary"))
            .lineLimit(1)
            .minimumScaleFactor(0.5)
            .frame(maxWidth: .infinity)
    }
}

private struct QRTile: View {
    let text: String
    private static let context = CIContext()

    var body: some View {
        if let image = Self.render(text) {
            Image(uiImage: image).resizable().interpolation(.none).accessibilityHidden(true)
        }
    }

    private static func render(_ text: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(text.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.applyingFilter("CIFalseColor", parameters: [
            "inputColor0": CIColor(color: UIColor(ink)),
            "inputColor1": CIColor(color: UIColor(paper)),
        ]), let cg = context.createCGImage(output, from: output.extent) else { return nil }
        let scale = 8, quiet = 4
        let modules = cg.width
        let side = CGFloat((modules + quiet * 2) * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { ctx in
            UIColor(paper).setFill()
            ctx.fill(CGRect(origin: .zero, size: CGSize(width: side, height: side)))
            ctx.cgContext.interpolationQuality = .none
            let inset = CGFloat(quiet * scale)
            UIImage(cgImage: cg).draw(in: CGRect(x: inset, y: inset, width: CGFloat(modules * scale), height: CGFloat(modules * scale)))
        }
    }
}
