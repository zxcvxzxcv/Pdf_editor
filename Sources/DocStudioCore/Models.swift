import Foundation
import AppKit
import PDFKit
import CoreGraphics

public struct CodableColor: Codable, Equatable, Hashable {
    public var red: Double
    public var green: Double
    public var blue: Double
    public var alpha: Double

    public init(red: Double, green: Double, blue: Double, alpha: Double = 1.0) {
        self.red = red
        self.green = green
        self.blue = blue
        self.alpha = alpha
    }

    public init(nsColor: NSColor) {
        let converted = nsColor.usingColorSpace(.sRGB) ?? nsColor
        self.red = Double(converted.redComponent)
        self.green = Double(converted.greenComponent)
        self.blue = Double(converted.blueComponent)
        self.alpha = Double(converted.alphaComponent)
    }

    public var nsColor: NSColor {
        NSColor(srgbRed: CGFloat(red), green: CGFloat(green), blue: CGFloat(blue), alpha: CGFloat(alpha))
    }

    public var cgColor: CGColor {
        nsColor.cgColor
    }

    public static let black = CodableColor(red: 0.09, green: 0.09, blue: 0.09, alpha: 1.0)
    public static let charcoal = CodableColor(red: 0.24, green: 0.24, blue: 0.24, alpha: 1.0)
    public static let midGray = CodableColor(red: 0.48, green: 0.48, blue: 0.48, alpha: 1.0)
    public static let lightGray = CodableColor(red: 0.88, green: 0.88, blue: 0.88, alpha: 0.45)
    public static let white = CodableColor(red: 1.0, green: 1.0, blue: 1.0, alpha: 1.0)
    public static let red = CodableColor(red: 0.88, green: 0.18, blue: 0.18, alpha: 1.0)
    public static let blue = CodableColor(red: 0.12, green: 0.42, blue: 0.92, alpha: 1.0)
    public static let green = CodableColor(red: 0.13, green: 0.62, blue: 0.32, alpha: 1.0)
    public static let highlightGray = CodableColor(red: 0.55, green: 0.55, blue: 0.55, alpha: 0.32)
    public static let highlightYellow = CodableColor(red: 1.0, green: 0.93, blue: 0.25, alpha: 0.42)
    public static let highlightGreen = CodableColor(red: 0.45, green: 0.95, blue: 0.55, alpha: 0.38)
    public static let highlightPink = CodableColor(red: 1.0, green: 0.52, blue: 0.72, alpha: 0.38)
    public static let highlightBlue = CodableColor(red: 0.42, green: 0.78, blue: 1.0, alpha: 0.38)
}

public enum PDFTool: String, CaseIterable, Identifiable {
    case select
    case text
    case whiteout
    case overwriteText
    case highlight
    case pen
    case rectangle
    case ellipse
    case line
    case arrow
    case signature
    case image

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .select: return "선택"
        case .text: return "텍스트"
        case .whiteout: return "화이트아웃"
        case .overwriteText: return "덮어쓰기"
        case .highlight: return "형광펜"
        case .pen: return "펜"
        case .rectangle: return "사각형"
        case .ellipse: return "원"
        case .line: return "직선"
        case .arrow: return "화살표"
        case .signature: return "서명"
        case .image: return "이미지"
        }
    }

    public var symbolName: String {
        switch self {
        case .select: return "cursorarrow"
        case .text: return "character.textbox"
        case .whiteout: return "eraser.fill"
        case .overwriteText: return "rectangle.and.pencil.and.ellipsis"
        case .highlight: return "highlighter"
        case .pen: return "pencil.tip"
        case .rectangle: return "rectangle"
        case .ellipse: return "circle"
        case .line: return "line.diagonal"
        case .arrow: return "arrow.up.right"
        case .signature: return "signature"
        case .image: return "photo"
        }
    }

    public var tooltip: String {
        switch self {
        case .select: return "개체 선택, 이동 및 크기 조절 (V)"
        case .text: return "새 텍스트 추가 (T)"
        case .whiteout: return "기존 텍스트/영역 가리기 (W)"
        case .overwriteText: return "기존 텍스트를 가리고 새 텍스트 덮어쓰기 (O)"
        case .highlight: return "형광펜 강조 표시 (H)"
        case .pen: return "자유 필기 그리기 (P)"
        case .rectangle: return "사각형 도형 (R)"
        case .ellipse: return "원/타원 도형 (E)"
        case .line: return "직선 그리기 (L)"
        case .arrow: return "화살표 그리기 (A)"
        case .signature: return "서명 만들기 및 삽입 (S)"
        case .image: return "이미지 또는 도장 삽입 (I)"
        }
    }
}

public enum OverlayKind: String, Codable, Equatable {
    case whiteout
    case text
    case highlight
    case freehand
    case rectangle
    case ellipse
    case line
    case arrow
    case image
}

public struct CodablePoint: Codable, Equatable {
    public var x: CGFloat
    public var y: CGFloat

    public init(_ point: CGPoint) {
        self.x = point.x
        self.y = point.y
    }

    public init(x: CGFloat, y: CGFloat) {
        self.x = x
        self.y = y
    }

    public var cgPoint: CGPoint { CGPoint(x: x, y: y) }
}

/// An editable overlay placed on a PDF page.
/// All coordinates (`rect` and `points`) are in **top-left PDF point coordinates**
/// relative to the page's displayed (rotation-adjusted) bounds `(0...width, 0...height)`.
public struct OverlayElement: Identifiable, Codable, Equatable {
    public var id: UUID
    public var kind: OverlayKind
    public var rect: CGRect
    public var text: String
    public var fontName: String
    public var fontSize: CGFloat
    public var isBold: Bool
    public var isItalic: Bool
    public var textAlignment: Int // 0 = left, 1 = center, 2 = right
    public var strokeColor: CodableColor
    public var fillColor: CodableColor?
    public var lineWidth: CGFloat
    public var opacity: CGFloat
    public var points: [CodablePoint]
    public var imageData: Data?
    public var isSignature: Bool

    public init(
        id: UUID = UUID(),
        kind: OverlayKind,
        rect: CGRect,
        text: String = "",
        fontName: String = "AppleSDGothicNeo-Regular",
        fontSize: CGFloat = 14,
        isBold: Bool = false,
        isItalic: Bool = false,
        textAlignment: Int = 0,
        strokeColor: CodableColor = .black,
        fillColor: CodableColor? = nil,
        lineWidth: CGFloat = 2.0,
        opacity: CGFloat = 1.0,
        points: [CodablePoint] = [],
        imageData: Data? = nil,
        isSignature: Bool = false
    ) {
        self.id = id
        self.kind = kind
        self.rect = rect
        self.text = text
        self.fontName = fontName
        self.fontSize = fontSize
        self.isBold = isBold
        self.isItalic = isItalic
        self.textAlignment = textAlignment
        self.strokeColor = strokeColor
        self.fillColor = fillColor
        self.lineWidth = lineWidth
        self.opacity = opacity
        self.points = points
        self.imageData = imageData
        self.isSignature = isSignature
    }

    public mutating func translate(dx: CGFloat, dy: CGFloat) {
        rect = rect.offsetBy(dx: dx, dy: dy)
        if !points.isEmpty {
            points = points.map { CodablePoint(x: $0.x + dx, y: $0.y + dy) }
        }
    }

    public mutating func resize(to newRect: CGRect) {
        let clamped = CGRect(
            x: newRect.origin.x,
            y: newRect.origin.y,
            width: max(8, newRect.width),
            height: max(8, newRect.height)
        )
        if !points.isEmpty && rect.width > 0.01 && rect.height > 0.01 {
            let sx = clamped.width / rect.width
            let sy = clamped.height / rect.height
            points = points.map { pt in
                CodablePoint(
                    x: clamped.minX + (pt.x - rect.minX) * sx,
                    y: clamped.minY + (pt.y - rect.minY) * sy
                )
            }
        }
        rect = clamped
    }
}

public struct PDFPageItem: Identifiable {
    public let id: UUID
    public var page: PDFPage
    public var overlays: [OverlayElement]

    public init(id: UUID = UUID(), page: PDFPage, overlays: [OverlayElement] = []) {
        self.id = id
        self.page = page
        self.overlays = overlays
    }

    /// Displayed page size in PDF points, accounting for page rotation.
    public var displaySize: CGSize {
        let box = page.bounds(for: .mediaBox)
        let rot = ((page.rotation % 360) + 360) % 360
        if rot == 90 || rot == 270 {
            return CGSize(width: box.height, height: box.width)
        }
        return box.size
    }
}

public struct SavedSignature: Identifiable, Codable, Equatable {
    public var id: UUID
    public var name: String
    public var pngData: Data
    public var createdAt: Date

    public init(id: UUID = UUID(), name: String, pngData: Data, createdAt: Date = Date()) {
        self.id = id
        self.name = name
        self.pngData = pngData
        self.createdAt = createdAt
    }
}

public enum DocStudioError: LocalizedError {
    case fileReadFailed(String)
    case invalidFormat(String)
    case saveFailed(String)
    case commandFailed(String)
    case invalidPageRange(String)
    case encryptedDocument(String)

    public var errorDescription: String? {
        switch self {
        case .fileReadFailed(let msg): return "파일을 읽을 수 없습니다: \(msg)"
        case .invalidFormat(let msg): return "지원하지 않거나 손상된 파일 형식입니다: \(msg)"
        case .saveFailed(let msg): return "파일을 저장할 수 없습니다: \(msg)"
        case .commandFailed(let msg): return "내부 처리 중 오류가 발생했습니다: \(msg)"
        case .invalidPageRange(let msg): return "올바르지 않은 페이지 범위입니다: \(msg)"
        case .encryptedDocument(let msg): return "암호화되거나 보호된 문서입니다: \(msg)"
        }
    }
}
