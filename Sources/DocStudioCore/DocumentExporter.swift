import Foundation
import AppKit
import CoreGraphics

/// Exports HWPX / HWP documents to crisp multi-page A4 vector PDF files using CoreGraphics + AppKit text layout.
public enum DocumentExporter {
    public static func exportHWPX(_ doc: HWPXDocument, to url: URL) throws {
        let converted: [ExportBlock] = doc.blocks.map { block in
            switch block {
            case .paragraph(let p):
                return .paragraph(text: p.text, fontSize: p.style.fontSizePt, isBold: p.style.isBold, imageData: p.imageData)
            case .table(let t):
                return .table(rows: t.rows.map { row in row.map { $0.text } })
            }
        }
        try exportBlocks(converted, to: url)
    }

    public static func exportHWP(_ doc: HWPDocument, to url: URL) throws {
        let converted: [ExportBlock] = doc.blocks.map { block in
            switch block {
            case .paragraph(let text):
                return .paragraph(text: text, fontSize: 11, isBold: false, imageData: nil)
            case .table(let rows):
                return .table(rows: rows)
            }
        }
        try exportBlocks(converted, to: url)
    }

    private enum ExportBlock {
        case paragraph(text: String, fontSize: CGFloat, isBold: Bool, imageData: Data?)
        case table(rows: [[String]])
    }

    private static func exportBlocks(_ blocks: [ExportBlock], to url: URL) throws {
        let pageSize = PDFEngine.a4Size
        let marginX: CGFloat = 54
        let marginTop: CGFloat = 56
        let marginBottom: CGFloat = 56
        let contentWidth = pageSize.width - marginX * 2
        let maxY = pageSize.height - marginBottom

        var mediaBox = CGRect(origin: .zero, size: pageSize)
        guard let ctx = CGContext(url as CFURL, mediaBox: &mediaBox, nil) else {
            throw DocStudioError.saveFailed("PDF 파일을 생성할 수 없습니다.")
        }

        var cursorY: CGFloat = marginTop
        var pageStarted = false

        func beginNewPage() {
            if pageStarted {
                ctx.restoreGState()
                ctx.endPage()
            }
            ctx.beginPage(mediaBox: &mediaBox)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(mediaBox)
            // Flip to top-left coordinate system
            ctx.saveGState()
            ctx.translateBy(x: 0, y: pageSize.height)
            ctx.scaleBy(x: 1, y: -1)
            cursorY = marginTop
            pageStarted = true
        }

        func ensureSpace(_ height: CGFloat) {
            if !pageStarted {
                beginNewPage()
            } else if cursorY + height > maxY && cursorY > marginTop + 1 {
                beginNewPage()
            }
        }

        beginNewPage()

        let prevNSContext = NSGraphicsContext.current

        for block in blocks {
            switch block {
            case .paragraph(let text, let fontSize, let isBold, let imageData):
                let font = PDFEngine.resolveFont(
                    name: isBold ? "AppleSDGothicNeo-Bold" : "AppleSDGothicNeo-Regular",
                    size: max(9, min(32, fontSize)),
                    bold: isBold,
                    italic: false
                )
                let paraStyle = NSMutableParagraphStyle()
                paraStyle.lineSpacing = 4
                paraStyle.lineBreakMode = .byWordWrapping
                let attrs: [NSAttributedString.Key: Any] = [
                    .font: font,
                    .foregroundColor: NSColor(white: 0.1, alpha: 1.0),
                    .paragraphStyle: paraStyle
                ]

                if let imgData = imageData, let img = NSImage(data: imgData) {
                    let aspect = img.size.height > 0 ? (img.size.width / img.size.height) : 1.0
                    let drawW = min(contentWidth, max(80, img.size.width))
                    let drawH = min(360, drawW / max(0.1, aspect))
                    ensureSpace(drawH + 10)
                    NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                    img.draw(
                        in: CGRect(x: marginX, y: cursorY, width: drawW, height: drawH),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0,
                        respectFlipped: true,
                        hints: nil
                    )
                    cursorY += drawH + 10
                }

                if text.isEmpty {
                    cursorY += fontSize * 0.9
                    if cursorY > maxY { beginNewPage() }
                    continue
                }

                let nsText = text as NSString
                let bounds = nsText.boundingRect(
                    with: CGSize(width: contentWidth, height: .greatestFiniteMagnitude),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs
                )
                let blockHeight = ceil(bounds.height) + 4
                ensureSpace(blockHeight)

                NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                nsText.draw(
                    with: CGRect(x: marginX, y: cursorY, width: contentWidth, height: blockHeight),
                    options: [.usesLineFragmentOrigin, .usesFontLeading],
                    attributes: attrs
                )
                cursorY += blockHeight + 6

            case .table(let rows):
                guard !rows.isEmpty else { continue }
                let colCount = max(1, rows.map { $0.count }.max() ?? 1)
                let colWidth = contentWidth / CGFloat(colCount)
                let cellPadX: CGFloat = 6
                let cellPadY: CGFloat = 5
                let cellFont = PDFEngine.resolveFont(name: "AppleSDGothicNeo-Regular", size: 10, bold: false, italic: false)
                let headerFont = PDFEngine.resolveFont(name: "AppleSDGothicNeo-Bold", size: 10, bold: true, italic: false)
                let cellPara = NSMutableParagraphStyle()
                cellPara.lineSpacing = 2.5
                cellPara.lineBreakMode = .byWordWrapping

                cursorY += 4
                for (rIdx, row) in rows.enumerated() {
                    let isHeader = (rIdx == 0)
                    let attrs: [NSAttributedString.Key: Any] = [
                        .font: isHeader ? headerFont : cellFont,
                        .foregroundColor: NSColor(white: 0.1, alpha: 1.0),
                        .paragraphStyle: cellPara
                    ]

                    var rowHeight: CGFloat = 24
                    for cIdx in 0..<colCount {
                        let cellStr = (cIdx < row.count ? row[cIdx] : "") as NSString
                        let rect = cellStr.boundingRect(
                            with: CGSize(width: max(20, colWidth - cellPadX * 2), height: .greatestFiniteMagnitude),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: attrs
                        )
                        rowHeight = max(rowHeight, ceil(rect.height) + cellPadY * 2)
                    }

                    ensureSpace(rowHeight)

                    for cIdx in 0..<colCount {
                        let cellRect = CGRect(
                            x: marginX + CGFloat(cIdx) * colWidth,
                            y: cursorY,
                            width: colWidth,
                            height: rowHeight
                        )
                        if isHeader {
                            ctx.setFillColor(NSColor(srgbRed: 0.94, green: 0.95, blue: 0.97, alpha: 1.0).cgColor)
                            ctx.fill(cellRect)
                        }
                        ctx.setStrokeColor(NSColor(white: 0.65, alpha: 1.0).cgColor)
                        ctx.setLineWidth(0.7)
                        ctx.stroke(cellRect)

                        let cellStr = (cIdx < row.count ? row[cIdx] : "") as NSString
                        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: true)
                        cellStr.draw(
                            with: cellRect.insetBy(dx: cellPadX, dy: cellPadY),
                            options: [.usesLineFragmentOrigin, .usesFontLeading],
                            attributes: attrs
                        )
                    }
                    cursorY += rowHeight
                }
                cursorY += 10
            }
        }

        NSGraphicsContext.current = prevNSContext
        if pageStarted {
            ctx.restoreGState()
            ctx.endPage()
        }
        ctx.closePDF()
    }
}
