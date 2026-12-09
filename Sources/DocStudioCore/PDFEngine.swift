import Foundation
import AppKit
import PDFKit
import CoreGraphics

public enum PDFEngine {
    public static let a4Size = CGSize(width: 595.28, height: 841.89)

    /// Load all pages from a PDF URL into editable `PDFPageItem` values.
    public static func loadPages(from url: URL) throws -> [PDFPageItem] {
        guard let doc = PDFDocument(url: url) else {
            throw DocStudioError.fileReadFailed(url.lastPathComponent)
        }
        guard !doc.isLocked else {
            throw DocStudioError.encryptedDocument("암호로 잠긴 PDF 파일입니다.")
        }
        var items: [PDFPageItem] = []
        items.reserveCapacity(doc.pageCount)
        for idx in 0..<doc.pageCount {
            if let page = doc.page(at: idx), let copy = page.copy() as? PDFPage {
                items.append(PDFPageItem(page: copy))
            }
        }
        return items
    }

    /// Create a fresh blank PDF page (default A4) backed by a real PDFPage.
    public static func createBlankPage(size: CGSize = a4Size) -> PDFPage {
        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: size)
        if let consumer = CGDataConsumer(data: data as CFMutableData),
           let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) {
            ctx.beginPage(mediaBox: &box)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(box)
            ctx.endPage()
            ctx.closePDF()
            if let doc = PDFDocument(data: data as Data), let page = doc.page(at: 0) {
                return page
            }
        }
        return PDFPage()
    }

    /// Create a PDF page from image data, fitted neatly inside an A4 page (matching portrait/landscape orientation).
    public static func createPage(fromImageData imageData: Data, margin: CGFloat = 24) throws -> PDFPage {
        guard let image = NSImage(data: imageData) else {
            throw DocStudioError.invalidFormat("이미지 파일을 읽을 수 없습니다.")
        }
        let imgSize = image.size
        guard imgSize.width > 0 && imgSize.height > 0 else {
            throw DocStudioError.invalidFormat("이미지 크기가 올바르지 않습니다.")
        }

        let isLandscape = imgSize.width > imgSize.height
        let pageSize = isLandscape
            ? CGSize(width: a4Size.height, height: a4Size.width)
            : a4Size
        let availableW = max(1, pageSize.width - margin * 2)
        let availableH = max(1, pageSize.height - margin * 2)
        let scale = min(availableW / imgSize.width, availableH / imgSize.height)
        let drawW = imgSize.width * scale
        let drawH = imgSize.height * scale
        let drawRect = CGRect(
            x: (pageSize.width - drawW) * 0.5,
            y: (pageSize.height - drawH) * 0.5,
            width: drawW,
            height: drawH
        )

        let data = NSMutableData()
        var box = CGRect(origin: .zero, size: pageSize)
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let ctx = CGContext(consumer: consumer, mediaBox: &box, nil) else {
            throw DocStudioError.saveFailed("이미지 PDF 페이지를 생성할 수 없습니다.")
        }

        ctx.beginPage(mediaBox: &box)
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(box)

        let prevCtx = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        image.draw(
            in: drawRect,
            from: .zero,
            operation: .sourceOver,
            fraction: 1.0,
            respectFlipped: false,
            hints: [.interpolation: NSImageInterpolation.high.rawValue]
        )
        NSGraphicsContext.current = prevCtx

        ctx.endPage()
        ctx.closePDF()

        guard let doc = PDFDocument(data: data as Data), let page = doc.page(at: 0) else {
            throw DocStudioError.saveFailed("이미지 PDF 페이지를 불러올 수 없습니다.")
        }
        return page
    }

    /// Export a single PDF page (including overlays) as a high-resolution PNG file.
    public static func exportPageAsPNG(item: PDFPageItem, scale: CGFloat = 2.0, to url: URL) throws {
        let image = renderPageImage(item: item, scale: scale)
        guard let tiff = image.tiffRepresentation,
              let rep = NSBitmapImageRep(data: tiff),
              let pngData = rep.representation(using: .png, properties: [:]) else {
            throw DocStudioError.saveFailed("PNG 이미지를 생성할 수 없습니다.")
        }
        try pngData.write(to: url, options: .atomic)
    }

    /// Search for text across both underlying PDF page text and text overlays.
    /// Returns 0-based page indices containing at least one case-insensitive match.
    public static func searchPages(_ pages: [PDFPageItem], query: String) -> [Int] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        var matches: [Int] = []
        for (idx, item) in pages.enumerated() {
            let pageText = item.page.string ?? ""
            if pageText.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil {
                matches.append(idx)
                continue
            }
            let overlayMatch = item.overlays.contains { el in
                el.kind == .text && el.text.range(of: trimmed, options: [.caseInsensitive, .diacriticInsensitive]) != nil
            }
            if overlayMatch {
                matches.append(idx)
            }
        }
        return matches
    }

    /// Parse a human-friendly 1-based page range string such as `"1-3, 5, 7-9"` into sorted 0-based indices.
    public static func parsePageRange(_ rangeText: String, totalPages: Int) throws -> [Int] {
        let trimmed = rangeText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, totalPages > 0 else {
            throw DocStudioError.invalidPageRange("페이지 범위를 입력해주세요. (예: 1-3, 5)")
        }

        var result: [Int] = []
        var seen = Set<Int>()
        let parts = trimmed.split(separator: ",").map { $0.trimmingCharacters(in: .whitespaces) }

        for part in parts where !part.isEmpty {
            if part.contains("-") {
                let bounds = part.split(separator: "-", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                guard bounds.count == 2,
                      let start = Int(bounds[0]),
                      let end = Int(bounds[1]),
                      start >= 1, end >= start, end <= totalPages else {
                    throw DocStudioError.invalidPageRange("'\(part)' 범위가 올바르지 않습니다. (1~\(totalPages))")
                }
                for p in start...end {
                    let idx = p - 1
                    if seen.insert(idx).inserted {
                        result.append(idx)
                    }
                }
            } else {
                guard let single = Int(part), single >= 1, single <= totalPages else {
                    throw DocStudioError.invalidPageRange("'\(part)' 페이지 번호가 올바르지 않습니다. (1~\(totalPages))")
                }
                let idx = single - 1
                if seen.insert(idx).inserted {
                    result.append(idx)
                }
            }
        }

        guard !result.isEmpty else {
            throw DocStudioError.invalidPageRange("추출할 페이지가 없습니다.")
        }
        return result
    }

    /// Export pages (with their current order, rotation, and overlays) to a crisp vector PDF file.
    public static func exportPDF(pages: [PDFPageItem], to url: URL) throws {
        guard !pages.isEmpty else {
            throw DocStudioError.saveFailed("저장할 페이지가 없습니다.")
        }

        var initialBox = CGRect(origin: .zero, size: pages[0].displaySize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &initialBox, nil) else {
            throw DocStudioError.saveFailed("PDF 출력 컨텍스트를 생성할 수 없습니다.")
        }

        for item in pages {
            let size = item.displaySize
            var mediaBox = CGRect(origin: .zero, size: size)
            ctx.beginPage(mediaBox: &mediaBox)

            // 1. White paper base
            ctx.saveGState()
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)
            ctx.restoreGState()

            // 2. Original PDF page (PDFPage.draw applies page.rotation & mediaBox origin)
            ctx.saveGState()
            item.page.draw(with: .mediaBox, to: ctx)
            ctx.restoreGState()

            // 3. Overlays in top-left coordinate system
            ctx.saveGState()
            ctx.translateBy(x: 0, y: size.height)
            ctx.scaleBy(x: 1, y: -1)
            drawOverlays(item.overlays, in: ctx, selectedID: nil)
            ctx.restoreGState()

            ctx.endPage()
        }

        ctx.closePDF()
    }

    /// Render a single page + overlays to an NSImage (for thumbnails, previews, and tests).
    public static func renderPageImage(item: PDFPageItem, scale: CGFloat = 1.0) -> NSImage {
        let size = item.displaySize
        let pixelW = max(1, Int((size.width * scale).rounded()))
        let pixelH = max(1, Int((size.height * scale).rounded()))

        let colorSpace = CGColorSpaceCreateDeviceRGB()
        guard let ctx = CGContext(
            data: nil,
            width: pixelW,
            height: pixelH,
            bitsPerComponent: 8,
            bytesPerRow: 0,
            space: colorSpace,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ) else {
            return NSImage(size: size)
        }

        ctx.interpolationQuality = .high
        ctx.scaleBy(x: scale, y: scale)

        // White background
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(CGRect(origin: .zero, size: size))

        // Original PDF page
        ctx.saveGState()
        item.page.draw(with: .mediaBox, to: ctx)
        ctx.restoreGState()

        // Overlays in top-left coordinates
        ctx.saveGState()
        ctx.translateBy(x: 0, y: size.height)
        ctx.scaleBy(x: 1, y: -1)
        drawOverlays(item.overlays, in: ctx, selectedID: nil)
        ctx.restoreGState()

        guard let cgImage = ctx.makeImage() else {
            return NSImage(size: size)
        }
        return NSImage(cgImage: cgImage, size: size)
    }

    /// Draw overlays into a **top-left flipped** CGContext (used by both PDF export and on-screen canvas).
    public static func drawOverlays(_ overlays: [OverlayElement], in ctx: CGContext, selectedID: UUID? = nil) {
        for el in overlays {
            drawElement(el, in: ctx)
            if el.id == selectedID {
                drawSelectionFrame(for: el.rect, in: ctx)
            }
        }
    }

    public static func drawElement(_ el: OverlayElement, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setAlpha(el.opacity)

        switch el.kind {
        case .whiteout:
            let bg = el.fillColor ?? .white
            ctx.setFillColor(bg.cgColor)
            ctx.fill(el.rect)

        case .highlight:
            let bg = el.fillColor ?? .highlightYellow
            ctx.setBlendMode(.multiply)
            ctx.setFillColor(bg.cgColor)
            let path = CGPath(roundedRect: el.rect, cornerWidth: 2, cornerHeight: 2, transform: nil)
            ctx.addPath(path)
            ctx.fillPath()

        case .rectangle:
            if let fill = el.fillColor {
                ctx.setFillColor(fill.cgColor)
                ctx.fill(el.rect)
            }
            ctx.setStrokeColor(el.strokeColor.cgColor)
            ctx.setLineWidth(el.lineWidth)
            ctx.stroke(el.rect)

        case .ellipse:
            if let fill = el.fillColor {
                ctx.setFillColor(fill.cgColor)
                ctx.fillEllipse(in: el.rect)
            }
            ctx.setStrokeColor(el.strokeColor.cgColor)
            ctx.setLineWidth(el.lineWidth)
            ctx.strokeEllipse(in: el.rect)

        case .line, .arrow:
            guard el.points.count >= 2 else { break }
            let start = el.points[0].cgPoint
            let end = el.points[1].cgPoint
            ctx.setStrokeColor(el.strokeColor.cgColor)
            ctx.setLineWidth(el.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: start)
            ctx.addLine(to: end)
            ctx.strokePath()

            if el.kind == .arrow {
                let angle = atan2(end.y - start.y, end.x - start.x)
                let headLen = max(10, el.lineWidth * 4.5)
                let spread: CGFloat = .pi / 6.5
                let p1 = CGPoint(
                    x: end.x - headLen * cos(angle - spread),
                    y: end.y - headLen * sin(angle - spread)
                )
                let p2 = CGPoint(
                    x: end.x - headLen * cos(angle + spread),
                    y: end.y - headLen * sin(angle + spread)
                )
                ctx.move(to: end)
                ctx.addLine(to: p1)
                ctx.move(to: end)
                ctx.addLine(to: p2)
                ctx.strokePath()
            }

        case .freehand:
            guard el.points.count >= 2 else { break }
            ctx.setStrokeColor(el.strokeColor.cgColor)
            ctx.setLineWidth(el.lineWidth)
            ctx.setLineCap(.round)
            ctx.setLineJoin(.round)
            ctx.move(to: el.points[0].cgPoint)
            for i in 1..<el.points.count {
                let prev = el.points[i - 1].cgPoint
                let curr = el.points[i].cgPoint
                let mid = CGPoint(x: (prev.x + curr.x) * 0.5, y: (prev.y + curr.y) * 0.5)
                ctx.addQuadCurve(to: mid, control: prev)
            }
            if let last = el.points.last?.cgPoint {
                ctx.addLine(to: last)
            }
            ctx.strokePath()

        case .text:
            // Optional opaque background (for overwrite-text / whiteout+text!)
            if let fill = el.fillColor {
                ctx.setFillColor(fill.cgColor)
                ctx.fill(el.rect)
            }
            let prevCtx = NSGraphicsContext.current
            let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
            NSGraphicsContext.current = nsCtx
            let font = resolveFont(name: el.fontName, size: el.fontSize, bold: el.isBold, italic: el.isItalic)
            let para = NSMutableParagraphStyle()
            switch el.textAlignment {
            case 1: para.alignment = .center
            case 2: para.alignment = .right
            default: para.alignment = .left
            }
            para.lineBreakMode = .byWordWrapping
            let attrs: [NSAttributedString.Key: Any] = [
                .font: font,
                .foregroundColor: el.strokeColor.nsColor,
                .paragraphStyle: para
            ]
            let insetRect = el.rect.insetBy(dx: 4, dy: 3)
            (el.text as NSString).draw(with: insetRect, options: [.usesLineFragmentOrigin, .usesFontLeading], attributes: attrs)
            NSGraphicsContext.current = prevCtx

        case .image:
            if let data = el.imageData, let img = NSImage(data: data) {
                let prevCtx = NSGraphicsContext.current
                let nsCtx = NSGraphicsContext(cgContext: ctx, flipped: true)
                NSGraphicsContext.current = nsCtx
                img.draw(in: el.rect, from: .zero, operation: .sourceOver, fraction: el.opacity, respectFlipped: true, hints: [.interpolation: NSImageInterpolation.high.rawValue])
                NSGraphicsContext.current = prevCtx
            }
        }

        ctx.restoreGState()
    }

    public static func resolveFont(name: String, size: CGFloat, bold: Bool, italic: Bool) -> NSFont {
        var font = NSFont(name: name, size: size) ?? NSFont.systemFont(ofSize: size)
        let manager = NSFontManager.shared
        if bold {
            font = manager.convert(font, toHaveTrait: .boldFontMask)
        }
        if italic {
            font = manager.convert(font, toHaveTrait: .italicFontMask)
        }
        return font
    }

    public static func drawSelectionFrame(for rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        let monoStroke = NSColor(white: 0.14, alpha: 0.92).cgColor
        // Subtle white outer halo for visibility over dark PDF content
        ctx.setStrokeColor(NSColor(white: 1.0, alpha: 0.75).cgColor)
        ctx.setLineWidth(2.5)
        ctx.stroke(rect)

        ctx.setStrokeColor(monoStroke)
        ctx.setLineWidth(1.3)
        ctx.setLineDash(phase: 0, lengths: [4, 3])
        ctx.stroke(rect)
        ctx.setLineDash(phase: 0, lengths: [])

        let handles = handlePoints(for: rect)
        let handleSize: CGFloat = 7
        for pt in handles {
            let hRect = CGRect(x: pt.x - handleSize / 2, y: pt.y - handleSize / 2, width: handleSize, height: handleSize)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(hRect)
            ctx.setStrokeColor(monoStroke)
            ctx.setLineWidth(1.4)
            ctx.stroke(hRect)
        }
        ctx.restoreGState()
    }

    public static func handlePoints(for rect: CGRect) -> [CGPoint] {
        [
            CGPoint(x: rect.minX, y: rect.minY),
            CGPoint(x: rect.midX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.minY),
            CGPoint(x: rect.maxX, y: rect.midY),
            CGPoint(x: rect.maxX, y: rect.maxY),
            CGPoint(x: rect.midX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.maxY),
            CGPoint(x: rect.minX, y: rect.midY)
        ]
    }
}

/// Persists reusable drawn signatures in `~/Library/Application Support/PdfStudio/signatures.json`.
public enum SignatureStore {
    private static var storeURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = appSupport.appendingPathComponent("PdfStudio", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("signatures.json")
    }

    private static var legacyStoreURL: URL {
        let appSupport = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        return appSupport
            .appendingPathComponent("DocStudio", isDirectory: true)
            .appendingPathComponent("signatures.json")
    }

    public static func load() -> [SavedSignature] {
        if let data = try? Data(contentsOf: storeURL),
           let items = try? JSONDecoder().decode([SavedSignature].self, from: data) {
            return items
        }
        if let data = try? Data(contentsOf: legacyStoreURL),
           let items = try? JSONDecoder().decode([SavedSignature].self, from: data) {
            return items
        }
        return []
    }

    public static func save(_ signatures: [SavedSignature]) {
        if let data = try? JSONEncoder().encode(signatures) {
            try? data.write(to: storeURL, options: .atomic)
        }
    }
}
