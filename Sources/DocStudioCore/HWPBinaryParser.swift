import Foundation
import zlib

public struct HWPDocument: Equatable {
    public var title: String
    public var sourceURL: URL?
    public var versionString: String
    public var isCompressed: Bool
    public var isDistributed: Bool
    public var warningMessage: String?
    public var blocks: [HWPConvertedBlock]

    public var plainText: String {
        blocks.map { block in
            switch block {
            case .paragraph(let text): return text
            case .table(let rows):
                return rows.map { $0.joined(separator: "\t") }.joined(separator: "\n")
            }
        }.joined(separator: "\n")
    }

    public func toHWPXDocument() throws -> HWPXDocument {
        let baseName = (title as NSString).deletingPathExtension
        let hwpxTitle = baseName.isEmpty ? "변환된 문서.hwpx" : "\(baseName).hwpx"
        return try HWPXDocument(title: hwpxTitle, orderedBlocks: blocks)
    }
}

/// Pure Swift OLE2 (MS-CFB) + HWP 5.0 binary parser (zero external dependencies).
public enum HWPBinaryParser {
    private static let ole2Magic: [UInt8] = [0xD0, 0xCF, 0x11, 0xE0, 0xA1, 0xB1, 0x1A, 0xE1]
    private static let endOfChain: UInt32 = 0xFFFFFFFE
    private static let freeSect: UInt32 = 0xFFFFFFFF

    public static func parse(url: URL) throws -> HWPDocument {
        let data: Data
        do {
            data = try Data(contentsOf: url)
        } catch {
            throw DocStudioError.fileReadFailed(error.localizedDescription)
        }
        return try parse(data: data, title: url.lastPathComponent, sourceURL: url)
    }

    public static func parse(data: Data, title: String = "문서.hwp", sourceURL: URL? = nil) throws -> HWPDocument {
        let ole = try OLE2File(data: data)

        guard let headerData = ole.readStream(path: "FileHeader"), headerData.count >= 40 else {
            throw DocStudioError.invalidFormat("HWP 5.0 FileHeader 스트림을 찾을 수 없습니다.")
        }

        let sig = String(data: headerData.prefix(17), encoding: .ascii) ?? ""
        guard sig.hasPrefix("HWP Document File") else {
            throw DocStudioError.invalidFormat("올바른 HWP 5.0 파일 시그니처가 아닙니다.")
        }

        let versionRaw = readUInt32LE(headerData, offset: 32)
        let vMajor = (versionRaw >> 24) & 0xFF
        let vMinor = (versionRaw >> 16) & 0xFF
        let vBuild = (versionRaw >> 8) & 0xFF
        let vRev = versionRaw & 0xFF
        let versionStr = "\(vMajor).\(vMinor).\(vBuild).\(vRev)"

        let flags = readUInt32LE(headerData, offset: 36)
        let isCompressed = (flags & 0x01) != 0
        let isEncrypted = (flags & 0x02) != 0
        let isDistributed = (flags & 0x04) != 0

        if isEncrypted {
            throw DocStudioError.encryptedDocument("암호가 설정된 HWP 파일은 읽을 수 없습니다.")
        }

        var warning: String? = nil
        var allBlocks: [HWPConvertedBlock] = []

        if !isDistributed {
            let sectionPaths = ole.streamPaths()
                .filter { $0.lowercased().hasPrefix("bodytext/section") }
                .sorted { sectionIndex($0) < sectionIndex($1) }

            for path in sectionPaths {
                guard let rawStream = ole.readStream(path: path), !rawStream.isEmpty else { continue }
                let sectionBytes: Data
                if isCompressed {
                    if let inflated = inflateRawDeflate(rawStream) {
                        sectionBytes = inflated
                    } else {
                        continue
                    }
                } else {
                    sectionBytes = rawStream
                }
                allBlocks.append(contentsOf: parseSectionRecords(sectionBytes))
            }
        } else {
            warning = "배포용(읽기 전용 보호) HWP 문서입니다. 미리보기 텍스트(PrvText)를 표시합니다."
        }

        // Fallback to PrvText if BodyText was empty or distributed
        if allBlocks.isEmpty, let prvData = ole.readStream(path: "PrvText") {
            let prvText = decodeUTF16LE(prvData)
            let lines = prvText
                .replacingOccurrences(of: "\r\n", with: "\n")
                .replacingOccurrences(of: "\r", with: "\n")
                .components(separatedBy: "\n")
            allBlocks = lines.map { .paragraph($0) }
            if warning == nil && !allBlocks.isEmpty {
                warning = "본문 스트림을 직접 해석할 수 없어 미리보기 텍스트(PrvText)로 불러왔습니다."
            }
        }

        return HWPDocument(
            title: title,
            sourceURL: sourceURL,
            versionString: versionStr,
            isCompressed: isCompressed,
            isDistributed: isDistributed,
            warningMessage: warning,
            blocks: allBlocks
        )
    }

    // MARK: - HWP 5.0 Record Parser

    private struct HWPRecord {
        let tagID: UInt16
        let level: UInt16
        let payload: Data
    }

    private struct ActiveTableState {
        let baseLevel: UInt16
        let rowCounts: [Int] // number of cells per row
        let totalCells: Int
        var cells: [[String]] = [] // each cell is list of paragraph lines
        var currentCellIndex: Int = -1
    }

    private static func parseSectionRecords(_ data: Data) -> [HWPConvertedBlock] {
        var records: [HWPRecord] = []
        var offset = 0

        while offset + 4 <= data.count {
            let header = readUInt32LE(data, offset: offset)
            offset += 4
            let tagID = UInt16(header & 0x3FF)
            let level = UInt16((header >> 10) & 0x3FF)
            var size = Int((header >> 20) & 0xFFF)
            if size == 0xFFF {
                guard offset + 4 <= data.count else { break }
                size = Int(readUInt32LE(data, offset: offset))
                offset += 4
            }
            guard size >= 0, offset + size <= data.count else { break }
            let payload = data.subdata(in: offset..<(offset + size))
            offset += size
            records.append(HWPRecord(tagID: tagID, level: level, payload: payload))
        }

        var blocks: [HWPConvertedBlock] = []
        var activeTable: ActiveTableState? = nil

        func flushActiveTable() {
            guard let tbl = activeTable else { return }
            activeTable = nil
            var grid: [[String]] = []
            var cellIdx = 0
            for colsInRow in tbl.rowCounts {
                var row: [String] = []
                for _ in 0..<colsInRow {
                    if cellIdx < tbl.cells.count {
                        row.append(tbl.cells[cellIdx].joined(separator: "\n"))
                    } else {
                        row.append("")
                    }
                    cellIdx += 1
                }
                if !row.isEmpty {
                    grid.append(row)
                }
            }
            if !grid.isEmpty {
                blocks.append(.table(grid))
            }
        }

        for rec in records {
            // If we exited the active table's nesting level, flush it
            if let tbl = activeTable, rec.level < tbl.baseLevel {
                flushActiveTable()
            }

            switch rec.tagID {
            case 77: // HWPTAG_TABLE
                // Nested tables inside tables are flattened into text; only track top-level tables
                if activeTable == nil, rec.payload.count >= 18 {
                    let rowCount = Int(readUInt16LE(rec.payload, offset: 4))
                    let colCount = Int(readUInt16LE(rec.payload, offset: 6))
                    var rowCounts: [Int] = []
                    if rowCount > 0 && colCount > 0 && rec.payload.count >= 18 + rowCount * 2 {
                        for r in 0..<rowCount {
                            let cnt = Int(readUInt16LE(rec.payload, offset: 18 + r * 2))
                            rowCounts.append(max(1, cnt))
                        }
                    } else if rowCount > 0 && colCount > 0 {
                        rowCounts = Array(repeating: colCount, count: rowCount)
                    }
                    let totalCells = rowCounts.reduce(0, +)
                    if totalCells > 0 {
                        activeTable = ActiveTableState(
                            baseLevel: rec.level,
                            rowCounts: rowCounts,
                            totalCells: totalCells
                        )
                    }
                }

            case 72: // HWPTAG_LIST_HEADER (marks the start of each table cell at baseLevel)
                if var tbl = activeTable, rec.level == tbl.baseLevel {
                    if tbl.cells.count < tbl.totalCells {
                        tbl.cells.append([])
                        tbl.currentCellIndex = tbl.cells.count - 1
                        activeTable = tbl
                    } else {
                        flushActiveTable()
                    }
                }

            case 67: // HWPTAG_PARA_TEXT
                let text = parseParaText(rec.payload)
                if var tbl = activeTable, tbl.currentCellIndex >= 0, tbl.currentCellIndex < tbl.cells.count {
                    tbl.cells[tbl.currentCellIndex].append(text)
                    activeTable = tbl
                } else {
                    if activeTable != nil && rec.level <= (activeTable?.baseLevel ?? 0) {
                        flushActiveTable()
                    }
                    blocks.append(.paragraph(text))
                }

            default:
                break
            }
        }

        flushActiveTable()
        return blocks
    }

    /// Decode HWP 5.0 `HWPTAG_PARA_TEXT` payload (UTF-16LE with 16-byte inline/extended controls).
    private static func parseParaText(_ payload: Data) -> String {
        var units: [UInt16] = []
        let count = payload.count / 2
        var i = 0
        while i < count {
            let code = readUInt16LE(payload, offset: i * 2)
            switch code {
            case 0:
                i += 1
            case 9: // Tab (inline control: 16 bytes = 8 UInt16s)
                units.append(0x0009)
                i += 8
            case 10: // Line break
                units.append(0x000A)
                i += 1
            case 13: // Paragraph end
                i += 1
            case 24: // Hyphen
                units.append(0x002D)
                i += 1
            case 30, 31: // Non-breaking / fixed-width space
                units.append(0x0020)
                i += 1
            case 1...8, 11, 12, 14...23:
                // Extended or inline control: 16 bytes total (8 UInt16s)
                i += 8
            default:
                if code >= 32 {
                    units.append(code)
                }
                i += 1
            }
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    // MARK: - zlib Raw Deflate

    private static func inflateRawDeflate(_ compressed: Data) -> Data? {
        if let raw = inflate(compressed, windowBits: -15) {
            return raw
        }
        return inflate(compressed, windowBits: 15)
    }

    private static func inflate(_ input: Data, windowBits: Int32) -> Data? {
        guard !input.isEmpty else { return Data() }
        var stream = z_stream()
        let initStatus = inflateInit2_(&stream, windowBits, ZLIB_VERSION, Int32(MemoryLayout<z_stream>.size))
        guard initStatus == Z_OK else { return nil }
        defer { inflateEnd(&stream) }

        var output = Data()
        let chunkSize = 65536
        var buffer = [UInt8](repeating: 0, count: chunkSize)

        let success = input.withUnsafeBytes { rawPtr -> Bool in
            guard let base = rawPtr.bindMemory(to: Bytef.self).baseAddress else { return false }
            stream.next_in = UnsafeMutablePointer(mutating: base)
            stream.avail_in = uInt(input.count)

            while true {
                let status: Int32 = buffer.withUnsafeMutableBytes { outPtr in
                    stream.next_out = outPtr.bindMemory(to: Bytef.self).baseAddress
                    stream.avail_out = uInt(chunkSize)
                    return zlib.inflate(&stream, Z_NO_FLUSH)
                }
                let produced = chunkSize - Int(stream.avail_out)
                if produced > 0 {
                    output.append(buffer, count: produced)
                }
                if status == Z_STREAM_END {
                    return true
                }
                if status != Z_OK {
                    return !output.isEmpty && status == Z_BUF_ERROR
                }
            }
        }
        return success ? output : nil
    }

    private static func decodeUTF16LE(_ data: Data) -> String {
        let count = data.count / 2
        var units: [UInt16] = []
        units.reserveCapacity(count)
        for i in 0..<count {
            let code = readUInt16LE(data, offset: i * 2)
            if code == 0 { continue }
            units.append(code)
        }
        return String(utf16CodeUnits: units, count: units.count)
    }

    private static func sectionIndex(_ path: String) -> Int {
        let digits = (path as NSString).lastPathComponent.filter { $0.isNumber }
        return Int(digits) ?? 0
    }

    // MARK: - Little-Endian Readers

    private static func readUInt16LE(_ data: Data, offset: Int) -> UInt16 {
        guard offset + 2 <= data.count else { return 0 }
        return UInt16(data[offset]) | (UInt16(data[offset + 1]) << 8)
    }

    private static func readUInt32LE(_ data: Data, offset: Int) -> UInt32 {
        guard offset + 4 <= data.count else { return 0 }
        return UInt32(data[offset])
            | (UInt32(data[offset + 1]) << 8)
            | (UInt32(data[offset + 2]) << 16)
            | (UInt32(data[offset + 3]) << 24)
    }

    // MARK: - Minimal Pure-Swift OLE2 (MS-CFB) Reader

    private struct OLE2Entry {
        let name: String
        let objectType: UInt8 // 1 = storage, 2 = stream, 5 = root
        let leftSibling: UInt32
        let rightSibling: UInt32
        let child: UInt32
        let startSector: UInt32
        let streamSize: UInt64
    }

    private final class OLE2File {
        private let data: Data
        private let sectorSize: Int
        private let miniSectorSize: Int
        private let miniStreamCutoff: UInt64
        private var fat: [UInt32] = []
        private var miniFAT: [UInt32] = []
        private var miniStreamData: Data = Data()
        private var entries: [OLE2Entry] = []
        private var streamsByPath: [String: OLE2Entry] = [:]

        init(data: Data) throws {
            guard data.count >= 512 else {
                throw DocStudioError.invalidFormat("파일 크기가 너무 작습니다 (OLE2 헤더 없음).")
            }
            for i in 0..<8 {
                if data[i] != HWPBinaryParser.ole2Magic[i] {
                    throw DocStudioError.invalidFormat("OLE2 복합 문서(HWP 5.0) 형식이 아닙니다.")
                }
            }
            self.data = data

            let sectorShift = Int(HWPBinaryParser.readUInt16LE(data, offset: 30))
            let miniShift = Int(HWPBinaryParser.readUInt16LE(data, offset: 32))
            self.sectorSize = 1 << max(9, min(12, sectorShift))
            self.miniSectorSize = 1 << max(6, min(9, miniShift))

            let firstDirSector = HWPBinaryParser.readUInt32LE(data, offset: 48)
            self.miniStreamCutoff = UInt64(HWPBinaryParser.readUInt32LE(data, offset: 56))
            let firstMiniFATSector = HWPBinaryParser.readUInt32LE(data, offset: 60)
            let firstDIFATSector = HWPBinaryParser.readUInt32LE(data, offset: 68)
            let numDIFATSectors = Int(HWPBinaryParser.readUInt32LE(data, offset: 72))

            // 1. Collect FAT sector indices from DIFAT
            var fatSectors: [UInt32] = []
            for i in 0..<109 {
                let sec = HWPBinaryParser.readUInt32LE(data, offset: 76 + i * 4)
                if sec == HWPBinaryParser.freeSect || sec == HWPBinaryParser.endOfChain { break }
                fatSectors.append(sec)
            }

            var difatSec = firstDIFATSector
            var difatGuard = 0
            while difatSec != HWPBinaryParser.endOfChain && difatSec != HWPBinaryParser.freeSect && difatGuard < max(1, numDIFATSectors + 2) {
                difatGuard += 1
                guard let secBytes = readRawSector(difatSec) else { break }
                let entriesPerSector = (sectorSize / 4) - 1
                for i in 0..<entriesPerSector {
                    let s = HWPBinaryParser.readUInt32LE(secBytes, offset: i * 4)
                    if s != HWPBinaryParser.freeSect && s != HWPBinaryParser.endOfChain {
                        fatSectors.append(s)
                    }
                }
                difatSec = HWPBinaryParser.readUInt32LE(secBytes, offset: entriesPerSector * 4)
            }

            // 2. Build FAT table
            for sec in fatSectors {
                guard let secBytes = readRawSector(sec) else { continue }
                let count = sectorSize / 4
                for i in 0..<count {
                    fat.append(HWPBinaryParser.readUInt32LE(secBytes, offset: i * 4))
                }
            }

            // 3. Build MiniFAT table
            if firstMiniFATSector != HWPBinaryParser.endOfChain && firstMiniFATSector != HWPBinaryParser.freeSect {
                let miniFATBytes = readChain(startSector: firstMiniFATSector)
                let count = miniFATBytes.count / 4
                for i in 0..<count {
                    miniFAT.append(HWPBinaryParser.readUInt32LE(miniFATBytes, offset: i * 4))
                }
            }

            // 4. Parse Directory Entries
            let dirBytes = readChain(startSector: firstDirSector)
            let entryCount = dirBytes.count / 128
            for i in 0..<entryCount {
                let base = i * 128
                let nameLen = Int(HWPBinaryParser.readUInt16LE(dirBytes, offset: base + 64))
                let byteLen = max(0, min(64, nameLen - 2))
                var nameUnits: [UInt16] = []
                for j in 0..<(byteLen / 2) {
                    nameUnits.append(HWPBinaryParser.readUInt16LE(dirBytes, offset: base + j * 2))
                }
                let name = String(utf16CodeUnits: nameUnits, count: nameUnits.count)
                let objType = dirBytes[base + 66]
                let left = HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 68)
                let right = HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 72)
                let child = HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 76)
                let startSec = HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 116)
                let lowSize = UInt64(HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 120))
                let highSize = sectorSize == 4096 ? UInt64(HWPBinaryParser.readUInt32LE(dirBytes, offset: base + 124)) : 0
                let size = lowSize | (highSize << 32)
                entries.append(OLE2Entry(
                    name: name,
                    objectType: objType,
                    leftSibling: left,
                    rightSibling: right,
                    child: child,
                    startSector: startSec,
                    streamSize: size
                ))
            }

            // 5. Load Root MiniStream container
            if let root = entries.first, root.objectType == 5, root.startSector != HWPBinaryParser.endOfChain {
                let rawMini = readChain(startSector: root.startSector)
                let limit = min(rawMini.count, Int(root.streamSize))
                self.miniStreamData = rawMini.prefix(limit)
            }

            // 6. Traverse Directory tree from Root's child
            if let root = entries.first, root.child != HWPBinaryParser.freeSect {
                var visited = Set<Int>()
                walkTree(index: Int(root.child), prefix: "", visited: &visited)
            }
        }

        func streamPaths() -> [String] {
            Array(streamsByPath.keys)
        }

        func readStream(path: String) -> Data? {
            let target = path.lowercased()
            guard let match = streamsByPath.first(where: { $0.key.lowercased() == target })?.value else {
                return nil
            }
            if match.streamSize == 0 { return Data() }
            if match.streamSize < miniStreamCutoff && match.objectType != 5 && !miniStreamData.isEmpty {
                let raw = readMiniChain(startSector: match.startSector)
                return raw.prefix(Int(match.streamSize))
            } else {
                let raw = readChain(startSector: match.startSector)
                return raw.prefix(Int(match.streamSize))
            }
        }

        private func walkTree(index: Int, prefix: String, visited: inout Set<Int>) {
            guard index >= 0, index < entries.count, visited.insert(index).inserted else { return }
            let entry = entries[index]
            if entry.leftSibling != HWPBinaryParser.freeSect {
                walkTree(index: Int(entry.leftSibling), prefix: prefix, visited: &visited)
            }
            let fullPath = prefix.isEmpty ? entry.name : "\(prefix)/\(entry.name)"
            if entry.objectType == 2 {
                streamsByPath[fullPath] = entry
            } else if entry.objectType == 1, entry.child != HWPBinaryParser.freeSect {
                walkTree(index: Int(entry.child), prefix: fullPath, visited: &visited)
            }
            if entry.rightSibling != HWPBinaryParser.freeSect {
                walkTree(index: Int(entry.rightSibling), prefix: prefix, visited: &visited)
            }
        }

        private func readRawSector(_ sector: UInt32) -> Data? {
            let offset = (Int(sector) + 1) * sectorSize
            guard offset >= 0, offset + sectorSize <= data.count else { return nil }
            return data.subdata(in: offset..<(offset + sectorSize))
        }

        private func readChain(startSector: UInt32) -> Data {
            var out = Data()
            var current = startSector
            var visited = Set<UInt32>()
            while current != HWPBinaryParser.endOfChain
                    && current != HWPBinaryParser.freeSect
                    && Int(current) < fat.count
                    && visited.insert(current).inserted {
                guard let chunk = readRawSector(current) else { break }
                out.append(chunk)
                current = fat[Int(current)]
            }
            return out
        }

        private func readMiniChain(startSector: UInt32) -> Data {
            var out = Data()
            var current = startSector
            var visited = Set<UInt32>()
            while current != HWPBinaryParser.endOfChain
                    && current != HWPBinaryParser.freeSect
                    && Int(current) < miniFAT.count
                    && visited.insert(current).inserted {
                let offset = Int(current) * miniSectorSize
                guard offset >= 0, offset + miniSectorSize <= miniStreamData.count else { break }
                out.append(miniStreamData.subdata(in: offset..<(offset + miniSectorSize)))
                current = miniFAT[Int(current)]
            }
            return out
        }
    }
}
