import Foundation
import PDFKit
import AppKit
import zlib
import DocStudioCore

func assertCheck(_ condition: @autoclosure () -> Bool, _ message: String) {
    if !condition() {
        fputs("❌ FAILED: \(message)\n", stderr)
        exit(1)
    }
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
            text: "안녕하세요 DocStudio PDF 덮어쓰기 테스트",
            fontName: "AppleSDGothicNeo-Regular",
            fontSize: 16,
            isBold: true,
            strokeColor: .black,
            fillColor: .white
        ),
        OverlayElement(kind: .highlight, rect: CGRect(x: 50, y: 170, width: 200, height: 22), fillColor: .highlightYellow),
        OverlayElement(
            kind: .arrow,
            rect: CGRect(x: 50, y: 220, width: 160, height: 40),
            strokeColor: .red,
            lineWidth: 2.5,
            points: [CodablePoint(x: 50, y: 220), CodablePoint(x: 210, y: 260)]
        ),
        OverlayElement(
            kind: .freehand,
            rect: CGRect(x: 60, y: 300, width: 110, height: 45),
            strokeColor: .blue,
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
    assertCheck(extractedText.contains("DocStudio"), "Expected vector text in exported PDF, got: \(extractedText)")
    let thumb = PDFEngine.renderPageImage(item: reloadedPages[0], scale: 0.5)
    assertCheck(thumb.size.width > 100, "Thumbnail width should be > 100")
    print("✅ [2/4] PDF edit, rotation, overlay rendering & vector export passed")

    // 3. HWPX create, edit paragraphs + table cells, add/delete rows, find/replace, save round-trip, export to PDF
    let hwpx = try HWPXDocument(
        title: "계약서.hwpx",
        initialParagraphs: ["제1조 (목적)", "갑과 을은 상호 협력한다."],
        initialTables: [
            [
                ["구분", "담당자", "비고"],
                ["갑", "홍길동", "본사"]
            ]
        ]
    )
    assertCheck(hwpx.paragraphCount == 2 && hwpx.tableCount == 1, "Initial HWPX block counts mismatch")

    if case .paragraph(let p0) = hwpx.blocks[0] {
        hwpx.updateParagraphText(blockID: p0.id, newText: "제1조 (계약의 목적)")
    }
    if case .table(let tbl) = hwpx.blocks[2] {
        hwpx.updateTableCell(blockID: tbl.id, row: 1, col: 1, newText: "김철수\n팀장")
        hwpx.addTableRow(blockID: tbl.id)
        hwpx.updateTableCell(blockID: tbl.id, row: 2, col: 0, newText: "을")
        hwpx.updateTableCell(blockID: tbl.id, row: 2, col: 1, newText: "이영희")
        hwpx.addParagraph(afterBlockID: tbl.id, text: "갑의 서명란")
    }
    let replaced = hwpx.replaceAll(find: "갑", replace: "발주처")
    assertCheck(replaced >= 3, "Expected >= 3 replacements, got \(replaced)")

    let savedHWPX = tmpDir.appendingPathComponent("saved.hwpx")
    try hwpx.save(to: savedHWPX)

    let reopenedHWPX = try HWPXDocument(url: savedHWPX)
    assertCheck(reopenedHWPX.paragraphCount == 3, "Reopened paragraph count should be 3")
    assertCheck(reopenedHWPX.tableCount == 1, "Reopened table count should be 1")
    if case .table(let rtbl) = reopenedHWPX.blocks[2] {
        assertCheck(rtbl.rows.count == 3, "Expected 3 table rows")
        assertCheck(rtbl.rows[1][0].text == "발주처", "Expected '발주처', got \(rtbl.rows[1][0].text)")
        assertCheck(rtbl.rows[1][1].text == "김철수\n팀장", "Expected multi-line cell text")
        assertCheck(rtbl.rows[2][1].text == "이영희", "Expected '이영희'")
    } else {
        assertCheck(false, "Reopened block 2 should be a table")
    }

    let hwpxExportPDF = tmpDir.appendingPathComponent("hwpx_export.pdf")
    try DocumentExporter.exportHWPX(reopenedHWPX, to: hwpxExportPDF)
    let hwpxPDFDoc = PDFDocument(url: hwpxExportPDF)
    assertCheck((hwpxPDFDoc?.pageCount ?? 0) >= 1, "Exported HWPX PDF should have >= 1 page")
    assertCheck((hwpxPDFDoc?.page(at: 0)?.string ?? "").contains("발주처"), "Exported HWPX PDF should contain Korean text")
    print("✅ [3/4] HWPX create, DOM edit, table edit, find/replace, save round-trip & PDF export passed")

    // 4. Legacy HWP 5.0 OLE2 + zlib binary parser + HWP -> HWPX + HWP -> PDF
    let hwpData = buildSyntheticHWP5File(
        paragraphText: "구형 한글 테스트\t탭포함",
        tableRows: [["이름", "점수"], ["홍길동", "98"]]
    )
    let parsedHWP = try HWPBinaryParser.parse(data: hwpData, title: "legacy.hwp")
    assertCheck(parsedHWP.versionString == "5.1.0.0", "Expected HWP version 5.1.0.0")
    assertCheck(parsedHWP.plainText.contains("구형 한글 테스트\t탭포함"), "Parsed HWP text mismatch: \(parsedHWP.plainText)")
    let hasExpectedTable = parsedHWP.blocks.contains { block in
        if case .table(let rows) = block {
            return rows.count == 2 && rows[0] == ["이름", "점수"] && rows[1] == ["홍길동", "98"]
        }
        return false
    }
    assertCheck(hasExpectedTable, "Expected structured table in parsed HWP")

    let convertedHWPX = try parsedHWP.toHWPXDocument()
    let convertedURL = tmpDir.appendingPathComponent("converted.hwpx")
    try convertedHWPX.save(to: convertedURL)
    let reopenedConverted = try HWPXDocument(url: convertedURL)
    assertCheck(reopenedConverted.tableCount == 1, "Converted HWPX should preserve table")

    let hwpPDF = tmpDir.appendingPathComponent("hwp_export.pdf")
    try DocumentExporter.exportHWP(parsedHWP, to: hwpPDF)
    assertCheck((PDFDocument(url: hwpPDF)?.pageCount ?? 0) >= 1, "Exported HWP PDF should be valid")
    print("✅ [4/4] Legacy HWP 5.0 OLE2/zlib parser, HWP→HWPX conversion & PDF export passed")
}

func generateSamples(at dirPath: String) throws {
    let dir = URL(fileURLWithPath: dirPath, isDirectory: true)
    try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

    // 1. Sample HWPX
    let sampleHWPX = try HWPXDocument(
        title: "샘플_업무협약서.hwpx",
        initialParagraphs: [
            "DocStudio 샘플 한글(HWPX) 문서",
            "이 문서의 문단과 표 셀을 클릭해서 자유롭게 편집한 뒤, ⌘S로 저장하거나 PDF로 내보낼 수 있습니다."
        ],
        initialTables: [
            [
                ["구분", "담당자", "일정", "비고"],
                ["기획", "홍길동", "2026-12-10", "초안 작성"],
                ["개발", "김철수", "2026-12-15", "프로토타입 구현"],
                ["검수", "이영희", "2026-12-20", "최종 승인"]
            ]
        ]
    )
    let hwpxURL = dir.appendingPathComponent("샘플_업무협약서.hwpx")
    try sampleHWPX.save(to: hwpxURL)

    // 2. Sample PDF (exported cleanly from the HWPX so it has crisp Korean text & table ready for whiteout/overwrite/sign!)
    let pdfURL = dir.appendingPathComponent("샘플_문서.pdf")
    try DocumentExporter.exportHWPX(sampleHWPX, to: pdfURL)

    // 3. Sample legacy HWP 5.0
    let hwpData = buildSyntheticHWP5File(
        paragraphText: "구형 HWP 5.0 샘플 문서입니다.\tDocStudio에서 미리보기 후 HWPX로 변환해 편집할 수 있습니다.",
        tableRows: [
            ["항목", "상태", "담당"],
            ["구형 HWP 읽기", "지원", "DocStudio"],
            ["HWPX 변환 편집", "지원", "DocStudio"]
        ]
    )
    let hwpURL = dir.appendingPathComponent("샘플_구형한글.hwp")
    try hwpData.write(to: hwpURL)

    print("📁 Generated sample files in \(dir.path)")
}

// MARK: - Synthetic OLE2 + HWP 5.0 Helpers

func buildSyntheticHWP5File(paragraphText: String, tableRows: [[String]]) -> Data {
    var fileHeader = Data(count: 256)
    let sig = Array("HWP Document File".utf8)
    fileHeader.replaceSubrange(0..<sig.count, with: sig)
    writeUInt32LE(&fileHeader, offset: 32, value: 0x05010000)
    writeUInt32LE(&fileHeader, offset: 36, value: 0x00000001)

    var rawSection = Data()
    appendHWPRecord(&rawSection, tagID: 67, level: 0, payload: encodeHWPParaText(paragraphText))

    var tblPayload = Data(count: 18 + tableRows.count * 2)
    writeUInt16LE(&tblPayload, offset: 4, value: UInt16(tableRows.count))
    writeUInt16LE(&tblPayload, offset: 6, value: UInt16(tableRows.first?.count ?? 0))
    for (i, row) in tableRows.enumerated() {
        writeUInt16LE(&tblPayload, offset: 18 + i * 2, value: UInt16(row.count))
    }
    appendHWPRecord(&rawSection, tagID: 77, level: 1, payload: tblPayload)

    for row in tableRows {
        for cell in row {
            appendHWPRecord(&rawSection, tagID: 72, level: 1, payload: Data(count: 8))
            appendHWPRecord(&rawSection, tagID: 67, level: 2, payload: encodeHWPParaText(cell))
        }
    }

    let compressedSection = rawDeflate(rawSection)
    return buildMinimalOLE2(streams: [
        ("FileHeader", nil, fileHeader),
        ("Section0", "BodyText", compressedSection)
    ])
}

func encodeHWPParaText(_ text: String) -> Data {
    var out = Data()
    for unit in text.utf16 {
        if unit == 0x0009 {
            appendUInt16LE(&out, 9)
            out.append(Data(count: 14))
        } else {
            appendUInt16LE(&out, unit)
        }
    }
    appendUInt16LE(&out, 13)
    return out
}

func appendHWPRecord(_ data: inout Data, tagID: UInt16, level: UInt16, payload: Data) {
    let header: UInt32 = UInt32(tagID & 0x3FF)
        | (UInt32(level & 0x3FF) << 10)
        | (UInt32(min(payload.count, 0xFFE)) << 20)
    appendUInt32LE(&data, header)
    data.append(payload)
}

func rawDeflate(_ input: Data) -> Data {
    var stream = z_stream()
    deflateInit2_(&stream, Z_DEFAULT_COMPRESSION, Z_DEFLATED, -15, 8, Z_DEFAULT_STRATEGY, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
    defer { deflateEnd(&stream) }
    var out = Data(count: max(64, input.count * 2))
    let written: Int = input.withUnsafeBytes { inPtr in
        out.withUnsafeMutableBytes { outPtr in
            stream.next_in = UnsafeMutablePointer(mutating: inPtr.bindMemory(to: Bytef.self).baseAddress)
            stream.avail_in = uInt(input.count)
            stream.next_out = outPtr.bindMemory(to: Bytef.self).baseAddress
            stream.avail_out = uInt(outPtr.count)
            deflate(&stream, Z_FINISH)
            return Int(stream.total_out)
        }
    }
    return out.prefix(written)
}

func buildMinimalOLE2(streams: [(name: String, storage: String?, data: Data)]) -> Data {
    let sectorSize = 512
    var fat = [UInt32](repeating: 0xFFFFFFFF, count: sectorSize / 4)
    fat[0] = 0xFFFFFFFD
    fat[1] = 0xFFFFFFFE

    var nextSector: UInt32 = 2
    var sectorPayloads: [Data] = []
    var streamStarts: [UInt32] = []

    for item in streams {
        let start = nextSector
        streamStarts.append(start)
        let numSectors = max(1, (item.data.count + sectorSize - 1) / sectorSize)
        for s in 0..<numSectors {
            var block = Data(count: sectorSize)
            let lo = s * sectorSize
            let hi = min(item.data.count, lo + sectorSize)
            if lo < hi {
                block.replaceSubrange(0..<(hi - lo), with: item.data.subdata(in: lo..<hi))
            }
            sectorPayloads.append(block)
            let cur = nextSector
            nextSector += 1
            fat[Int(cur)] = (s == numSectors - 1) ? 0xFFFFFFFE : nextSector
        }
    }

    var dirSector = Data(count: sectorSize)
    writeDirEntry(&dirSector, index: 0, name: "Root Entry", type: 5, left: 0xFFFFFFFF, right: 0xFFFFFFFF, child: 1, start: 0xFFFFFFFE, size: 0)
    writeDirEntry(&dirSector, index: 1, name: "FileHeader", type: 2, left: 0xFFFFFFFF, right: 2, child: 0xFFFFFFFF, start: streamStarts[0], size: UInt32(streams[0].data.count))
    writeDirEntry(&dirSector, index: 2, name: "BodyText", type: 1, left: 0xFFFFFFFF, right: 0xFFFFFFFF, child: 3, start: 0, size: 0)
    writeDirEntry(&dirSector, index: 3, name: "Section0", type: 2, left: 0xFFFFFFFF, right: 0xFFFFFFFF, child: 0xFFFFFFFF, start: streamStarts[1], size: UInt32(streams[1].data.count))

    var header = Data(count: sectorSize)
    let magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    header.replaceSubrange(0..<8, with: magic)
    writeUInt16LE(&header, offset: 24, value: 0x003E)
    writeUInt16LE(&header, offset: 26, value: 0x0003)
    writeUInt16LE(&header, offset: 28, value: 0xFFFE)
    writeUInt16LE(&header, offset: 30, value: 9)
    writeUInt16LE(&header, offset: 32, value: 6)
    writeUInt32LE(&header, offset: 44, value: 1)
    writeUInt32LE(&header, offset: 48, value: 1)
    writeUInt32LE(&header, offset: 56, value: 0)
    writeUInt32LE(&header, offset: 60, value: 0xFFFFFFFE)
    writeUInt32LE(&header, offset: 68, value: 0xFFFFFFFE)
    writeUInt32LE(&header, offset: 76, value: 0)
    for i in 1..<109 { writeUInt32LE(&header, offset: 76 + i * 4, value: 0xFFFFFFFF) }

    var fatSector = Data(count: sectorSize)
    for i in 0..<fat.count { writeUInt32LE(&fatSector, offset: i * 4, value: fat[i]) }

    var file = Data()
    file.append(header)
    file.append(fatSector)
    file.append(dirSector)
    for s in sectorPayloads { file.append(s) }
    return file
}

func writeDirEntry(_ buf: inout Data, index: Int, name: String, type: UInt8, left: UInt32, right: UInt32, child: UInt32, start: UInt32, size: UInt32) {
    let base = index * 128
    let units = Array(name.utf16)
    for (i, u) in units.enumerated() { writeUInt16LE(&buf, offset: base + i * 2, value: u) }
    writeUInt16LE(&buf, offset: base + 64, value: UInt16((units.count + 1) * 2))
    buf[base + 66] = type
    buf[base + 67] = 1
    writeUInt32LE(&buf, offset: base + 68, value: left)
    writeUInt32LE(&buf, offset: base + 72, value: right)
    writeUInt32LE(&buf, offset: base + 76, value: child)
    writeUInt32LE(&buf, offset: base + 116, value: start)
    writeUInt32LE(&buf, offset: base + 120, value: size)
}

func writeUInt16LE(_ data: inout Data, offset: Int, value: UInt16) {
    data[offset] = UInt8(value & 0xFF)
    data[offset + 1] = UInt8((value >> 8) & 0xFF)
}

func writeUInt32LE(_ data: inout Data, offset: Int, value: UInt32) {
    data[offset] = UInt8(value & 0xFF)
    data[offset + 1] = UInt8((value >> 8) & 0xFF)
    data[offset + 2] = UInt8((value >> 16) & 0xFF)
    data[offset + 3] = UInt8((value >> 24) & 0xFF)
}

func appendUInt16LE(_ data: inout Data, _ value: UInt16) {
    data.append(UInt8(value & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
}

func appendUInt32LE(_ data: inout Data, _ value: UInt32) {
    data.append(UInt8(value & 0xFF))
    data.append(UInt8((value >> 8) & 0xFF))
    data.append(UInt8((value >> 16) & 0xFF))
    data.append(UInt8((value >> 24) & 0xFF))
}

do {
    try runAllTests()
    if let idx = CommandLine.arguments.firstIndex(of: "--generate-samples"),
       idx + 1 < CommandLine.arguments.count {
        try generateSamples(at: CommandLine.arguments[idx + 1])
    }
    print("🎉 ALL DOCSTUDIO CORE TESTS PASSED!")
} catch {
    fputs("❌ ERROR: \(error)\n", stderr)
    exit(1)
}
