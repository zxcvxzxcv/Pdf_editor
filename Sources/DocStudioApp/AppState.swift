import Foundation
import SwiftUI
import AppKit
import PDFKit
import UniformTypeIdentifiers
import DocStudioCore

final class StateBox<Value>: ObservableObject {
    @Published var value: Value
    init(_ value: Value) { self.value = value }
}

/// Macro-free SwiftUI local state property wrapper compatible with Apple Command Line Tools.
@propertyWrapper
struct ViewState<Value>: DynamicProperty {
    @StateObject private var box: StateBox<Value>

    init(wrappedValue: Value) {
        _box = StateObject(wrappedValue: StateBox(wrappedValue))
    }

    var wrappedValue: Value {
        get { box.value }
        nonmutating set { box.value = newValue }
    }

    var projectedValue: Binding<Value> {
        Binding(
            get: { box.value },
            set: { box.value = $0 }
        )
    }
}

public enum WorkspaceMode: Equatable {
    case welcome
    case pdf
    case hwpx
    case hwp
}

struct PDFUndoSnapshot {
    let pages: [PDFPageItem]
    let currentPageIndex: Int
    let selectedElementID: UUID?
}

@MainActor
final class AppState: ObservableObject {
    @Published var mode: WorkspaceMode = .welcome
    @Published var currentFileURL: URL? = nil
    @Published var documentTitle: String = "DocStudio"
    @Published var isDirty: Bool = false

    // MARK: - PDF State
    @Published var pdfPages: [PDFPageItem] = []
    @Published var currentPageIndex: Int = 0
    @Published var selectedElementID: UUID? = nil
    @Published var activeTool: PDFTool = .select
    @Published var zoom: CGFloat = 1.0
    @Published var thumbnailVersion: Int = 0

    // Tool styling defaults
    @Published var strokeColor: CodableColor = .black
    @Published var shapeFillColor: CodableColor = CodableColor(red: 0.93, green: 0.96, blue: 1.0, alpha: 0.35)
    @Published var useShapeFill: Bool = false
    @Published var whiteoutColor: CodableColor = .white
    @Published var highlightColor: CodableColor = .highlightYellow
    @Published var fontName: String = "AppleSDGothicNeo-Regular"
    @Published var fontSize: CGFloat = 14
    @Published var isBold: Bool = false
    @Published var isItalic: Bool = false
    @Published var textAlignment: Int = 0
    @Published var lineWidth: CGFloat = 2.0
    @Published var opacity: CGFloat = 1.0

    // Pending stamp placement
    @Published var savedSignatures: [SavedSignature] = []
    @Published var pendingStampData: Data? = nil
    @Published var pendingStampIsSignature: Bool = false

    // Undo / Redo for PDF
    private var undoStack: [PDFUndoSnapshot] = []
    private var redoStack: [PDFUndoSnapshot] = []
    var canUndo: Bool { !undoStack.isEmpty }
    var canRedo: Bool { !redoStack.isEmpty }

    // MARK: - HWPX / HWP State
    @Published var hwpxDoc: HWPXDocument? = nil
    @Published var hwpxRevision: Int = 0
    @Published var hwpDoc: HWPDocument? = nil

    // MARK: - UI Sheets & Notifications
    @Published var showSignaturePad: Bool = false
    @Published var showSplitSheet: Bool = false
    @Published var showFindReplace: Bool = false
    @Published var errorMessage: String? = nil
    @Published var statusToast: String? = nil

    private var toastTask: Task<Void, Never>?

    init() {
        self.savedSignatures = SignatureStore.load()
    }

    func showToast(_ message: String) {
        statusToast = message
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 2_600_000_000)
            if !Task.isCancelled {
                self.statusToast = nil
            }
        }
    }

    // MARK: - Open / Create Files

    func openFileDialog() {
        let panel = NSOpenPanel()
        panel.title = "문서 열기 (PDF, HWPX, HWP)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = false
        var types: [UTType] = [.pdf]
        if let hwpx = UTType(filenameExtension: "hwpx") { types.append(hwpx) }
        if let hwp = UTType(filenameExtension: "hwp") { types.append(hwp) }
        panel.allowedContentTypes = types

        if panel.runModal() == .OK, let url = panel.url {
            openURL(url)
        }
    }

    func openURL(_ url: URL) {
        let ext = url.pathExtension.lowercased()
        do {
            switch ext {
            case "pdf":
                let pages = try PDFEngine.loadPages(from: url)
                guard !pages.isEmpty else {
                    throw DocStudioError.invalidFormat("페이지가 없는 PDF 파일입니다.")
                }
                self.pdfPages = pages
                self.currentPageIndex = 0
                self.selectedElementID = nil
                self.activeTool = .select
                self.zoom = 1.0
                self.undoStack.removeAll()
                self.redoStack.removeAll()
                self.hwpxDoc = nil
                self.hwpDoc = nil
                self.currentFileURL = url
                self.documentTitle = url.lastPathComponent
                self.isDirty = false
                self.thumbnailVersion += 1
                self.mode = .pdf
                showToast("PDF 불러오기 완료 (\(pages.count)페이지)")

            case "hwpx":
                let doc = try HWPXDocument(url: url)
                self.hwpxDoc = doc
                self.hwpxRevision += 1
                self.hwpDoc = nil
                self.pdfPages = []
                self.currentFileURL = url
                self.documentTitle = url.lastPathComponent
                self.isDirty = false
                self.mode = .hwpx
                showToast("HWPX 불러오기 완료 (문단 \(doc.paragraphCount), 표 \(doc.tableCount))")

            case "hwp":
                let doc = try HWPBinaryParser.parse(url: url)
                self.hwpDoc = doc
                self.hwpxDoc = nil
                self.pdfPages = []
                self.currentFileURL = url
                self.documentTitle = url.lastPathComponent
                self.isDirty = false
                self.mode = .hwp
                showToast("HWP 파일 열기 완료 (버전 \(doc.versionString))")

            default:
                throw DocStudioError.invalidFormat(".\(ext) 형식은 지원하지 않습니다. PDF, HWPX, HWP 파일을 열어주세요.")
            }
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    func createNewPDF() {
        let blank = PDFPageItem(page: PDFEngine.createBlankPage())
        self.pdfPages = [blank]
        self.currentPageIndex = 0
        self.selectedElementID = nil
        self.activeTool = .text
        self.zoom = 1.0
        self.undoStack.removeAll()
        self.redoStack.removeAll()
        self.hwpxDoc = nil
        self.hwpDoc = nil
        self.currentFileURL = nil
        self.documentTitle = "새 문서.pdf"
        self.isDirty = true
        self.thumbnailVersion += 1
        self.mode = .pdf
    }

    func createNewHWPX() {
        do {
            let doc = try HWPXDocument(
                title: "새 한글 문서.hwpx",
                initialParagraphs: [
                    "문서 제목을 입력하세요",
                    "여기에 본문 내용을 자유롭게 작성할 수 있습니다. 상단 도구 모음에서 문단이나 표를 추가하고, 저장하거나 PDF로 내보낼 수 있습니다."
                ],
                initialTables: [
                    [
                        ["항목", "내용", "비고"],
                        ["예시 1", "표 셀을 클릭해 바로 수정하세요", ""],
                        ["예시 2", "행 추가/삭제도 지원합니다", ""]
                    ]
                ]
            )
            self.hwpxDoc = doc
            self.hwpxRevision += 1
            self.hwpDoc = nil
            self.pdfPages = []
            self.currentFileURL = nil
            self.documentTitle = doc.title
            self.isDirty = true
            self.mode = .hwpx
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    func mergeMultiplePDFsFromWelcome() {
        let panel = NSOpenPanel()
        panel.title = "병합할 PDF 파일 선택 (여러 개 선택)"
        panel.canChooseFiles = true
        panel.canChooseDirectories = false
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        do {
            var combined: [PDFPageItem] = []
            for url in panel.urls {
                let pages = try PDFEngine.loadPages(from: url)
                combined.append(contentsOf: pages)
            }
            guard !combined.isEmpty else { return }
            self.pdfPages = combined
            self.currentPageIndex = 0
            self.selectedElementID = nil
            self.activeTool = .select
            self.zoom = 1.0
            self.undoStack.removeAll()
            self.redoStack.removeAll()
            self.currentFileURL = nil
            self.documentTitle = "병합된 문서.pdf"
            self.isDirty = true
            self.thumbnailVersion += 1
            self.mode = .pdf
            showToast("\(panel.urls.count)개 PDF 병합 완료 (총 \(combined.count)페이지)")
        } catch {
            self.errorMessage = error.localizedDescription
        }
    }

    // MARK: - Save & Export

    func saveDocument() {
        switch mode {
        case .pdf:
            if let url = currentFileURL, url.pathExtension.lowercased() == "pdf" {
                do {
                    try PDFEngine.exportPDF(pages: pdfPages, to: url)
                    isDirty = false
                    showToast("PDF 저장 완료: \(url.lastPathComponent)")
                } catch {
                    errorMessage = error.localizedDescription
                }
            } else {
                saveDocumentAs()
            }

        case .hwpx:
            guard let doc = hwpxDoc else { return }
            if let url = currentFileURL, url.pathExtension.lowercased() == "hwpx" {
                do {
                    try doc.save(to: url)
                    isDirty = false
                    showToast("HWPX 저장 완료: \(url.lastPathComponent)")
                } catch {
                    errorMessage = error.localizedDescription
                }
            } else {
                saveDocumentAs()
            }

        case .hwp:
            exportCurrentHWPToPDF()

        case .welcome:
            break
        }
    }

    func saveDocumentAs() {
        switch mode {
        case .pdf:
            let panel = NSSavePanel()
            panel.title = "PDF 다른 이름으로 저장"
            panel.allowedContentTypes = [.pdf]
            panel.nameFieldStringValue = documentTitle.hasSuffix(".pdf") ? documentTitle : "\(documentTitle).pdf"
            if panel.runModal() == .OK, let url = panel.url {
                do {
                    try PDFEngine.exportPDF(pages: pdfPages, to: url)
                    currentFileURL = url
                    documentTitle = url.lastPathComponent
                    isDirty = false
                    showToast("PDF 저장 완료: \(url.lastPathComponent)")
                } catch {
                    errorMessage = error.localizedDescription
                }
            }

        case .hwpx:
            guard let doc = hwpxDoc else { return }
            let panel = NSSavePanel()
            panel.title = "HWPX 다른 이름으로 저장"
            if let hwpxType = UTType(filenameExtension: "hwpx") {
                panel.allowedContentTypes = [hwpxType]
            }
            panel.nameFieldStringValue = documentTitle.hasSuffix(".hwpx") ? documentTitle : "\(documentTitle).hwpx"
            if panel.runModal() == .OK, let url = panel.url {
                do {
                    try doc.save(to: url)
                    currentFileURL = url
                    documentTitle = url.lastPathComponent
                    isDirty = false
                    showToast("HWPX 저장 완료: \(url.lastPathComponent)")
                } catch {
                    errorMessage = error.localizedDescription
                }
            }

        default:
            break
        }
    }

    func exportCurrentHWPXToPDF() {
        guard let doc = hwpxDoc else { return }
        let panel = NSSavePanel()
        panel.title = "HWPX를 PDF로 내보내기"
        panel.allowedContentTypes = [.pdf]
        let base = (documentTitle as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base).pdf"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try DocumentExporter.exportHWPX(doc, to: url)
                showToast("PDF 내보내기 완료: \(url.lastPathComponent)")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func exportCurrentHWPToPDF() {
        guard let doc = hwpDoc else { return }
        let panel = NSSavePanel()
        panel.title = "HWP를 PDF로 내보내기"
        panel.allowedContentTypes = [.pdf]
        let base = (documentTitle as NSString).deletingPathExtension
        panel.nameFieldStringValue = "\(base).pdf"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try DocumentExporter.exportHWP(doc, to: url)
                showToast("PDF 내보내기 완료: \(url.lastPathComponent)")
            } catch {
                errorMessage = error.localizedDescription
            }
        }
    }

    func convertCurrentHWPToHWPX() {
        guard let doc = hwpDoc else { return }
        do {
            let converted = try doc.toHWPXDocument()
            self.hwpxDoc = converted
            self.hwpxRevision += 1
            self.hwpDoc = nil
            self.currentFileURL = nil
            self.documentTitle = converted.title
            self.isDirty = true
            self.mode = .hwpx
            showToast("HWPX로 변환 완료! 이제 자유롭게 편집 후 저장할 수 있습니다.")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    // MARK: - PDF Page Operations

    func pushPDFUndo() {
        let snapshot = PDFUndoSnapshot(
            pages: pdfPages.map { item in
                let copyPage = (item.page.copy() as? PDFPage) ?? item.page
                return PDFPageItem(id: item.id, page: copyPage, overlays: item.overlays)
            },
            currentPageIndex: currentPageIndex,
            selectedElementID: selectedElementID
        )
        undoStack.append(snapshot)
        if undoStack.count > 40 { undoStack.removeFirst() }
        redoStack.removeAll()
        isDirty = true
    }

    func undoPDF() {
        guard let prev = undoStack.popLast() else { return }
        let current = PDFUndoSnapshot(pages: pdfPages, currentPageIndex: currentPageIndex, selectedElementID: selectedElementID)
        redoStack.append(current)
        pdfPages = prev.pages
        currentPageIndex = min(prev.currentPageIndex, max(0, pdfPages.count - 1))
        selectedElementID = prev.selectedElementID
        thumbnailVersion += 1
    }

    func redoPDF() {
        guard let next = redoStack.popLast() else { return }
        let current = PDFUndoSnapshot(pages: pdfPages, currentPageIndex: currentPageIndex, selectedElementID: selectedElementID)
        undoStack.append(current)
        pdfPages = next.pages
        currentPageIndex = min(next.currentPageIndex, max(0, pdfPages.count - 1))
        selectedElementID = next.selectedElementID
        thumbnailVersion += 1
    }

    func mergePDFIntoCurrent() {
        let panel = NSOpenPanel()
        panel.title = "현재 PDF에 병합할 파일 선택"
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.allowedContentTypes = [.pdf]

        guard panel.runModal() == .OK, !panel.urls.isEmpty else { return }
        do {
            var newPages: [PDFPageItem] = []
            for url in panel.urls {
                newPages.append(contentsOf: try PDFEngine.loadPages(from: url))
            }
            guard !newPages.isEmpty else { return }
            pushPDFUndo()
            let insertAt = min(currentPageIndex + 1, pdfPages.count)
            pdfPages.insert(contentsOf: newPages, at: insertAt)
            currentPageIndex = insertAt
            thumbnailVersion += 1
            showToast("\(newPages.count)페이지 병합 완료")
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func splitPDF(rangeText: String) {
        do {
            let indices = try PDFEngine.parsePageRange(rangeText, totalPages: pdfPages.count)
            let selectedPages = indices.map { pdfPages[$0] }

            let panel = NSSavePanel()
            panel.title = "분할된 PDF 저장"
            panel.allowedContentTypes = [.pdf]
            let base = (documentTitle as NSString).deletingPathExtension
            panel.nameFieldStringValue = "\(base)_분할.pdf"

            if panel.runModal() == .OK, let url = panel.url {
                try PDFEngine.exportPDF(pages: selectedPages, to: url)
                showToast("\(selectedPages.count)페이지 분할 저장 완료")
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func rotatePage(at index: Int, degrees: Int) {
        guard index >= 0, index < pdfPages.count else { return }
        pushPDFUndo()
        let oldSize = pdfPages[index].displaySize
        let newRot = (pdfPages[index].page.rotation + degrees + 360) % 360
        pdfPages[index].page.rotation = newRot
        let _ = oldSize
        thumbnailVersion += 1
    }

    func movePage(from index: Int, offset: Int) {
        let target = index + offset
        guard index >= 0, index < pdfPages.count, target >= 0, target < pdfPages.count else { return }
        pushPDFUndo()
        let item = pdfPages.remove(at: index)
        pdfPages.insert(item, at: target)
        currentPageIndex = target
        thumbnailVersion += 1
    }

    func deletePage(at index: Int) {
        guard pdfPages.count > 1, index >= 0, index < pdfPages.count else {
            showToast("최소 1개의 페이지는 남아 있어야 합니다.")
            return
        }
        pushPDFUndo()
        pdfPages.remove(at: index)
        currentPageIndex = min(currentPageIndex, pdfPages.count - 1)
        selectedElementID = nil
        thumbnailVersion += 1
    }

    func addBlankPageAfterCurrent() {
        pushPDFUndo()
        let size = pdfPages.indices.contains(currentPageIndex) ? pdfPages[currentPageIndex].displaySize : PDFEngine.a4Size
        let blank = PDFPageItem(page: PDFEngine.createBlankPage(size: size))
        let insertIdx = min(currentPageIndex + 1, pdfPages.count)
        pdfPages.insert(blank, at: insertIdx)
        currentPageIndex = insertIdx
        selectedElementID = nil
        thumbnailVersion += 1
        showToast("빈 페이지 추가됨")
    }

    func duplicatePage(at index: Int) {
        guard index >= 0, index < pdfPages.count else { return }
        pushPDFUndo()
        let orig = pdfPages[index]
        let copyPage = (orig.page.copy() as? PDFPage) ?? orig.page
        let copiedOverlays = orig.overlays.map { el -> OverlayElement in
            var c = el
            c.id = UUID()
            return c
        }
        let dup = PDFPageItem(page: copyPage, overlays: copiedOverlays)
        pdfPages.insert(dup, at: index + 1)
        currentPageIndex = index + 1
        thumbnailVersion += 1
    }

    // MARK: - PDF Overlay Operations

    var currentPage: PDFPageItem? {
        pdfPages.indices.contains(currentPageIndex) ? pdfPages[currentPageIndex] : nil
    }

    var selectedOverlay: OverlayElement? {
        guard let id = selectedElementID,
              pdfPages.indices.contains(currentPageIndex) else { return nil }
        return pdfPages[currentPageIndex].overlays.first(where: { $0.id == id })
    }

    func addOverlay(_ element: OverlayElement) {
        guard pdfPages.indices.contains(currentPageIndex) else { return }
        pushPDFUndo()
        pdfPages[currentPageIndex].overlays.append(element)
        selectedElementID = element.id
        thumbnailVersion += 1
    }

    func updateSelectedOverlay(_ mutate: (inout OverlayElement) -> Void, recordUndo: Bool = false) {
        guard let id = selectedElementID,
              pdfPages.indices.contains(currentPageIndex),
              let idx = pdfPages[currentPageIndex].overlays.firstIndex(where: { $0.id == id }) else { return }
        if recordUndo { pushPDFUndo() }
        mutate(&pdfPages[currentPageIndex].overlays[idx])
        isDirty = true
        thumbnailVersion += 1
    }

    func deleteSelectedOverlay() {
        guard let id = selectedElementID,
              pdfPages.indices.contains(currentPageIndex),
              let idx = pdfPages[currentPageIndex].overlays.firstIndex(where: { $0.id == id }) else { return }
        pushPDFUndo()
        pdfPages[currentPageIndex].overlays.remove(at: idx)
        selectedElementID = nil
        thumbnailVersion += 1
    }

    func duplicateSelectedOverlay() {
        guard var el = selectedOverlay else { return }
        el.id = UUID()
        el.translate(dx: 16, dy: 16)
        addOverlay(el)
    }

    func bringSelectedToFront() {
        guard let id = selectedElementID,
              pdfPages.indices.contains(currentPageIndex),
              let idx = pdfPages[currentPageIndex].overlays.firstIndex(where: { $0.id == id }) else { return }
        pushPDFUndo()
        let el = pdfPages[currentPageIndex].overlays.remove(at: idx)
        pdfPages[currentPageIndex].overlays.append(el)
        thumbnailVersion += 1
    }

    func sendSelectedToBack() {
        guard let id = selectedElementID,
              pdfPages.indices.contains(currentPageIndex),
              let idx = pdfPages[currentPageIndex].overlays.firstIndex(where: { $0.id == id }) else { return }
        pushPDFUndo()
        let el = pdfPages[currentPageIndex].overlays.remove(at: idx)
        pdfPages[currentPageIndex].overlays.insert(el, at: 0)
        thumbnailVersion += 1
    }

    // MARK: - Signatures & Images

    func pickImageToInsert() {
        let panel = NSOpenPanel()
        panel.title = "삽입할 이미지 또는 도장 선택"
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = false
        panel.allowedContentTypes = [.png, .jpeg, .tiff, .gif, .bmp]
        guard panel.runModal() == .OK, let url = panel.url,
              let data = try? Data(contentsOf: url) else { return }
        placeImageOnCurrentPage(data: data, isSignature: false)
    }

    func placeImageOnCurrentPage(data: Data, isSignature: Bool) {
        guard let page = currentPage, let img = NSImage(data: data) else { return }
        let pageSize = page.displaySize
        let maxW: CGFloat = isSignature ? 180 : 220
        let aspect = img.size.height > 0 ? img.size.width / img.size.height : 2.0
        let w = min(maxW, max(60, img.size.width))
        let h = w / max(0.2, aspect)
        let rect = CGRect(
            x: (pageSize.width - w) * 0.5,
            y: (pageSize.height - h) * 0.5,
            width: w,
            height: h
        )
        let el = OverlayElement(
            kind: .image,
            rect: rect,
            opacity: 1.0,
            imageData: data,
            isSignature: isSignature
        )
        addOverlay(el)
        activeTool = .select
        showToast(isSignature ? "서명이 페이지 중앙에 배치되었습니다. 드래그해 위치를 조절하세요." : "이미지가 삽입되었습니다.")
    }

    func addSavedSignature(name: String, pngData: Data) {
        let item = SavedSignature(name: name.isEmpty ? "내 서명" : name, pngData: pngData)
        savedSignatures.insert(item, at: 0)
        SignatureStore.save(savedSignatures)
    }

    func deleteSavedSignature(_ id: UUID) {
        savedSignatures.removeAll { $0.id == id }
        SignatureStore.save(savedSignatures)
    }

    // MARK: - HWPX Helpers

    func mutateHWPX(_ block: (HWPXDocument) -> Void) {
        guard let doc = hwpxDoc else { return }
        block(doc)
        hwpxRevision += 1
        isDirty = true
    }
}
