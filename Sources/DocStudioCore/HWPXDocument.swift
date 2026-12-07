import Foundation
import AppKit

public struct HWPXCharStyle: Equatable {
    public var fontSizePt: CGFloat
    public var isBold: Bool

    public init(fontSizePt: CGFloat = 11.0, isBold: Bool = false) {
        self.fontSizePt = fontSizePt
        self.isBold = isBold
    }
}

public struct HWPXTableCell: Identifiable, Equatable {
    public let id: UUID
    public var text: String
    public var colSpan: Int
    public var rowSpan: Int
    internal var cellElement: XMLElement?

    public init(
        id: UUID = UUID(),
        text: String,
        colSpan: Int = 1,
        rowSpan: Int = 1,
        cellElement: XMLElement? = nil
    ) {
        self.id = id
        self.text = text
        self.colSpan = max(1, colSpan)
        self.rowSpan = max(1, rowSpan)
        self.cellElement = cellElement
    }

    public static func == (lhs: HWPXTableCell, rhs: HWPXTableCell) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text && lhs.colSpan == rhs.colSpan && lhs.rowSpan == rhs.rowSpan
    }
}

public struct HWPXTableBlock: Identifiable, Equatable {
    public let id: UUID
    public var rows: [[HWPXTableCell]]
    public var sectionIndex: Int
    internal var tableElement: XMLElement?
    internal var hostParagraphElement: XMLElement?

    public init(
        id: UUID = UUID(),
        rows: [[HWPXTableCell]],
        sectionIndex: Int = 0,
        tableElement: XMLElement? = nil,
        hostParagraphElement: XMLElement? = nil
    ) {
        self.id = id
        self.rows = rows
        self.sectionIndex = sectionIndex
        self.tableElement = tableElement
        self.hostParagraphElement = hostParagraphElement
    }

    public static func == (lhs: HWPXTableBlock, rhs: HWPXTableBlock) -> Bool {
        lhs.id == rhs.id && lhs.rows == rhs.rows && lhs.sectionIndex == rhs.sectionIndex
    }
}

public struct HWPXParagraphBlock: Identifiable, Equatable {
    public let id: UUID
    public var text: String
    public var style: HWPXCharStyle
    public var sectionIndex: Int
    public var imageData: Data?
    internal var paragraphElement: XMLElement?

    public init(
        id: UUID = UUID(),
        text: String,
        style: HWPXCharStyle = HWPXCharStyle(),
        sectionIndex: Int = 0,
        imageData: Data? = nil,
        paragraphElement: XMLElement? = nil
    ) {
        self.id = id
        self.text = text
        self.style = style
        self.sectionIndex = sectionIndex
        self.imageData = imageData
        self.paragraphElement = paragraphElement
    }

    public static func == (lhs: HWPXParagraphBlock, rhs: HWPXParagraphBlock) -> Bool {
        lhs.id == rhs.id && lhs.text == rhs.text && lhs.style == rhs.style && lhs.sectionIndex == rhs.sectionIndex
    }
}

public enum HWPXBlock: Identifiable, Equatable {
    case paragraph(HWPXParagraphBlock)
    case table(HWPXTableBlock)

    public var id: UUID {
        switch self {
        case .paragraph(let p): return p.id
        case .table(let t): return t.id
        }
    }

    public var sectionIndex: Int {
        switch self {
        case .paragraph(let p): return p.sectionIndex
        case .table(let t): return t.sectionIndex
        }
    }
}

/// Lossless HWPX (KS X 6101 / OWPML) reader, DOM editor, creator, and writer.
public final class HWPXDocument {
    public var sourceURL: URL?
    public var blocks: [HWPXBlock] = []
    public var title: String = "제목 없는 문서.hwpx"

    private let workingDir: URL
    private var sectionFiles: [URL] = []
    private var sectionDocs: [XMLDocument] = []
    private var charStyles: [String: HWPXCharStyle] = [:]
    private var binaryItems: [String: URL] = [:]
    private var nextParagraphID: Int = 10000

    public init(url: URL) throws {
        self.sourceURL = url
        self.title = url.lastPathComponent
        self.workingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocStudioHWPX-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: workingDir, withIntermediateDirectories: true)

        try Self.runProcess("/usr/bin/unzip", args: ["-qq", "-o", url.path, "-d", workingDir.path])
        try loadFromWorkingDir()
    }

    /// Create a brand-new valid `.hwpx` document from scratch (or from converted blocks).
    public init(
        title: String = "새 문서.hwpx",
        initialParagraphs: [String] = ["새 한글(HWPX) 문서입니다.", "여기에 내용을 자유롭게 입력하세요."],
        initialTables: [[[String]]] = []
    ) throws {
        self.sourceURL = nil
        self.title = title
        self.workingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocStudioHWPX-\(UUID().uuidString)", isDirectory: true)
        try Self.createSkeletonPackage(at: workingDir, paragraphs: initialParagraphs, tables: initialTables)
        try loadFromWorkingDir()
    }

    /// Create a new `.hwpx` document preserving interleaved paragraph + table order (used for HWP -> HWPX conversion).
    public init(title: String, orderedBlocks: [HWPConvertedBlock]) throws {
        self.sourceURL = nil
        self.title = title
        self.workingDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocStudioHWPX-\(UUID().uuidString)", isDirectory: true)
        try Self.createSkeletonPackageFromBlocks(at: workingDir, blocks: orderedBlocks)
        try loadFromWorkingDir()
    }

    deinit {
        try? FileManager.default.removeItem(at: workingDir)
    }

    // MARK: - Parsing

    private func loadFromWorkingDir() throws {
        let contentsDir = workingDir.appendingPathComponent("Contents", isDirectory: true)
        guard FileManager.default.fileExists(atPath: contentsDir.path) else {
            throw DocStudioError.invalidFormat("HWPX 패키지 내부에 Contents 폴더가 없습니다.")
        }

        parseHeaderStyles(contentsDir: contentsDir)
        parseBinaryManifest(contentsDir: contentsDir)

        let files = try FileManager.default.contentsOfDirectory(at: contentsDir, includingPropertiesForKeys: nil)
        let sections = files.filter { url in
            let name = url.lastPathComponent.lowercased()
            return name.hasPrefix("section") && name.hasSuffix(".xml")
        }.sorted { lhs, rhs in
            Self.sectionNumber(lhs.lastPathComponent) < Self.sectionNumber(rhs.lastPathComponent)
        }

        guard !sections.isEmpty else {
            throw DocStudioError.invalidFormat("HWPX 문서에서 본문(section*.xml)을 찾을 수 없습니다.")
        }

        self.sectionFiles = sections
        self.sectionDocs = []
        self.blocks = []

        for (secIdx, secURL) in sections.enumerated() {
            let xmlDoc = try XMLDocument(contentsOf: secURL, options: [.nodePreserveAll])
            sectionDocs.append(xmlDoc)
            if let root = xmlDoc.rootElement() {
                parseSectionRoot(root, sectionIndex: secIdx)
            }
        }
    }

    private func parseHeaderStyles(contentsDir: URL) {
        let headerURL = contentsDir.appendingPathComponent("header.xml")
        guard let doc = try? XMLDocument(contentsOf: headerURL, options: []),
              let root = doc.rootElement() else { return }

        var stack: [XMLElement] = [root]
        while let el = stack.popLast() {
            if el.localName == "charPr", let id = el.attribute(forName: "id")?.stringValue {
                let heightRaw = Double(el.attribute(forName: "height")?.stringValue ?? "1000") ?? 1000
                // HWPX height is in 1/100 pt (e.g. 1000 = 10pt)
                let pt = max(8, min(48, CGFloat(heightRaw / 100.0)))
                let hasBoldChild = (el.elements(forLocalName: "bold", uri: nil)).isEmpty == false
                    || (el.children ?? []).contains { ($0 as? XMLElement)?.localName == "bold" }
                charStyles[id] = HWPXCharStyle(fontSizePt: pt, isBold: hasBoldChild)
            }
            if let children = el.children {
                for child in children {
                    if let childEl = child as? XMLElement {
                        stack.append(childEl)
                    }
                }
            }
        }
    }

    private func parseBinaryManifest(contentsDir: URL) {
        let hpfURL = contentsDir.appendingPathComponent("content.hpf")
        if let doc = try? XMLDocument(contentsOf: hpfURL, options: []),
           let root = doc.rootElement() {
            var stack: [XMLElement] = [root]
            while let el = stack.popLast() {
                if el.localName == "item",
                   let id = el.attribute(forName: "id")?.stringValue,
                   let href = el.attribute(forName: "href")?.stringValue {
                    let target = workingDir.appendingPathComponent(href)
                    if FileManager.default.fileExists(atPath: target.path) {
                        binaryItems[id] = target
                    }
                }
                for child in (el.children ?? []) {
                    if let childEl = child as? XMLElement {
                        stack.append(childEl)
                    }
                }
            }
        }
    }

    private func parseSectionRoot(_ root: XMLElement, sectionIndex: Int) {
        for child in (root.children ?? []) {
            guard let pEl = child as? XMLElement, pEl.localName == "p" else { continue }

            let tables = directTables(inParagraph: pEl)
            let directText = extractDirectParagraphText(from: pEl)
            let style = detectParagraphStyle(from: pEl)
            let imageData = extractEmbeddedImage(from: pEl)

            if tables.isEmpty {
                blocks.append(.paragraph(HWPXParagraphBlock(
                    text: directText,
                    style: style,
                    sectionIndex: sectionIndex,
                    imageData: imageData,
                    paragraphElement: pEl
                )))
            } else {
                // If paragraph had text before/around the table, show it as an editable paragraph too
                if !directText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || imageData != nil {
                    blocks.append(.paragraph(HWPXParagraphBlock(
                        text: directText,
                        style: style,
                        sectionIndex: sectionIndex,
                        imageData: imageData,
                        paragraphElement: pEl
                    )))
                }
                for tblEl in tables {
                    let rows = parseTableElement(tblEl)
                    if !rows.isEmpty {
                        blocks.append(.table(HWPXTableBlock(
                            rows: rows,
                            sectionIndex: sectionIndex,
                            tableElement: tblEl,
                            hostParagraphElement: pEl
                        )))
                    }
                }
            }
        }
    }

    private func directTables(inParagraph pEl: XMLElement) -> [XMLElement] {
        var found: [XMLElement] = []
        for child in (pEl.children ?? []) {
            guard let runEl = child as? XMLElement, runEl.localName == "run" else { continue }
            for rChild in (runEl.children ?? []) {
                if let el = rChild as? XMLElement, el.localName == "tbl" {
                    found.append(el)
                }
            }
        }
        return found
    }

    private func extractDirectParagraphText(from pEl: XMLElement) -> String {
        var parts: [String] = []
        for child in (pEl.children ?? []) {
            guard let runEl = child as? XMLElement, runEl.localName == "run" else { continue }
            for rChild in (runEl.children ?? []) {
                guard let el = rChild as? XMLElement else { continue }
                if el.localName == "t" {
                    parts.append(extractTextFromTElement(el))
                }
            }
        }
        return parts.joined()
    }

    private func extractTextFromTElement(_ tEl: XMLElement) -> String {
        guard let children = tEl.children, !children.isEmpty else {
            return tEl.stringValue ?? ""
        }
        var out = ""
        for node in children {
            if node.kind == .text {
                out += node.stringValue ?? ""
            } else if let el = node as? XMLElement {
                switch el.localName {
                case "tab": out += "\t"
                case "lineBreak": out += "\n"
                case "nbsp", "fwSpace": out += " "
                case "hyphen": out += "-"
                default: out += el.stringValue ?? ""
                }
            }
        }
        return out
    }

    private func detectParagraphStyle(from pEl: XMLElement) -> HWPXCharStyle {
        for child in (pEl.children ?? []) {
            if let runEl = child as? XMLElement, runEl.localName == "run",
               let ref = runEl.attribute(forName: "charPrIDRef")?.stringValue,
               let st = charStyles[ref] {
                return st
            }
        }
        return HWPXCharStyle()
    }

    private func extractEmbeddedImage(from pEl: XMLElement) -> Data? {
        var stack: [XMLElement] = [pEl]
        while let el = stack.popLast() {
            if el.localName == "tbl" { continue }
            if el.localName == "img",
               let ref = el.attribute(forName: "binaryItemIDRef")?.stringValue,
               let url = binaryItems[ref],
               let data = try? Data(contentsOf: url) {
                return data
            }
            for child in (el.children ?? []) {
                if let childEl = child as? XMLElement {
                    stack.append(childEl)
                }
            }
        }
        return nil
    }

    private func parseTableElement(_ tblEl: XMLElement) -> [[HWPXTableCell]] {
        var rows: [[HWPXTableCell]] = []
        for child in (tblEl.children ?? []) {
            guard let trEl = child as? XMLElement, trEl.localName == "tr" else { continue }
            var cells: [HWPXTableCell] = []
            for trChild in (trEl.children ?? []) {
                guard let tcEl = trChild as? XMLElement, tcEl.localName == "tc" else { continue }
                var colSpan = 1
                var rowSpan = 1
                var cellParagraphTexts: [String] = []

                for tcChild in (tcEl.children ?? []) {
                    guard let el = tcChild as? XMLElement else { continue }
                    if el.localName == "cellSpan" {
                        colSpan = Int(el.attribute(forName: "colSpan")?.stringValue ?? "1") ?? 1
                        rowSpan = Int(el.attribute(forName: "rowSpan")?.stringValue ?? "1") ?? 1
                    } else if el.localName == "subList" {
                        for subChild in (el.children ?? []) {
                            if let pEl = subChild as? XMLElement, pEl.localName == "p" {
                                cellParagraphTexts.append(extractDirectParagraphText(from: pEl))
                            }
                        }
                    }
                }
                let joined = cellParagraphTexts.joined(separator: "\n")
                cells.append(HWPXTableCell(
                    text: joined,
                    colSpan: colSpan,
                    rowSpan: rowSpan,
                    cellElement: tcEl
                ))
            }
            if !cells.isEmpty {
                rows.append(cells)
            }
        }
        return rows
    }

    // MARK: - Editing (Live DOM Mutation)

    public func updateParagraphText(blockID: UUID, newText: String) {
        guard let idx = blocks.firstIndex(where: { $0.id == blockID }),
              case .paragraph(var pBlock) = blocks[idx] else { return }
        pBlock.text = newText
        if let pEl = pBlock.paragraphElement {
            Self.writeText(newText, intoParagraphElement: pEl)
        }
        blocks[idx] = .paragraph(pBlock)
    }

    public func updateTableCell(blockID: UUID, row: Int, col: Int, newText: String) {
        guard let idx = blocks.firstIndex(where: { $0.id == blockID }),
              case .table(var tBlock) = blocks[idx],
              row >= 0, row < tBlock.rows.count,
              col >= 0, col < tBlock.rows[row].count else { return }

        tBlock.rows[row][col].text = newText
        if let tcEl = tBlock.rows[row][col].cellElement {
            Self.writeText(newText, intoCellElement: tcEl, idGen: &nextParagraphID)
        }
        blocks[idx] = .table(tBlock)
    }

    @discardableResult
    public func addParagraph(afterBlockID: UUID? = nil, text: String = "") -> UUID {
        let targetSecIdx: Int
        let insertBlockIdx: Int
        let anchorElement: XMLElement?

        if let afterID = afterBlockID, let idx = blocks.firstIndex(where: { $0.id == afterID }) {
            targetSecIdx = blocks[idx].sectionIndex
            insertBlockIdx = idx + 1
            switch blocks[idx] {
            case .paragraph(let p): anchorElement = p.paragraphElement
            case .table(let t): anchorElement = t.hostParagraphElement
            }
        } else {
            targetSecIdx = max(0, sectionDocs.count - 1)
            insertBlockIdx = blocks.count
            anchorElement = nil
        }

        let newPEl = Self.makeParagraphElement(id: nextParagraphID, text: text)
        nextParagraphID += 1

        if targetSecIdx < sectionDocs.count, let root = sectionDocs[targetSecIdx].rootElement() {
            if let anchor = anchorElement, let parent = anchor.parent as? XMLElement {
                parent.insertChild(newPEl, at: anchor.index + 1)
            } else {
                root.addChild(newPEl)
            }
        }

        let newBlock = HWPXParagraphBlock(
            text: text,
            style: HWPXCharStyle(),
            sectionIndex: targetSecIdx,
            paragraphElement: newPEl
        )
        blocks.insert(.paragraph(newBlock), at: min(insertBlockIdx, blocks.count))
        return newBlock.id
    }

    @discardableResult
    public func addTable(afterBlockID: UUID? = nil, rows: Int = 3, cols: Int = 3) -> UUID {
        let targetSecIdx: Int
        let insertBlockIdx: Int
        let anchorElement: XMLElement?

        if let afterID = afterBlockID, let idx = blocks.firstIndex(where: { $0.id == afterID }) {
            targetSecIdx = blocks[idx].sectionIndex
            insertBlockIdx = idx + 1
            switch blocks[idx] {
            case .paragraph(let p): anchorElement = p.paragraphElement
            case .table(let t): anchorElement = t.hostParagraphElement
            }
        } else {
            targetSecIdx = max(0, sectionDocs.count - 1)
            insertBlockIdx = blocks.count
            anchorElement = nil
        }

        let grid = Array(repeating: Array(repeating: "", count: cols), count: rows)
        let (hostP, tblEl) = Self.makeTableParagraphElement(id: &nextParagraphID, grid: grid)

        if targetSecIdx < sectionDocs.count, let root = sectionDocs[targetSecIdx].rootElement() {
            if let anchor = anchorElement, let parent = anchor.parent as? XMLElement {
                parent.insertChild(hostP, at: anchor.index + 1)
            } else {
                root.addChild(hostP)
            }
        }

        let parsedRows = parseTableElement(tblEl)
        let block = HWPXTableBlock(
            rows: parsedRows,
            sectionIndex: targetSecIdx,
            tableElement: tblEl,
            hostParagraphElement: hostP
        )
        blocks.insert(.table(block), at: min(insertBlockIdx, blocks.count))
        return block.id
    }

    public func deleteBlock(blockID: UUID) {
        guard let idx = blocks.firstIndex(where: { $0.id == blockID }) else { return }
        switch blocks[idx] {
        case .paragraph(let p):
            p.paragraphElement?.detach()
        case .table(let t):
            if let host = t.hostParagraphElement,
               extractDirectParagraphText(from: host).trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                host.detach()
            } else {
                t.tableElement?.detach()
            }
        }
        blocks.remove(at: idx)
    }

    public func addTableRow(blockID: UUID) {
        guard let idx = blocks.firstIndex(where: { $0.id == blockID }),
              case .table(var tBlock) = blocks[idx],
              let tblEl = tBlock.tableElement else { return }

        let trElements = (tblEl.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "tr" }
        guard let lastTR = trElements.last, let clonedTR = lastTR.copy() as? XMLElement else { return }

        let newRowIndex = trElements.count
        var newCells: [HWPXTableCell] = []
        var colCursor = 0

        for child in (clonedTR.children ?? []) {
            guard let tcEl = child as? XMLElement, tcEl.localName == "tc" else { continue }
            // Update cellAddr rowAddr & clear text
            for tcChild in (tcEl.children ?? []) {
                guard let el = tcChild as? XMLElement else { continue }
                if el.localName == "cellAddr" {
                    el.attribute(forName: "rowAddr")?.stringValue = "\(newRowIndex)"
                    el.attribute(forName: "colAddr")?.stringValue = "\(colCursor)"
                }
            }
            Self.writeText("", intoCellElement: tcEl, idGen: &nextParagraphID)
            let span = (tcEl.children ?? []).compactMap { $0 as? XMLElement }.first { $0.localName == "cellSpan" }
            let colSpan = Int(span?.attribute(forName: "colSpan")?.stringValue ?? "1") ?? 1
            newCells.append(HWPXTableCell(text: "", colSpan: colSpan, rowSpan: 1, cellElement: tcEl))
            colCursor += colSpan
        }

        tblEl.addChild(clonedTR)
        tblEl.attribute(forName: "rowCnt")?.stringValue = "\(newRowIndex + 1)"

        tBlock.rows.append(newCells)
        blocks[idx] = .table(tBlock)
    }

    public func deleteTableRow(blockID: UUID, row: Int) {
        guard let idx = blocks.firstIndex(where: { $0.id == blockID }),
              case .table(var tBlock) = blocks[idx],
              tBlock.rows.count > 1,
              row >= 0, row < tBlock.rows.count,
              let tblEl = tBlock.tableElement else { return }

        let trElements = (tblEl.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "tr" }
        if row < trElements.count {
            trElements[row].detach()
        }
        // Re-index remaining rowAddr attributes
        let remainingTRs = (tblEl.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "tr" }
        for (rIdx, tr) in remainingTRs.enumerated() {
            for tc in (tr.children ?? []).compactMap({ $0 as? XMLElement }).filter({ $0.localName == "tc" }) {
                if let addr = (tc.children ?? []).compactMap({ $0 as? XMLElement }).first(where: { $0.localName == "cellAddr" }) {
                    addr.attribute(forName: "rowAddr")?.stringValue = "\(rIdx)"
                }
            }
        }
        tblEl.attribute(forName: "rowCnt")?.stringValue = "\(remainingTRs.count)"

        tBlock.rows.remove(at: row)
        blocks[idx] = .table(tBlock)
    }

    @discardableResult
    public func replaceAll(find: String, replace: String, caseSensitive: Bool = false) -> Int {
        guard !find.isEmpty else { return 0 }
        let options: String.CompareOptions = caseSensitive ? [] : [.caseInsensitive]
        var totalReplaced = 0

        for idx in 0..<blocks.count {
            switch blocks[idx] {
            case .paragraph(let p):
                let count = Self.occurrenceCount(of: find, in: p.text, options: options)
                if count > 0 {
                    let updated = p.text.replacingOccurrences(of: find, with: replace, options: options)
                    updateParagraphText(blockID: p.id, newText: updated)
                    totalReplaced += count
                }
            case .table(let t):
                for r in 0..<t.rows.count {
                    for c in 0..<t.rows[r].count {
                        let cellText = t.rows[r][c].text
                        let count = Self.occurrenceCount(of: find, in: cellText, options: options)
                        if count > 0 {
                            let updated = cellText.replacingOccurrences(of: find, with: replace, options: options)
                            updateTableCell(blockID: t.id, row: r, col: c, newText: updated)
                            totalReplaced += count
                        }
                    }
                }
            }
        }
        return totalReplaced
    }

    public var totalCharacterCount: Int {
        blocks.reduce(0) { acc, block in
            switch block {
            case .paragraph(let p): return acc + p.text.count
            case .table(let t): return acc + t.rows.flatMap { $0 }.reduce(0) { $0 + $1.text.count }
            }
        }
    }

    public var paragraphCount: Int {
        blocks.filter { if case .paragraph = $0 { return true }; return false }.count
    }

    public var tableCount: Int {
        blocks.filter { if case .table = $0 { return true }; return false }.count
    }

    // MARK: - Save (.hwpx)

    public func save(to url: URL) throws {
        // 1. Write updated section XMLs back into working directory
        for (idx, doc) in sectionDocs.enumerated() where idx < sectionFiles.count {
            let data = doc.xmlData(options: [.nodePreserveAll])
            try data.write(to: sectionFiles[idx], options: .atomic)
        }

        // 2. Pack workingDir into a temporary zip, then atomically replace target
        let tempZip = FileManager.default.temporaryDirectory
            .appendingPathComponent("DocStudioSave-\(UUID().uuidString).hwpx")
        defer { try? FileManager.default.removeItem(at: tempZip) }

        let mimetypeFile = workingDir.appendingPathComponent("mimetype")
        if FileManager.default.fileExists(atPath: mimetypeFile.path) {
            try Self.runProcess("/usr/bin/zip", args: ["-0", "-X", "-q", tempZip.path, "mimetype"], cwd: workingDir)
            try Self.runProcess("/usr/bin/zip", args: ["-r", "-q", tempZip.path, ".", "-x", "mimetype", "-x", ".DS_Store"], cwd: workingDir)
        } else {
            try Self.runProcess("/usr/bin/zip", args: ["-r", "-q", tempZip.path, ".", "-x", ".DS_Store"], cwd: workingDir)
        }

        if FileManager.default.fileExists(atPath: url.path) {
            try FileManager.default.removeItem(at: url)
        }
        try FileManager.default.copyItem(at: tempZip, to: url)
        self.sourceURL = url
        self.title = url.lastPathComponent
    }

    // MARK: - XML Helpers

    private static func writeText(_ newText: String, intoParagraphElement pEl: XMLElement) {
        // Find existing text-bearing <hp:t> inside direct <hp:run> children (do not touch <hp:tbl>!)
        var textElements: [XMLElement] = []
        var firstRun: XMLElement?

        for child in (pEl.children ?? []) {
            guard let runEl = child as? XMLElement, runEl.localName == "run" else { continue }
            if firstRun == nil { firstRun = runEl }
            for rChild in (runEl.children ?? []) {
                if let el = rChild as? XMLElement, el.localName == "t" {
                    textElements.append(el)
                }
            }
        }

        if let primaryT = textElements.first {
            // Remove any extra split <hp:t> elements so text does not duplicate
            for extra in textElements.dropFirst() {
                extra.detach()
            }
            primaryT.setChildren([])
            primaryT.stringValue = newText
        } else if let run = firstRun {
            let tEl = XMLElement(name: "hp:t", stringValue: newText)
            run.addChild(tEl)
        } else {
            let run = XMLElement(name: "hp:run")
            run.addAttribute(XMLNode.attribute(withName: "charPrIDRef", stringValue: "0") as! XMLNode)
            run.addChild(XMLElement(name: "hp:t", stringValue: newText))
            pEl.addChild(run)
        }
    }

    private static func writeText(_ newText: String, intoCellElement tcEl: XMLElement, idGen: inout Int) {
        let subList: XMLElement
        if let existing = (tcEl.children ?? []).compactMap({ $0 as? XMLElement }).first(where: { $0.localName == "subList" }) {
            subList = existing
        } else {
            let created = XMLElement(name: "hp:subList")
            created.addAttribute(XMLNode.attribute(withName: "id", stringValue: "") as! XMLNode)
            created.addAttribute(XMLNode.attribute(withName: "textDirection", stringValue: "HORIZONTAL") as! XMLNode)
            created.addAttribute(XMLNode.attribute(withName: "lineWrap", stringValue: "BREAK") as! XMLNode)
            created.addAttribute(XMLNode.attribute(withName: "vertAlign", stringValue: "CENTER") as! XMLNode)
            tcEl.addChild(created)
            subList = created
        }

        let lines = newText.components(separatedBy: "\n")
        var existingPs = (subList.children ?? []).compactMap { $0 as? XMLElement }.filter { $0.localName == "p" }

        if existingPs.isEmpty {
            let p = makeParagraphElement(id: idGen, text: lines.first ?? "")
            idGen += 1
            subList.addChild(p)
            existingPs.append(p)
        }

        for (i, line) in lines.enumerated() {
            if i < existingPs.count {
                writeText(line, intoParagraphElement: existingPs[i])
            } else {
                let template = (existingPs.last?.copy() as? XMLElement) ?? makeParagraphElement(id: idGen, text: line)
                idGen += 1
                template.attribute(forName: "id")?.stringValue = "\(idGen)"
                writeText(line, intoParagraphElement: template)
                subList.addChild(template)
                existingPs.append(template)
            }
        }

        if existingPs.count > lines.count {
            for extra in existingPs.dropFirst(lines.count) {
                extra.detach()
            }
        }
    }

    private static func makeParagraphElement(id: Int, text: String) -> XMLElement {
        let p = XMLElement(name: "hp:p")
        p.addAttribute(XMLNode.attribute(withName: "id", stringValue: "\(id)") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "paraPrIDRef", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "styleIDRef", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "pageBreak", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "columnBreak", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "merged", stringValue: "0") as! XMLNode)

        let run = XMLElement(name: "hp:run")
        run.addAttribute(XMLNode.attribute(withName: "charPrIDRef", stringValue: "0") as! XMLNode)
        let t = XMLElement(name: "hp:t", stringValue: text)
        run.addChild(t)
        p.addChild(run)
        return p
    }

    private static func makeTableParagraphElement(id: inout Int, grid: [[String]]) -> (XMLElement, XMLElement) {
        let rowCnt = max(1, grid.count)
        let colCnt = max(1, grid.map { $0.count }.max() ?? 1)
        let totalWidth = 42520 // ~150mm in HWPUNIT
        let cellWidth = totalWidth / colCnt
        let cellHeight = 2600

        let p = XMLElement(name: "hp:p")
        p.addAttribute(XMLNode.attribute(withName: "id", stringValue: "\(id)") as! XMLNode)
        id += 1
        p.addAttribute(XMLNode.attribute(withName: "paraPrIDRef", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "styleIDRef", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "pageBreak", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "columnBreak", stringValue: "0") as! XMLNode)
        p.addAttribute(XMLNode.attribute(withName: "merged", stringValue: "0") as! XMLNode)

        let run = XMLElement(name: "hp:run")
        run.addAttribute(XMLNode.attribute(withName: "charPrIDRef", stringValue: "0") as! XMLNode)

        let tbl = XMLElement(name: "hp:tbl")
        tbl.addAttribute(XMLNode.attribute(withName: "id", stringValue: "\(id)") as! XMLNode)
        id += 1
        tbl.addAttribute(XMLNode.attribute(withName: "zOrder", stringValue: "0") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "numberingType", stringValue: "TABLE") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "textWrap", stringValue: "TOP_AND_BOTTOM") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "textFlow", stringValue: "BOTH_SIDES") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "lock", stringValue: "0") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "dropcapstyle", stringValue: "None") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "pageBreak", stringValue: "CELL") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "repeatHeader", stringValue: "1") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "rowCnt", stringValue: "\(rowCnt)") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "colCnt", stringValue: "\(colCnt)") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "cellSpacing", stringValue: "0") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "borderFillIDRef", stringValue: "3") as! XMLNode)
        tbl.addAttribute(XMLNode.attribute(withName: "noAdjust", stringValue: "0") as! XMLNode)

        let sz = XMLElement(name: "hp:sz")
        sz.addAttribute(XMLNode.attribute(withName: "width", stringValue: "\(totalWidth)") as! XMLNode)
        sz.addAttribute(XMLNode.attribute(withName: "widthRelTo", stringValue: "ABSOLUTE") as! XMLNode)
        sz.addAttribute(XMLNode.attribute(withName: "height", stringValue: "\(cellHeight * rowCnt)") as! XMLNode)
        sz.addAttribute(XMLNode.attribute(withName: "heightRelTo", stringValue: "ABSOLUTE") as! XMLNode)
        sz.addAttribute(XMLNode.attribute(withName: "protect", stringValue: "0") as! XMLNode)
        tbl.addChild(sz)

        let pos = XMLElement(name: "hp:pos")
        pos.addAttribute(XMLNode.attribute(withName: "treatAsChar", stringValue: "1") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "affectLSpacing", stringValue: "0") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "flowWithText", stringValue: "1") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "allowOverlap", stringValue: "0") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "holdAnchorAndSO", stringValue: "0") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "vertRelTo", stringValue: "PARA") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "horzRelTo", stringValue: "COLUMN") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "vertAlign", stringValue: "TOP") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "horzAlign", stringValue: "LEFT") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "vertOffset", stringValue: "0") as! XMLNode)
        pos.addAttribute(XMLNode.attribute(withName: "horzOffset", stringValue: "0") as! XMLNode)
        tbl.addChild(pos)

        let outMargin = XMLElement(name: "hp:outMargin")
        for attr in ["left", "right", "top", "bottom"] {
            outMargin.addAttribute(XMLNode.attribute(withName: attr, stringValue: "283") as! XMLNode)
        }
        tbl.addChild(outMargin)

        let inMargin = XMLElement(name: "hp:inMargin")
        for attr in ["left", "right", "top", "bottom"] {
            inMargin.addAttribute(XMLNode.attribute(withName: attr, stringValue: "510") as! XMLNode)
        }
        tbl.addChild(inMargin)

        for r in 0..<rowCnt {
            let tr = XMLElement(name: "hp:tr")
            let rowValues = r < grid.count ? grid[r] : []
            for c in 0..<colCnt {
                let text = c < rowValues.count ? rowValues[c] : ""
                let tc = XMLElement(name: "hp:tc")
                tc.addAttribute(XMLNode.attribute(withName: "name", stringValue: "") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "header", stringValue: r == 0 ? "1" : "0") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "hasMargin", stringValue: "0") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "protect", stringValue: "0") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "editable", stringValue: "0") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "dirty", stringValue: "0") as! XMLNode)
                tc.addAttribute(XMLNode.attribute(withName: "borderFillIDRef", stringValue: "3") as! XMLNode)

                let subList = XMLElement(name: "hp:subList")
                subList.addAttribute(XMLNode.attribute(withName: "id", stringValue: "") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "textDirection", stringValue: "HORIZONTAL") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "lineWrap", stringValue: "BREAK") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "vertAlign", stringValue: "CENTER") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "linkListIDRef", stringValue: "0") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "linkListNextIDRef", stringValue: "0") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "textWidth", stringValue: "0") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "textHeight", stringValue: "0") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "hasTextRef", stringValue: "0") as! XMLNode)
                subList.addAttribute(XMLNode.attribute(withName: "hasNumRef", stringValue: "0") as! XMLNode)

                for line in text.components(separatedBy: "\n") {
                    subList.addChild(makeParagraphElement(id: id, text: line))
                    id += 1
                }
                tc.addChild(subList)

                let addr = XMLElement(name: "hp:cellAddr")
                addr.addAttribute(XMLNode.attribute(withName: "colAddr", stringValue: "\(c)") as! XMLNode)
                addr.addAttribute(XMLNode.attribute(withName: "rowAddr", stringValue: "\(r)") as! XMLNode)
                tc.addChild(addr)

                let span = XMLElement(name: "hp:cellSpan")
                span.addAttribute(XMLNode.attribute(withName: "colSpan", stringValue: "1") as! XMLNode)
                span.addAttribute(XMLNode.attribute(withName: "rowSpan", stringValue: "1") as! XMLNode)
                tc.addChild(span)

                let cellSz = XMLElement(name: "hp:cellSz")
                cellSz.addAttribute(XMLNode.attribute(withName: "width", stringValue: "\(cellWidth)") as! XMLNode)
                cellSz.addAttribute(XMLNode.attribute(withName: "height", stringValue: "\(cellHeight)") as! XMLNode)
                tc.addChild(cellSz)

                let cellMargin = XMLElement(name: "hp:cellMargin")
                for attr in ["left", "right", "top", "bottom"] {
                    cellMargin.addAttribute(XMLNode.attribute(withName: attr, stringValue: "510") as! XMLNode)
                }
                tc.addChild(cellMargin)

                tr.addChild(tc)
            }
            tbl.addChild(tr)
        }

        run.addChild(tbl)
        p.addChild(run)
        return (p, tbl)
    }

    private static func sectionNumber(_ filename: String) -> Int {
        let digits = filename.filter { $0.isNumber }
        return Int(digits) ?? 0
    }

    private static func occurrenceCount(of needle: String, in haystack: String, options: String.CompareOptions) -> Int {
        var count = 0
        var range = haystack.startIndex..<haystack.endIndex
        while let found = haystack.range(of: needle, options: options, range: range) {
            count += 1
            range = found.upperBound..<haystack.endIndex
        }
        return count
    }

    private static func runProcess(_ launchPath: String, args: [String], cwd: URL? = nil) throws {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        if let cwd { process.currentDirectoryURL = cwd }

        let errPipe = Pipe()
        process.standardError = errPipe
        process.standardOutput = Pipe()

        try process.run()
        process.waitUntilExit()

        if process.terminationStatus != 0 {
            let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
            let errText = String(data: errData, encoding: .utf8) ?? "exit code \(process.terminationStatus)"
            throw DocStudioError.commandFailed(errText)
        }
    }

    // MARK: - Valid OWPML HWPX Skeleton Generator

    private static func createSkeletonPackage(at root: URL, paragraphs: [String], tables: [[[String]]]) throws {
        var ordered: [HWPConvertedBlock] = paragraphs.map { .paragraph($0) }
        for t in tables {
            ordered.append(.table(t))
        }
        try createSkeletonPackageFromBlocks(at: root, blocks: ordered)
    }

    private static func createSkeletonPackageFromBlocks(at root: URL, blocks: [HWPConvertedBlock]) throws {
        let fm = FileManager.default
        let metaDir = root.appendingPathComponent("META-INF", isDirectory: true)
        let contentsDir = root.appendingPathComponent("Contents", isDirectory: true)
        try fm.createDirectory(at: metaDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: contentsDir, withIntermediateDirectories: true)

        try "application/hwp+zip".write(to: root.appendingPathComponent("mimetype"), atomically: true, encoding: .utf8)

        let versionXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <hv:HCFVersion xmlns:hv="http://www.hancom.co.kr/hwpml/2011/version" tagetApplication="WORDPROCESSOR" major="5" minor="1" micro="0" buildNumber="0" os="1" xmlVersion="1.4" application="DocStudio" appVersion="1.0"/>
        """
        try versionXML.write(to: root.appendingPathComponent("version.xml"), atomically: true, encoding: .utf8)

        let containerXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <ocf:container xmlns:ocf="urn:oasis:names:tc:opendocument:xmlns:container" xmlns:hpf="http://www.hancom.co.kr/schema/2011/hpf">
          <ocf:rootfiles>
            <ocf:rootfile full-path="Contents/content.hpf" media-type="application/hwpml-package+xml"/>
          </ocf:rootfiles>
        </ocf:container>
        """
        try containerXML.write(to: metaDir.appendingPathComponent("container.xml"), atomically: true, encoding: .utf8)

        let manifestXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <odf:manifest xmlns:odf="urn:oasis:names:tc:opendocument:xmlns:manifest:1.0"/>
        """
        try manifestXML.write(to: metaDir.appendingPathComponent("manifest.xml"), atomically: true, encoding: .utf8)

        let contentHPF = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <opf:package xmlns:opf="http://www.idpf.org/2007/opf/" version="" unique-identifier="" id="">
          <opf:metadata>
            <opf:title>DocStudio Document</opf:title>
            <opf:language>ko</opf:language>
          </opf:metadata>
          <opf:manifest>
            <opf:item id="header" href="Contents/header.xml" media-type="application/xml"/>
            <opf:item id="section0" href="Contents/section0.xml" media-type="application/xml"/>
          </opf:manifest>
          <opf:spine>
            <opf:itemref idref="header" linear="yes"/>
            <opf:itemref idref="section0" linear="yes"/>
          </opf:spine>
        </opf:package>
        """
        try contentHPF.write(to: contentsDir.appendingPathComponent("content.hpf"), atomically: true, encoding: .utf8)

        let headerXML = """
        <?xml version="1.0" encoding="UTF-8" standalone="yes"?>
        <hh:head xmlns:hc="http://www.hancom.co.kr/hwpml/2011/core" xmlns:hh="http://www.hancom.co.kr/hwpml/2011/head" version="1.4" secCnt="1">
          <hh:beginNum page="1" footnote="1" endnote="1" pic="1" tbl="1" equation="1"/>
          <hh:refList>
            <hh:fontfaces itemCnt="1">
              <hh:fontface lang="HANGUL" fontCnt="1">
                <hh:font id="0" face="함초롬바탕" type="TTF" isEmbedded="0"/>
              </hh:fontface>
            </hh:fontfaces>
            <hh:borderFills itemCnt="3">
              <hh:borderFill id="1" threeD="0" shadow="0" centerLine="NONE" breakCellSeparateLine="0"/>
              <hh:borderFill id="2" threeD="0" shadow="0" centerLine="NONE" breakCellSeparateLine="0"/>
              <hh:borderFill id="3" threeD="0" shadow="0" centerLine="NONE" breakCellSeparateLine="0">
                <hh:leftBorder type="SOLID" width="0.12 mm" color="#000000"/>
                <hh:rightBorder type="SOLID" width="0.12 mm" color="#000000"/>
                <hh:topBorder type="SOLID" width="0.12 mm" color="#000000"/>
                <hh:bottomBorder type="SOLID" width="0.12 mm" color="#000000"/>
              </hh:borderFill>
            </hh:borderFills>
            <hh:charProperties itemCnt="1">
              <hh:charPr id="0" height="1000" textColor="#000000" shadeColor="none" useFontSpace="0" useKerning="0" symMark="NONE" borderFillIDRef="2">
                <hh:fontRef hangul="0" latin="0" hanja="0" japanese="0" other="0" symbol="0" user="0"/>
              </hh:charPr>
            </hh:charProperties>
            <hh:paraProperties itemCnt="1">
              <hh:paraPr id="0" tabPrIDRef="0" condense="0" fontLineHeight="0" snapToGrid="1" suppressLineNumbers="0" checked="0">
                <hh:align horizontal="JUSTIFY" vertical="BASELINE"/>
              </hh:paraPr>
            </hh:paraProperties>
            <hh:styles itemCnt="1">
              <hh:style id="0" type="PARA" name="바탕글" engName="Normal" paraPrIDRef="0" charPrIDRef="0" nextStyleIDRef="0" langID="1042" lockForm="0"/>
            </hh:styles>
          </hh:refList>
        </hh:head>
        """
        try headerXML.write(to: contentsDir.appendingPathComponent("header.xml"), atomically: true, encoding: .utf8)

        let secRoot = XMLElement(name: "hs:sec")
        let namespaces: [(String, String)] = [
            ("ha", "http://www.hancom.co.kr/hwpml/2011/app"),
            ("hp", "http://www.hancom.co.kr/hwpml/2011/paragraph"),
            ("hs", "http://www.hancom.co.kr/hwpml/2011/section"),
            ("hc", "http://www.hancom.co.kr/hwpml/2011/core"),
            ("hh", "http://www.hancom.co.kr/hwpml/2011/head")
        ]
        for (prefix, uri) in namespaces {
            secRoot.addNamespace(XMLNode.namespace(withName: prefix, stringValue: uri) as! XMLNode)
        }

        var idGen = 100
        let safeBlocks = blocks.isEmpty ? [HWPConvertedBlock.paragraph("")] : blocks
        for block in safeBlocks {
            switch block {
            case .paragraph(let text):
                secRoot.addChild(makeParagraphElement(id: idGen, text: text))
                idGen += 1
            case .table(let grid):
                let (hostP, _) = makeTableParagraphElement(id: &idGen, grid: grid)
                secRoot.addChild(hostP)
            }
        }

        let secDoc = XMLDocument(rootElement: secRoot)
        secDoc.version = "1.0"
        secDoc.characterEncoding = "UTF-8"
        secDoc.isStandalone = true
        try secDoc.xmlData(options: [.nodePrettyPrint]).write(to: contentsDir.appendingPathComponent("section0.xml"), options: .atomic)
    }
}

public enum HWPConvertedBlock: Equatable {
    case paragraph(String)
    case table([[String]])
}
