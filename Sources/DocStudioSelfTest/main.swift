import Foundation
import PDFKit
import AppKit
import CoreGraphics
import DocStudioCore

func assertCheck(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("❌ FAILED: \(message)\n", stderr)
        exit(1)
    }
}

func makeSyntheticPNG(width: Int = 240, height: Int = 160) -> Data {
    let rep = NSBitmapImageRep(
        bitmapDataPlanes: nil,
        pixelsWide: width,
        pixelsHigh: height,
        bitsPerSample: 8,
        samplesPerPixel: 4,
        hasAlpha: true,
        isPlanar: false,
        colorSpaceName: .deviceRGB,
        bytesPerRow: 0,
        bitsPerPixel: 0
    )!
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.92, alpha: 1.0).setFill()
    NSRect(x: 0, y: 0, width: width, height: height).fill()
    NSColor(white: 0.15, alpha: 1.0).setStroke()
    let path = NSBezierPath(rect: NSRect(x: 12, y: 12, width: width - 24, height: height - 24))
    path.lineWidth = 3
    path.stroke()
    NSGraphicsContext.restoreGraphicsState()
    return rep.representation(using: .png, properties: [:])!
}

func runAllTests() throws {
    let tmpDir = FileManager.default.temporaryDirectory
        .appendingPathComponent("DocStudioSelfTest-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: tmpDir, withIntermediateDirectories: true)
    defer { try? FileManager.default.removeItem(at: tmpDir) }

    // 1. Page range parser
    let parsedRange = try PDFEngine.parsePageRange("1-3, 5", totalPages: 6)
    assertCheck(parsedRange == [0, 1, 2, 4], "Page range parsing mismatch: \(parsedRange)")
    var threwInvalid = false
    do { _ = try PDFEngine.parsePageRange("0-2", totalPages: 5) } catch { threwInvalid = true }
    assertCheck(threwInvalid, "Invalid page range should throw")
    print("✅ [1/4] PDF page range parsing passed")

    // 2. PDF editing: whiteout, Korean overwrite text, highlight, arrow, freehand, rotation, export
    var page1 = PDFPageItem(page: PDFEngine.createBlankPage())
    let page2 = PDFPageItem(page: PDFEngine.createBlankPage())
    page2.page.rotation = 90

    page1.overlays = [
        OverlayElement(kind: .whiteout, rect: CGRect(x: 50, y: 60, width: 220, height: 34), fillColor: .white),
        OverlayElement(
            kind: .text,
            rect: CGRect(x: 50, y: 110, width: 380, height: 42),
            text: "안녕하세요 PdfStudio PDF 덮어쓰기 테스트",
            fontName: "AppleSDGothicNeo-Regular",
            fontSize: 16,
            isBold: true,
            strokeColor: .black,
            fillColor: .white
        ),
        OverlayElement(kind: .highlight, rect: CGRect(x: 50, y: 170, width: 200, height: 22), fillColor: .highlightGray),
        OverlayElement(
            kind: .arrow,
            rect: CGRect(x: 50, y: 220, width: 160, height: 40),
            strokeColor: .charcoal,
            lineWidth: 2.5,
            points: [CodablePoint(x: 50, y: 220), CodablePoint(x: 210, y: 260)]
        ),
        OverlayElement(
            kind: .freehand,
            rect: CGRect(x: 60, y: 300, width: 110, height: 45),
            strokeColor: .black,
            lineWidth: 2.0,
            points: [CodablePoint(x: 60, y: 300), CodablePoint(x: 115, y: 340), CodablePoint(x: 170, y: 310)]
        )
    ]

    let editedPDF = tmpDir.appendingPathComponent("edited.pdf")
    try PDFEngine.exportPDF(pages: [page1, page2], to: editedPDF)
    let reloadedPages = try PDFEngine.loadPages(from: editedPDF)
    assertCheck(reloadedPages.count == 2, "Expected 2 pages, got \(reloadedPages.count)")
    assertCheck(reloadedPages[1].displaySize.width > reloadedPages[1].displaySize.height, "Page 2 should be landscape after 90 deg rotation")

    let pdfDoc = PDFDocument(url: editedPDF)
    let extractedText = pdfDoc?.page(at: 0)?.string ?? ""
    assertCheck(extractedText.contains("PdfStudio"), "Expected vector text in exported PDF, got: \(extractedText)")
    let thumb = PDFEngine.renderPageImage(item: reloadedPages[0], scale: 0.5)
    assertCheck(thumb.size.width > 100, "Thumbnail width should be > 100")
    print("✅ [2/4] PDF edit, rotation, overlay rendering & vector export passed")

    // 3. Image -> PDF page creation & PNG export
    let pngData = makeSyntheticPNG(width: 300, height: 180)
    let imgPage = try PDFEngine.createPage(fromImageData: pngData)
    let imgItem = PDFPageItem(page: imgPage)
    assertCheck(imgItem.displaySize.width > imgItem.displaySize.height, "Landscape image should create landscape A4 PDF page")

    let exportedPNG = tmpDir.appendingPathComponent("page_export.png")
    try PDFEngine.exportPageAsPNG(item: reloadedPages[0], scale: 2.0, to: exportedPNG)
    let pngOut = try Data(contentsOf: exportedPNG)
    assertCheck(pngOut.count > 1000, "Exported PNG should be non-empty")
    print("✅ [3/4] Image-to-PDF page creation & PNG export passed")

    // 4. PDF text search (across PDF text + overlays)
    var searchablePages = reloadedPages
    searchablePages[1].overlays.append(
        OverlayElement(kind: .text, rect: CGRect(x: 40, y: 40, width: 200, height: 30), text: "무채색 테마 검색")
    )
    let match1 = PDFEngine.searchPages(searchablePages, query: "PdfStudio")
    assertCheck(match1 == [0], "Expected search match on page 0, got \(match1)")
    let match2 = PDFEngine.searchPages(searchablePages, query: "무채색")
    assertCheck(match2 == [1], "Expected search match on page 1 overlay, got \(match2)")
    let noMatch = PDFEngine.searchPages(searchablePages, query: "존재하지않는문자열")
    assertCheck(noMatch.isEmpty, "Expected empty matches for nonexistent query")
    print("✅ [4/4] PDF text search across pages & overlays passed")
}

func generateSamples(at dirPath: String) throws {
    let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    var page1 = PDFPageItem(page: PDFEngine.createBlankPage())
    page1.overlays = [
        OverlayElement(
            kind: .text,
            rect: CGRect(x: 54, y: 56, width: 487, height: 40),
            text: "PdfStudio 샘플 PDF 문서",
            fontName: "AppleSDGothicNeo-Regular",
            fontSize: 22,
            isBold: true,
            strokeColor: .black
        ),
        OverlayElement(
            kind: .text,
            rect: CGRect(x: 54, y: 108, width: 487, height: 60),
            text: "이 샘플 PDF 문서에서 화이트아웃 가리기, 텍스트 덮어쓰기, 형광펜, 도형, 자유 필기, 서명 삽입, 페이지 회전·병합·분할 및 텍스트 검색 기능을 테스트해 볼 수 있습니다.",
            fontName: "AppleSDGothicNeo-Regular",
            fontSize: 12,
            strokeColor: .charcoal
        ),
        OverlayElement(
            kind: .rectangle,
            rect: CGRect(x: 54, y: 188, width: 487, height: 150),
            strokeColor: .midGray,
            fillColor: .lightGray,
            lineWidth: 1.0
        ),
        OverlayElement(
            kind: .text,
            rect: CGRect(x: 72, y: 206, width: 450, height: 120),
            text: "편집 테스트 영역\n• 단축키 V: 선택 / T: 텍스트 / W: 화이트아웃 / O: 덮어쓰기\n• 단축키 H: 형광펜 / P: 펜 / R: 사각형 / S: 서명\n• 단축키 ⌘F: 문서 내 텍스트 검색 / ⌘S: 저장 / ⇧⌘E: PNG 내보내기",
            fontName: "AppleSDGothicNeo-Regular",
            fontSize: 12,
            strokeColor: .black
        )
    ]

    let pdfURL = dir.appendingPathComponent("샘플_문서.pdf")
    try PDFEngine.exportPDF(pages: [page1], to: pdfURL)
    print("📁 Generated sample PDF in \(dir.path)")
}

do {
    try runAllTests()
    if let idx = CommandLine.arguments.firstIndex(of: "--generate-samples"),
       idx + 1 < CommandLine.arguments.count {
        try generateSamples(at: CommandLine.arguments[idx + 1])
    }
    print("🎉 ALL DOCSTUDIO PDF TESTS PASSED!")
} catch {
    fputs("❌ ERROR: \(error)\n", stderr)
    exit(1)
}
