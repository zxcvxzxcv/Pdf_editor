import SwiftUI
import AppKit
import DocStudioCore

struct SignaturePadView: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var strokes: [[CGPoint]] = []
    @ViewState private var currentStroke: [CGPoint] = []
    @ViewState private var inkColor: NSColor = NSColor(white: 0.08, alpha: 1.0)
    @ViewState private var strokeWidth: CGFloat = 2.8
    @ViewState private var signatureName: String = "내 서명"
    @ViewState private var saveToLibrary: Bool = true
    @ViewState private var padSize: CGSize = CGSize(width: 440, height: 180)

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("서명 만들기 및 삽입", systemImage: "signature")
                    .font(.headline)
                    .foregroundStyle(MonoTheme.inkPrimary)
                Spacer()
                Button("닫기") { dismiss() }
                    .buttonStyle(MonoSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }

            // Saved signatures gallery
            if !state.savedSignatures.isEmpty {
                VStack(alignment: .leading, spacing: 6) {
                    Text("저장된 서명 (클릭하여 바로 삽입)")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(state.savedSignatures) { sig in
                                VStack(spacing: 4) {
                                    if let img = NSImage(data: sig.pngData) {
                                        Image(nsImage: img)
                                            .resizable()
                                            .scaledToFit()
                                            .frame(width: 110, height: 48)
                                            .padding(6)
                                            .background(Color.white)
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 6)
                                                    .stroke(MonoTheme.borderSubtle, lineWidth: 1)
                                            )
                                    }
                                    HStack(spacing: 4) {
                                        Text(sig.name)
                                            .font(.caption2)
                                            .foregroundStyle(MonoTheme.inkPrimary)
                                            .lineLimit(1)
                                        Button {
                                            state.deleteSavedSignature(sig.id)
                                        } label: {
                                            Image(systemName: "trash")
                                                .font(.caption2)
                                                .foregroundStyle(MonoTheme.inkSecondary)
                                        }
                                        .buttonStyle(.plain)
                                    }
                                }
                                .contentShape(Rectangle())
                                .onTapGesture {
                                    state.placeImageOnCurrentPage(data: sig.pngData, isSignature: true)
                                    dismiss()
                                }
                            }
                        }
                    }
                }
                Rectangle().fill(MonoTheme.borderSubtle).frame(height: 1)
            }

            // Drawing pad
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("아래 영역에 마우스 또는 트랙패드로 서명하세요")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Spacer()

                    HStack(spacing: 6) {
                        colorDot(NSColor(white: 0.08, alpha: 1.0), label: "검정")
                        colorDot(NSColor(white: 0.28, alpha: 1.0), label: "차콜")
                        colorDot(NSColor(white: 0.48, alpha: 1.0), label: "회색")
                    }

                    Slider(value: $strokeWidth, in: 1.5...6.0)
                        .frame(width: 75)
                        .help("펜 굵기")

                    Button("지우기") {
                        strokes.removeAll()
                        currentStroke.removeAll()
                    }
                    .buttonStyle(MonoSecondaryButtonStyle())
                    .disabled(strokes.isEmpty && currentStroke.isEmpty)
                }

                ZStack {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.white)
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .stroke(MonoTheme.borderMedium, lineWidth: 1)
                        )

                    // Subtle baseline guide
                    Path { path in
                        let y = padSize.height * 0.76
                        path.move(to: CGPoint(x: 24, y: y))
                        path.addLine(to: CGPoint(x: padSize.width - 24, y: y))
                    }
                    .stroke(Color.gray.opacity(0.28), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

                    Canvas { context, _ in
                        let color = Color(nsColor: inkColor)
                        for stroke in strokes + (currentStroke.isEmpty ? [] : [currentStroke]) {
                            guard stroke.count >= 2 else { continue }
                            var path = Path()
                            path.move(to: stroke[0])
                            for i in 1..<stroke.count {
                                let prev = stroke[i - 1]
                                let curr = stroke[i]
                                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                                path.addQuadCurve(to: mid, control: prev)
                            }
                            if let last = stroke.last {
                                path.addLine(to: last)
                            }
                            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: strokeWidth, lineCap: .round, lineJoin: .round))
                        }
                    }
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                currentStroke.append(value.location)
                            }
                            .onEnded { _ in
                                if currentStroke.count >= 2 {
                                    strokes.append(currentStroke)
                                }
                                currentStroke = []
                            }
                    )
                }
                .frame(width: padSize.width, height: padSize.height)
            }

            HStack(spacing: 12) {
                Toggle("서명 목록에 저장", isOn: $saveToLibrary)
                    .font(.caption)
                if saveToLibrary {
                    TextField("서명 이름", text: $signatureName)
                        .textFieldStyle(.roundedBorder)
                        .frame(width: 140)
                }
                Spacer()
                Button("페이지에 서명 삽입") {
                    if let png = renderSignaturePNG() {
                        if saveToLibrary {
                            state.addSavedSignature(name: signatureName, pngData: png)
                        }
                        state.placeImageOnCurrentPage(data: png, isSignature: true)
                        dismiss()
                    }
                }
                .buttonStyle(MonoPrimaryButtonStyle())
                .disabled(strokes.isEmpty)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 490)
        .background(MonoTheme.surfaceWindow)
    }

    private func colorDot(_ color: NSColor, label: String) -> some View {
        let isSelected = color == inkColor
        return Circle()
            .fill(Color(nsColor: color))
            .frame(width: 16, height: 16)
            .overlay(
                Circle()
                    .stroke(isSelected ? MonoTheme.borderStrong : MonoTheme.borderSubtle, lineWidth: isSelected ? 2 : 0.75)
                    .padding(isSelected ? -2.5 : 0)
            )
            .onTapGesture { inkColor = color }
            .help(label)
    }

    private func renderSignaturePNG() -> Data? {
        let allPoints = strokes.flatMap { $0 }
        guard let first = allPoints.first else { return nil }

        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in allPoints {
            minX = min(minX, p.x); maxX = max(maxX, p.x)
            minY = min(minY, p.y); maxY = max(maxY, p.y)
        }

        let pad: CGFloat = max(12, strokeWidth * 2.5)
        let cropW = max(24, (maxX - minX) + pad * 2)
        let cropH = max(24, (maxY - minY) + pad * 2)
        let scale: CGFloat = 3.0 // Crisp 3x Retina PNG

        let pixelW = Int((cropW * scale).rounded())
        let pixelH = Int((cropH * scale).rounded())

        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: CGColorSpaceCreateDeviceRGB(),
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else { return nil }

        ctx.scaleBy(x: scale, y: scale)
        // Flip so SwiftUI top-left coordinates match
        ctx.translateBy(x: 0, y: cropH)
        ctx.scaleBy(x: 1, y: -1)
        ctx.translateBy(x: -(minX - pad), y: -(minY - pad))

        ctx.setStrokeColor(inkColor.cgColor)
        ctx.setLineWidth(strokeWidth)
        ctx.setLineCap(.round)
        ctx.setLineJoin(.round)

        for stroke in strokes where stroke.count >= 2 {
            ctx.move(to: stroke[0])
            for i in 1..<stroke.count {
                let prev = stroke[i - 1]
                let curr = stroke[i]
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                ctx.addQuadCurve(to: mid, control: prev)
            }
            if let last = stroke.last {
                ctx.addLine(to: last)
            }
            ctx.strokePath()
        }

        guard let cgImage = ctx.makeImage() else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        return rep.representation(using: .png, properties: [:])
    }
}
