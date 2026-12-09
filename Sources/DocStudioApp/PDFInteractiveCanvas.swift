import SwiftUI
import AppKit
import PDFKit
import DocStudioCore

struct PDFInteractiveCanvas: NSViewRepresentable {
    @ObservedObject var state: AppState
    let pageItem: PDFPageItem

    func makeNSView(context: Context) -> PDFCanvasNSView {
        let view = PDFCanvasNSView()
        view.configure(state: state, pageItem: pageItem)
        return view
    }

    func updateNSView(_ nsView: PDFCanvasNSView, context: Context) {
        nsView.configure(state: state, pageItem: pageItem)
        nsView.needsDisplay = true
    }
}

final class PDFCanvasNSView: NSView, NSTextViewDelegate {
    private weak var appState: AppState?
    private var pageItem: PDFPageItem?
    private var zoom: CGFloat = 1.0

    // Interaction state
    private enum DragMode {
        case none
        case creating
        case moving(initialRect: CGRect, initialPoints: [CodablePoint], startPoint: CGPoint, pushedUndo: Bool)
        case resizing(handleIndex: Int, initialRect: CGRect, startPoint: CGPoint, pushedUndo: Bool)
    }

    private var dragMode: DragMode = .none
    private var draftElement: OverlayElement? = nil
    private var dragStartPagePoint: CGPoint = .zero

    // Inline text editor for double-clicking or creating text overlays
    private var inlineScrollView: NSScrollView?
    private var inlineTextView: NSTextView?
    private var editingElementID: UUID?

    override var isFlipped: Bool { true }
    override var acceptsFirstResponder: Bool { true }

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        layer?.shadowColor = NSColor.black.cgColor
        layer?.shadowOpacity = 0.16
        layer?.shadowRadius = 10
        layer?.shadowOffset = CGSize(width: 0, height: -2)
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    @MainActor
    func configure(state: AppState, pageItem: PDFPageItem) {
        self.appState = state
        let pageChanged = self.pageItem?.id != pageItem.id
        self.pageItem = pageItem
        self.zoom = state.zoom

        if pageChanged {
            commitInlineEditing()
        }

        let targetSize = CGSize(
            width: pageItem.displaySize.width * zoom,
            height: pageItem.displaySize.height * zoom
        )
        if abs(frame.size.width - targetSize.width) > 0.5 || abs(frame.size.height - targetSize.height) > 0.5 {
            setFrameSize(targetSize)
            invalidateIntrinsicContentSize()
        }
    }

    override var intrinsicContentSize: NSSize {
        guard let item = pageItem else { return NSSize(width: 595, height: 842) }
        return NSSize(width: item.displaySize.width * zoom, height: item.displaySize.height * zoom)
    }

    // MARK: - Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext,
              let item = pageItem else { return }

        let pageSize = item.displaySize

        // 1. Crisp white paper background
        ctx.saveGState()
        ctx.setFillColor(NSColor.white.cgColor)
        ctx.fill(bounds)
        ctx.restoreGState()

        // 2. Render underlying PDF page at full vector quality
        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        ctx.translateBy(x: 0, y: pageSize.height)
        ctx.scaleBy(x: 1, y: -1)
        item.page.draw(with: .mediaBox, to: ctx)
        ctx.restoreGState()

        // 3. Render overlays in top-left PDF coordinates
        ctx.saveGState()
        ctx.scaleBy(x: zoom, y: zoom)
        let selectedID = MainActor.assumeIsolated { appState?.selectedElementID }
        // Hide the element currently being edited inline so text doesn't double-render
        let visibleOverlays = item.overlays.filter { $0.id != editingElementID }
        PDFEngine.drawOverlays(visibleOverlays, in: ctx, selectedID: selectedID)

        if let draft = draftElement {
            PDFEngine.drawElement(draft, in: ctx)
            PDFEngine.drawSelectionFrame(for: draft.rect, in: ctx)
        }
        ctx.restoreGState()
    }

    // MARK: - Coordinate Conversion

    private func pagePoint(from event: NSEvent) -> CGPoint {
        let local = convert(event.locationInWindow, from: nil)
        return CGPoint(x: local.x / max(0.1, zoom), y: local.y / max(0.1, zoom))
    }

    // MARK: - Mouse Events

    override func mouseDown(with event: NSEvent) {
        window?.makeFirstResponder(self)
        commitInlineEditing()

        guard let state = appState, let item = pageItem else { return }
        let pt = pagePoint(from: event)
        dragStartPagePoint = pt

        let tool = MainActor.assumeIsolated { state.activeTool }

        switch tool {
        case .select:
            let selectedID = MainActor.assumeIsolated { state.selectedElementID }
            // 1. Check resize handles on currently selected element
            if let selID = selectedID,
               let sel = item.overlays.first(where: { $0.id == selID }),
               let handleIdx = hitTestHandle(at: pt, rect: sel.rect) {
                dragMode = .resizing(handleIndex: handleIdx, initialRect: sel.rect, startPoint: pt, pushedUndo: false)
                return
            }

            // 2. Check hit on overlays (top-most first)
            if let hit = hitTestOverlay(at: pt, in: item.overlays) {
                MainActor.assumeIsolated { state.selectedElementID = hit.id }
                if event.clickCount == 2 && hit.kind == .text {
                    beginInlineEditing(for: hit)
                    dragMode = .none
                } else {
                    dragMode = .moving(initialRect: hit.rect, initialPoints: hit.points, startPoint: pt, pushedUndo: false)
                }
            } else {
                MainActor.assumeIsolated { state.selectedElementID = nil }
                dragMode = .none
            }
            needsDisplay = true

        case .text, .overwriteText:
            let initialRect = CGRect(x: pt.x, y: pt.y, width: 10, height: 10)
            let isOverwrite = (tool == .overwriteText)
            let el = MainActor.assumeIsolated {
                OverlayElement(
                    kind: .text,
                    rect: initialRect,
                    text: "",
                    fontName: state.fontName,
                    fontSize: state.fontSize,
                    isBold: state.isBold,
                    isItalic: state.isItalic,
                    textAlignment: state.textAlignment,
                    strokeColor: state.strokeColor,
                    fillColor: isOverwrite ? state.whiteoutColor : nil,
                    opacity: state.opacity
                )
            }
            draftElement = el
            dragMode = .creating
            needsDisplay = true

        case .whiteout:
            let bg = MainActor.assumeIsolated { state.whiteoutColor }
            draftElement = OverlayElement(
                kind: .whiteout,
                rect: CGRect(origin: pt, size: .zero),
                fillColor: bg,
                opacity: 1.0
            )
            dragMode = .creating
            needsDisplay = true

        case .highlight:
            let hl = MainActor.assumeIsolated { state.highlightColor }
            draftElement = OverlayElement(
                kind: .highlight,
                rect: CGRect(origin: pt, size: .zero),
                fillColor: hl,
                opacity: 1.0
            )
            dragMode = .creating
            needsDisplay = true

        case .pen:
            let el = MainActor.assumeIsolated {
                OverlayElement(
                    kind: .freehand,
                    rect: CGRect(x: pt.x, y: pt.y, width: 1, height: 1),
                    strokeColor: state.strokeColor,
                    lineWidth: state.lineWidth,
                    opacity: state.opacity,
                    points: [CodablePoint(pt)]
                )
            }
            draftElement = el
            dragMode = .creating
            needsDisplay = true

        case .rectangle, .ellipse:
            let kind: OverlayKind = (tool == .rectangle) ? .rectangle : .ellipse
            let el = MainActor.assumeIsolated {
                OverlayElement(
                    kind: kind,
                    rect: CGRect(origin: pt, size: .zero),
                    strokeColor: state.strokeColor,
                    fillColor: state.useShapeFill ? state.shapeFillColor : nil,
                    lineWidth: state.lineWidth,
                    opacity: state.opacity
                )
            }
            draftElement = el
            dragMode = .creating
            needsDisplay = true

        case .line, .arrow:
            let kind: OverlayKind = (tool == .line) ? .line : .arrow
            let el = MainActor.assumeIsolated {
                OverlayElement(
                    kind: kind,
                    rect: CGRect(origin: pt, size: .zero),
                    strokeColor: state.strokeColor,
                    lineWidth: state.lineWidth,
                    opacity: state.opacity,
                    points: [CodablePoint(pt), CodablePoint(pt)]
                )
            }
            draftElement = el
            dragMode = .creating
            needsDisplay = true

        case .signature:
            MainActor.assumeIsolated {
                state.showSignaturePad = true
            }

        case .image:
            MainActor.assumeIsolated {
                state.pickImageToInsert()
            }
        }
    }

    override func mouseDragged(with event: NSEvent) {
        guard let state = appState else { return }
        let pt = pagePoint(from: event)

        switch dragMode {
        case .none:
            return

        case .creating:
            guard var draft = draftElement else { return }
            switch draft.kind {
            case .freehand:
                draft.points.append(CodablePoint(pt))
                draft.rect = boundingRect(of: draft.points, padding: max(4, draft.lineWidth))
            case .line, .arrow:
                draft.points = [CodablePoint(dragStartPagePoint), CodablePoint(pt)]
                draft.rect = boundingRect(of: draft.points, padding: max(6, draft.lineWidth * 2))
            default:
                draft.rect = normalizedRect(from: dragStartPagePoint, to: pt)
            }
            draftElement = draft
            needsDisplay = true

        case .moving(let initialRect, let initialPoints, let startPoint, let pushedUndo):
            let dx = pt.x - startPoint.x
            let dy = pt.y - startPoint.y
            if !pushedUndo {
                MainActor.assumeIsolated { state.pushPDFUndo() }
                dragMode = .moving(initialRect: initialRect, initialPoints: initialPoints, startPoint: startPoint, pushedUndo: true)
            }
            MainActor.assumeIsolated {
                state.updateSelectedOverlay({ el in
                    el.rect = initialRect.offsetBy(dx: dx, dy: dy)
                    if !initialPoints.isEmpty {
                        el.points = initialPoints.map { CodablePoint(x: $0.x + dx, y: $0.y + dy) }
                    }
                }, recordUndo: false)
                self.pageItem = state.currentPage
            }
            needsDisplay = true

        case .resizing(let handleIdx, let initialRect, let startPoint, let pushedUndo):
            let dx = pt.x - startPoint.x
            let dy = pt.y - startPoint.y
            if !pushedUndo {
                MainActor.assumeIsolated { state.pushPDFUndo() }
                dragMode = .resizing(handleIndex: handleIdx, initialRect: initialRect, startPoint: startPoint, pushedUndo: true)
            }
            let newRect = computeResizedRect(initial: initialRect, handleIndex: handleIdx, dx: dx, dy: dy)
            MainActor.assumeIsolated {
                state.updateSelectedOverlay({ el in
                    el.resize(to: newRect)
                }, recordUndo: false)
                self.pageItem = state.currentPage
            }
            needsDisplay = true
        }
    }

    override func mouseUp(with event: NSEvent) {
        guard let state = appState else { return }

        if case .creating = dragMode, var draft = draftElement {
            draftElement = nil
            dragMode = .none

            switch draft.kind {
            case .text:
                // If user just clicked (tiny drag), give a convenient default text box size
                if draft.rect.width < 24 || draft.rect.height < 18 {
                    let defaultW: CGFloat = 180
                    let defaultH: CGFloat = max(28, draft.fontSize * 1.9)
                    draft.rect = CGRect(x: dragStartPagePoint.x, y: dragStartPagePoint.y, width: defaultW, height: defaultH)
                }
                draft.text = draft.fillColor != nil ? "새 텍스트 입력" : "텍스트 입력"
                MainActor.assumeIsolated {
                    state.addOverlay(draft)
                    self.pageItem = state.currentPage
                }
                beginInlineEditing(for: draft)

            case .whiteout, .highlight, .rectangle, .ellipse:
                if draft.rect.width >= 4 && draft.rect.height >= 4 {
                    MainActor.assumeIsolated {
                        state.addOverlay(draft)
                        self.pageItem = state.currentPage
                    }
                }

            case .freehand:
                if draft.points.count >= 2 {
                    MainActor.assumeIsolated {
                        state.addOverlay(draft)
                        self.pageItem = state.currentPage
                    }
                }

            case .line, .arrow:
                if draft.points.count >= 2 {
                    let p0 = draft.points[0].cgPoint
                    let p1 = draft.points[1].cgPoint
                    if hypot(p1.x - p0.x, p1.y - p0.y) >= 4 {
                        MainActor.assumeIsolated {
                            state.addOverlay(draft)
                            self.pageItem = state.currentPage
                        }
                    }
                }

            case .image:
                break
            }
            needsDisplay = true
        } else {
            dragMode = .none
        }
    }

    override func keyDown(with event: NSEvent) {
        guard let state = appState else {
            super.keyDown(with: event)
            return
        }
        // Delete / Backspace removes selected overlay
        if event.keyCode == 51 || event.keyCode == 117 {
            MainActor.assumeIsolated {
                if state.selectedElementID != nil {
                    state.deleteSelectedOverlay()
                    self.pageItem = state.currentPage
                }
            }
            needsDisplay = true
            return
        }
        if event.keyCode == 53 { // Escape
            MainActor.assumeIsolated {
                state.selectedElementID = nil
                state.activeTool = .select
            }
            needsDisplay = true
            return
        }

        // Arrow-key nudging for selected overlay (1pt, or 10pt with Shift)
        let step: CGFloat = event.modifierFlags.contains(.shift) ? 10.0 : 1.0
        var nudge: CGPoint? = nil
        switch event.keyCode {
        case 123: nudge = CGPoint(x: -step, y: 0) // Left
        case 124: nudge = CGPoint(x: step, y: 0)  // Right
        case 125: nudge = CGPoint(x: 0, y: step)  // Down (flipped coords)
        case 126: nudge = CGPoint(x: 0, y: -step) // Up
        default: break
        }
        if let delta = nudge {
            let didNudge = MainActor.assumeIsolated { () -> Bool in
                guard state.selectedElementID != nil else { return false }
                state.updateSelectedOverlay({ el in
                    el.translate(dx: delta.x, dy: delta.y)
                }, recordUndo: true)
                self.pageItem = state.currentPage
                return true
            }
            if didNudge {
                needsDisplay = true
                return
            }
        }

        // Single-key tool shortcuts (when no Cmd/Ctrl/Option modifiers are held)
        let disallowedMods: NSEvent.ModifierFlags = [.command, .control, .option]
        if event.modifierFlags.intersection(disallowedMods).isEmpty,
           let key = event.charactersIgnoringModifiers?.lowercased() {
            let handled = MainActor.assumeIsolated { () -> Bool in
                switch key {
                case "v": state.activeTool = .select; return true
                case "t": state.activeTool = .text; return true
                case "w": state.activeTool = .whiteout; return true
                case "o": state.activeTool = .overwriteText; return true
                case "h": state.activeTool = .highlight; return true
                case "p": state.activeTool = .pen; return true
                case "r": state.activeTool = .rectangle; return true
                case "e": state.activeTool = .ellipse; return true
                case "l": state.activeTool = .line; return true
                case "a": state.activeTool = .arrow; return true
                case "s": state.showSignaturePad = true; return true
                case "i": state.pickImageToInsert(); return true
                default: return false
                }
            }
            if handled {
                return
            }
        }

        super.keyDown(with: event)
    }

    // MARK: - Inline Text Editing

    private func beginInlineEditing(for element: OverlayElement) {
        commitInlineEditing()
        editingElementID = element.id

        let viewRect = CGRect(
            x: element.rect.origin.x * zoom,
            y: element.rect.origin.y * zoom,
            width: max(60, element.rect.width * zoom),
            height: max(26, element.rect.height * zoom)
        )

        let scroll = NSScrollView(frame: viewRect)
        scroll.hasVerticalScroller = false
        scroll.hasHorizontalScroller = false
        scroll.borderType = .lineBorder
        scroll.drawsBackground = element.fillColor != nil
        if let fill = element.fillColor {
            scroll.backgroundColor = fill.nsColor
        }

        let tv = NSTextView(frame: CGRect(origin: .zero, size: viewRect.size))
        tv.isRichText = false
        tv.isEditable = true
        tv.isSelectable = true
        tv.allowsUndo = true
        tv.drawsBackground = element.fillColor != nil
        tv.backgroundColor = element.fillColor?.nsColor ?? NSColor.white.withAlphaComponent(0.85)
        tv.textColor = element.strokeColor.nsColor
        tv.font = PDFEngine.resolveFont(
            name: element.fontName,
            size: element.fontSize * zoom,
            bold: element.isBold,
            italic: element.isItalic
        )
        tv.string = element.text
        tv.delegate = self
        tv.textContainerInset = NSSize(width: 2, height: 2)
        tv.autoresizingMask = [.width, .height]

        scroll.documentView = tv
        addSubview(scroll)

        self.inlineScrollView = scroll
        self.inlineTextView = tv

        window?.makeFirstResponder(tv)
        tv.selectAll(nil)
        needsDisplay = true
    }

    func textDidChange(_ notification: Notification) {
        guard let tv = inlineTextView, let state = appState, let editID = editingElementID else { return }
        let updated = tv.string
        MainActor.assumeIsolated {
            if state.selectedElementID == editID {
                state.updateSelectedOverlay({ el in
                    el.text = updated
                }, recordUndo: false)
                self.pageItem = state.currentPage
            }
        }
    }

    func textDidEndEditing(_ notification: Notification) {
        commitInlineEditing()
    }

    private func commitInlineEditing() {
        guard let editID = editingElementID, let tv = inlineTextView, let state = appState else { return }
        let finalText = tv.string
        MainActor.assumeIsolated {
            if let idx = state.pdfPages.indices.contains(state.currentPageIndex)
                ? state.pdfPages[state.currentPageIndex].overlays.firstIndex(where: { $0.id == editID })
                : nil {
                state.pdfPages[state.currentPageIndex].overlays[idx].text = finalText
                state.thumbnailVersion += 1
                self.pageItem = state.currentPage
            }
        }
        inlineScrollView?.removeFromSuperview()
        inlineScrollView = nil
        inlineTextView = nil
        editingElementID = nil
        needsDisplay = true
    }

    // MARK: - Hit Testing & Geometry

    private func hitTestHandle(at pt: CGPoint, rect: CGRect) -> Int? {
        let handles = PDFEngine.handlePoints(for: rect)
        let tolerance: CGFloat = max(7, 9 / max(0.25, zoom))
        for (idx, h) in handles.enumerated() {
            if abs(pt.x - h.x) <= tolerance && abs(pt.y - h.y) <= tolerance {
                return idx
            }
        }
        return nil
    }

    private func hitTestOverlay(at pt: CGPoint, in overlays: [OverlayElement]) -> OverlayElement? {
        let pad: CGFloat = max(5, 6 / max(0.25, zoom))
        for el in overlays.reversed() {
            switch el.kind {
            case .line, .arrow:
                if el.points.count >= 2 {
                    let d = distanceToSegment(pt, el.points[0].cgPoint, el.points[1].cgPoint)
                    if d <= max(pad, el.lineWidth + 4) { return el }
                }
            case .freehand:
                if el.rect.insetBy(dx: -pad, dy: -pad).contains(pt) {
                    for i in 1..<el.points.count {
                        if distanceToSegment(pt, el.points[i - 1].cgPoint, el.points[i].cgPoint) <= max(pad, el.lineWidth + 4) {
                            return el
                        }
                    }
                }
            default:
                if el.rect.insetBy(dx: -pad, dy: -pad).contains(pt) {
                    return el
                }
            }
        }
        return nil
    }

    private func distanceToSegment(_ p: CGPoint, _ a: CGPoint, _ b: CGPoint) -> CGFloat {
        let dx = b.x - a.x
        let dy = b.y - a.y
        let lenSq = dx * dx + dy * dy
        if lenSq < 0.0001 { return hypot(p.x - a.x, p.y - a.y) }
        let t = max(0, min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / lenSq))
        let proj = CGPoint(x: a.x + t * dx, y: a.y + t * dy)
        return hypot(p.x - proj.x, p.y - proj.y)
    }

    private func normalizedRect(from a: CGPoint, to b: CGPoint) -> CGRect {
        CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(b.x - a.x), height: abs(b.y - a.y))
    }

    private func boundingRect(of points: [CodablePoint], padding: CGFloat) -> CGRect {
        guard let first = points.first else { return .zero }
        var minX = first.x, maxX = first.x, minY = first.y, maxY = first.y
        for p in points {
            minX = min(minX, p.x)
            maxX = max(maxX, p.x)
            minY = min(minY, p.y)
            maxY = max(maxY, p.y)
        }
        return CGRect(
            x: minX - padding,
            y: minY - padding,
            width: max(8, (maxX - minX) + padding * 2),
            height: max(8, (maxY - minY) + padding * 2)
        )
    }

    private func computeResizedRect(initial r: CGRect, handleIndex: Int, dx: CGFloat, dy: CGFloat) -> CGRect {
        var minX = r.minX, minY = r.minY, maxX = r.maxX, maxY = r.maxY
        switch handleIndex {
        case 0: minX += dx; minY += dy
        case 1: minY += dy
        case 2: maxX += dx; minY += dy
        case 3: maxX += dx
        case 4: maxX += dx; maxY += dy
        case 5: maxY += dy
        case 6: minX += dx; maxY += dy
        case 7: minX += dx
        default: break
        }
        let x = min(minX, maxX - 8)
        let y = min(minY, maxY - 8)
        let w = max(8, maxX - minX)
        let h = max(8, maxY - minY)
        return CGRect(x: x, y: y, width: w, height: h)
    }
}
