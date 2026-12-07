import SwiftUI
import AppKit
import DocStudioCore

struct PDFEditorView: View {
    @ObservedObject var state: AppState

    private let availableFonts: [(label: String, name: String)] = [
        ("애플 SD 산돌고딕", "AppleSDGothicNeo-Regular"),
        ("애플 명조", "AppleMyungjo"),
        ("Helvetica Neue", "HelveticaNeue"),
        ("Courier New", "CourierNewPSMT")
    ]

    var body: some View {
        VStack(spacing: 0) {
            toolStrip
            Divider()

            HSplitView {
                pageSidebar
                    .frame(minWidth: 168, idealWidth: 185, maxWidth: 240)

                canvasDesk
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                inspectorPanel
                    .frame(minWidth: 230, idealWidth: 256, maxWidth: 300)
            }
        }
        .sheet(isPresented: $state.showSignaturePad) {
            SignaturePadView(state: state)
        }
        .sheet(isPresented: $state.showSplitSheet) {
            PDFSplitSheet(state: state)
        }
    }

    // MARK: - Top Tool Strip

    private var toolStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(PDFTool.allCases) { tool in
                    let isActive = state.activeTool == tool
                    Button {
                        if tool == .signature {
                            state.showSignaturePad = true
                        } else if tool == .image {
                            state.pickImageToInsert()
                        } else {
                            state.activeTool = tool
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: tool.symbolName)
                                .font(.system(size: 13, weight: .medium))
                            Text(tool.title)
                                .font(.system(size: 10))
                        }
                        .frame(minWidth: 46, minHeight: 38)
                        .padding(.horizontal, 4)
                        .background(
                            RoundedRectangle(cornerRadius: 7)
                                .fill(isActive ? Color.accentColor.opacity(0.18) : Color.clear)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 7)
                                .stroke(isActive ? Color.accentColor : Color.clear, lineWidth: 1.2)
                        )
                        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
                    }
                    .buttonStyle(.plain)
                    .help(tool.tooltip)
                }

                Divider().frame(height: 28).padding(.horizontal, 6)

                Group {
                    Button { state.undoPDF() } label: {
                        Image(systemName: "arrow.uturn.backward")
                    }
                    .disabled(!state.canUndo)
                    .help("실행 취소 (⌘Z)")

                    Button { state.redoPDF() } label: {
                        Image(systemName: "arrow.uturn.forward")
                    }
                    .disabled(!state.canRedo)
                    .help("다시 실행 (⇧⌘Z)")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Divider().frame(height: 28).padding(.horizontal, 6)

                Button {
                    state.mergePDFIntoCurrent()
                } label: {
                    Label("PDF 병합", systemImage: "doc.on.doc")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button {
                    state.showSplitSheet = true
                } label: {
                    Label("분할", systemImage: "scissors")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Divider().frame(height: 28).padding(.horizontal, 6)

                HStack(spacing: 4) {
                    Button { state.zoom = max(0.35, state.zoom - 0.15) } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    Text("\(Int((state.zoom * 100).rounded()))%")
                        .font(.caption.monospacedDigit())
                        .frame(width: 42)
                    Button { state.zoom = min(3.0, state.zoom + 0.15) } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    Button("100%") { state.zoom = 1.0 }
                        .font(.caption)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
        }
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Left Page Thumbnail Sidebar

    private var pageSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("페이지 (\(state.pdfPages.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Button {
                    state.addBlankPageAfterCurrent()
                } label: {
                    Image(systemName: "plus")
                }
                .buttonStyle(.borderless)
                .help("현재 페이지 뒤에 빈 페이지 추가")
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)

            Divider()

            ScrollView {
                LazyVStack(spacing: 12) {
                    ForEach(Array(state.pdfPages.enumerated()), id: \.element.id) { idx, item in
                        PDFThumbnailCard(
                            item: item,
                            index: idx,
                            isSelected: idx == state.currentPageIndex,
                            version: state.thumbnailVersion,
                            totalCount: state.pdfPages.count,
                            onSelect: {
                                state.currentPageIndex = idx
                                state.selectedElementID = nil
                            },
                            onMoveUp: { state.movePage(from: idx, offset: -1) },
                            onMoveDown: { state.movePage(from: idx, offset: 1) },
                            onRotateLeft: { state.rotatePage(at: idx, degrees: -90) },
                            onRotateRight: { state.rotatePage(at: idx, degrees: 90) },
                            onDuplicate: { state.duplicatePage(at: idx) },
                            onDelete: { state.deletePage(at: idx) }
                        )
                    }
                }
                .padding(10)
            }
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Center Canvas Desk

    private var canvasDesk: some View {
        VStack(spacing: 0) {
            ScrollView([.horizontal, .vertical]) {
                if let page = state.currentPage {
                    VStack {
                        PDFInteractiveCanvas(state: state, pageItem: page)
                            .frame(
                                width: page.displaySize.width * state.zoom,
                                height: page.displaySize.height * state.zoom
                            )
                            .padding(32)
                    }
                    .frame(minWidth: 500, minHeight: 500)
                } else {
                    Text("표시할 페이지가 없습니다.")
                        .foregroundStyle(.secondary)
                        .padding(40)
                }
            }
            .background(Color(nsColor: .underPageBackgroundColor))

            Divider()

            HStack {
                Label(toolHintText, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                Spacer()
                if !state.pdfPages.isEmpty {
                    HStack(spacing: 6) {
                        Button {
                            if state.currentPageIndex > 0 {
                                state.currentPageIndex -= 1
                                state.selectedElementID = nil
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                        }
                        .disabled(state.currentPageIndex <= 0)

                        Text("\(state.currentPageIndex + 1) / \(state.pdfPages.count)")
                            .font(.caption.monospacedDigit())

                        Button {
                            if state.currentPageIndex < state.pdfPages.count - 1 {
                                state.currentPageIndex += 1
                                state.selectedElementID = nil
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                        }
                        .disabled(state.currentPageIndex >= state.pdfPages.count - 1)
                    }
                    .buttonStyle(.borderless)
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(Color(nsColor: .windowBackgroundColor))
        }
    }

    private var toolHintText: String {
        switch state.activeTool {
        case .select: return "개체를 클릭해 이동/크기 조절, 텍스트는 더블 클릭으로 직접 수정, Delete 키로 삭제"
        case .text: return "페이지 위를 클릭하거나 드래그해 새 텍스트 상자를 추가하세요"
        case .whiteout: return "가리고 싶은 기존 텍스트나 영역 위를 드래그해 화이트아웃으로 덮으세요"
        case .overwriteText: return "기존 텍스트 위를 드래그하면 배경을 가린 뒤 바로 새 텍스트를 덮어쓸 수 있습니다"
        case .highlight: return "강조할 텍스트 위를 드래그해 형광펜을 칠하세요"
        case .pen: return "마우스/트랙패드로 자유롭게 필기하세요"
        case .rectangle, .ellipse, .line, .arrow: return "드래그하여 도형을 그리세요"
        case .signature, .image: return "서명 또는 이미지를 페이지에 배치합니다"
        }
    }

    // MARK: - Right Properties Inspector

    private var inspectorPanel: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let sel = state.selectedOverlay {
                    selectedElementInspector(sel)
                } else {
                    toolDefaultInspector
                }
            }
            .padding(14)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    @ViewBuilder
    private func selectedElementInspector(_ sel: OverlayElement) -> some View {
        HStack {
            Text("선택된 개체 속성")
                .font(.subheadline.weight(.semibold))
            Spacer()
            Text(kindLabel(sel.kind))
                .font(.caption2)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(Color.accentColor.opacity(0.15))
                .clipShape(Capsule())
        }

        if sel.kind == .text {
            VStack(alignment: .leading, spacing: 6) {
                Text("텍스트 내용")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextEditor(text: Binding(
                    get: { state.selectedOverlay?.text ?? "" },
                    set: { val in state.updateSelectedOverlay { $0.text = val } }
                ))
                .font(.body)
                .frame(height: 82)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.gray.opacity(0.3)))
            }

            VStack(alignment: .leading, spacing: 8) {
                Text("글꼴 및 서식")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Picker("글꼴", selection: Binding(
                    get: { state.selectedOverlay?.fontName ?? "AppleSDGothicNeo-Regular" },
                    set: { val in state.updateSelectedOverlay({ $0.fontName = val }, recordUndo: true) }
                )) {
                    ForEach(availableFonts, id: \.name) { f in
                        Text(f.label).tag(f.name)
                    }
                }
                .labelsHidden()

                HStack {
                    Text("크기")
                        .font(.caption)
                    Slider(value: Binding(
                        get: { state.selectedOverlay?.fontSize ?? 14 },
                        set: { val in state.updateSelectedOverlay { $0.fontSize = val } }
                    ), in: 8...64, step: 1)
                    Text("\(Int(sel.fontSize))pt")
                        .font(.caption.monospacedDigit())
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    Toggle("굵게", isOn: Binding(
                        get: { state.selectedOverlay?.isBold ?? false },
                        set: { val in state.updateSelectedOverlay({ $0.isBold = val }, recordUndo: true) }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Toggle("기울임", isOn: Binding(
                        get: { state.selectedOverlay?.isItalic ?? false },
                        set: { val in state.updateSelectedOverlay({ $0.isItalic = val }, recordUndo: true) }
                    ))
                    .toggleStyle(.button)
                    .controlSize(.small)

                    Spacer()

                    Picker("정렬", selection: Binding(
                        get: { state.selectedOverlay?.textAlignment ?? 0 },
                        set: { val in state.updateSelectedOverlay({ $0.textAlignment = val }, recordUndo: true) }
                    )) {
                        Image(systemName: "text.alignleft").tag(0)
                        Image(systemName: "text.aligncenter").tag(1)
                        Image(systemName: "text.alignright").tag(2)
                    }
                    .pickerStyle(.segmented)
                    .labelsHidden()
                    .frame(width: 90)
                }

                ColorPicker("글자 색상", selection: Binding(
                    get: { Color(nsColor: (state.selectedOverlay?.strokeColor ?? .black).nsColor) },
                    set: { col in
                        state.updateSelectedOverlay { $0.strokeColor = CodableColor(nsColor: NSColor(col)) }
                    }
                ))

                Toggle("배경 가리기 (화이트아웃)", isOn: Binding(
                    get: { state.selectedOverlay?.fillColor != nil },
                    set: { on in
                        state.updateSelectedOverlay({ $0.fillColor = on ? state.whiteoutColor : nil }, recordUndo: true)
                    }
                ))
                .font(.caption)

                if sel.fillColor != nil {
                    ColorPicker("배경 색상", selection: Binding(
                        get: { Color(nsColor: (state.selectedOverlay?.fillColor ?? .white).nsColor) },
                        set: { col in
                            state.updateSelectedOverlay { $0.fillColor = CodableColor(nsColor: NSColor(col)) }
                        }
                    ))
                }
            }
        }

        if sel.kind == .whiteout || sel.kind == .highlight {
            ColorPicker(sel.kind == .whiteout ? "가리기 배경색" : "형광펜 색상", selection: Binding(
                get: { Color(nsColor: (state.selectedOverlay?.fillColor ?? .white).nsColor) },
                set: { col in
                    state.updateSelectedOverlay { $0.fillColor = CodableColor(nsColor: NSColor(col)) }
                }
            ))
        }

        if [.freehand, .rectangle, .ellipse, .line, .arrow].contains(sel.kind) {
            ColorPicker("선 색상", selection: Binding(
                get: { Color(nsColor: (state.selectedOverlay?.strokeColor ?? .black).nsColor) },
                set: { col in
                    state.updateSelectedOverlay { $0.strokeColor = CodableColor(nsColor: NSColor(col)) }
                }
            ))

            if sel.kind == .rectangle || sel.kind == .ellipse {
                Toggle("채우기 색상 사용", isOn: Binding(
                    get: { state.selectedOverlay?.fillColor != nil },
                    set: { on in
                        state.updateSelectedOverlay({ $0.fillColor = on ? state.shapeFillColor : nil }, recordUndo: true)
                    }
                ))
                .font(.caption)

                if sel.fillColor != nil {
                    ColorPicker("채우기 색상", selection: Binding(
                        get: { Color(nsColor: (state.selectedOverlay?.fillColor ?? .white).nsColor) },
                        set: { col in
                            state.updateSelectedOverlay { $0.fillColor = CodableColor(nsColor: NSColor(col)) }
                        }
                    ))
                }
            }

            HStack {
                Text("선 굵기")
                    .font(.caption)
                Slider(value: Binding(
                    get: { state.selectedOverlay?.lineWidth ?? 2.0 },
                    set: { val in state.updateSelectedOverlay { $0.lineWidth = val } }
                ), in: 0.5...16, step: 0.5)
                Text(String(format: "%.1f", sel.lineWidth))
                    .font(.caption.monospacedDigit())
                    .frame(width: 28, alignment: .trailing)
            }
        }

        HStack {
            Text("투명도")
                .font(.caption)
            Slider(value: Binding(
                get: { state.selectedOverlay?.opacity ?? 1.0 },
                set: { val in state.updateSelectedOverlay { $0.opacity = val } }
            ), in: 0.1...1.0)
            Text("\(Int((sel.opacity * 100).rounded()))%")
                .font(.caption.monospacedDigit())
                .frame(width: 34, alignment: .trailing)
        }

        Divider()

        VStack(spacing: 8) {
            HStack(spacing: 6) {
                Button { state.bringSelectedToFront() } label: {
                    Label("맨 앞으로", systemImage: "square.3.layers.3d.top.filled")
                        .frame(maxWidth: .infinity)
                }
                Button { state.sendSelectedToBack() } label: {
                    Label("맨 뒤로", systemImage: "square.3.layers.3d.bottom.filled")
                        .frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)

            HStack(spacing: 6) {
                Button { state.duplicateSelectedOverlay() } label: {
                    Label("복제", systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity)
                }
                Button(role: .destructive) { state.deleteSelectedOverlay() } label: {
                    Label("삭제", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
            }
            .controlSize(.small)
        }
    }

    private var toolDefaultInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("도구 기본 설정")
                .font(.subheadline.weight(.semibold))

            // Text defaults
            GroupBox("텍스트 / 덮어쓰기") {
                VStack(alignment: .leading, spacing: 8) {
                    Picker("글꼴", selection: $state.fontName) {
                        ForEach(availableFonts, id: \.name) { f in
                            Text(f.label).tag(f.name)
                        }
                    }
                    .labelsHidden()

                    HStack {
                        Text("크기")
                            .font(.caption)
                        Slider(value: $state.fontSize, in: 8...48, step: 1)
                        Text("\(Int(state.fontSize))pt")
                            .font(.caption.monospacedDigit())
                            .frame(width: 32, alignment: .trailing)
                    }

                    HStack(spacing: 6) {
                        Toggle("굵게", isOn: $state.isBold)
                            .toggleStyle(.button)
                            .controlSize(.small)
                        Toggle("기울임", isOn: $state.isItalic)
                            .toggleStyle(.button)
                            .controlSize(.small)
                    }
                }
                .padding(4)
            }

            // Colors
            GroupBox("색상 및 선") {
                VStack(alignment: .leading, spacing: 8) {
                    ColorPicker("글자 / 선 색상", selection: Binding(
                        get: { Color(nsColor: state.strokeColor.nsColor) },
                        set: { state.strokeColor = CodableColor(nsColor: NSColor($0)) }
                    ))

                    ColorPicker("화이트아웃 배경색", selection: Binding(
                        get: { Color(nsColor: state.whiteoutColor.nsColor) },
                        set: { state.whiteoutColor = CodableColor(nsColor: NSColor($0)) }
                    ))

                    VStack(alignment: .leading, spacing: 4) {
                        Text("형광펜 색상")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            highlightSwatch(.highlightYellow, "노랑")
                            highlightSwatch(.highlightGreen, "초록")
                            highlightSwatch(.highlightPink, "분홍")
                            highlightSwatch(.highlightBlue, "파랑")
                        }
                    }

                    Toggle("도형 채우기", isOn: $state.useShapeFill)
                        .font(.caption)

                    HStack {
                        Text("선 굵기")
                            .font(.caption)
                        Slider(value: $state.lineWidth, in: 1...12, step: 0.5)
                        Text(String(format: "%.1f", state.lineWidth))
                            .font(.caption.monospacedDigit())
                            .frame(width: 28, alignment: .trailing)
                    }
                }
                .padding(4)
            }

            // Quick page actions
            GroupBox("현재 페이지 작업") {
                VStack(spacing: 6) {
                    HStack(spacing: 6) {
                        Button {
                            state.rotatePage(at: state.currentPageIndex, degrees: -90)
                        } label: {
                            Label("좌 90°", systemImage: "rotate.left")
                                .frame(maxWidth: .infinity)
                        }
                        Button {
                            state.rotatePage(at: state.currentPageIndex, degrees: 90)
                        } label: {
                            Label("우 90°", systemImage: "rotate.right")
                                .frame(maxWidth: .infinity)
                        }
                    }
                    HStack(spacing: 6) {
                        Button {
                            state.addBlankPageAfterCurrent()
                        } label: {
                            Label("빈 페이지", systemImage: "doc.badge.plus")
                                .frame(maxWidth: .infinity)
                        }
                        Button(role: .destructive) {
                            state.deletePage(at: state.currentPageIndex)
                        } label: {
                            Label("페이지 삭제", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                        }
                        .disabled(state.pdfPages.count <= 1)
                    }
                }
                .controlSize(.small)
                .padding(4)
            }
        }
    }

    private func highlightSwatch(_ color: CodableColor, _ title: String) -> some View {
        let active = state.highlightColor == color
        return Circle()
            .fill(Color(nsColor: color.nsColor).opacity(0.95))
            .frame(width: 20, height: 20)
            .overlay(
                Circle().stroke(active ? Color.accentColor : Color.gray.opacity(0.3), lineWidth: active ? 2.5 : 1)
            )
            .onTapGesture { state.highlightColor = color }
            .help(title)
    }

    private func kindLabel(_ kind: OverlayKind) -> String {
        switch kind {
        case .whiteout: return "화이트아웃"
        case .text: return "텍스트"
        case .highlight: return "형광펜"
        case .freehand: return "필기"
        case .rectangle: return "사각형"
        case .ellipse: return "원"
        case .line: return "직선"
        case .arrow: return "화살표"
        case .image: return "이미지/서명"
        }
    }
}

private struct PDFThumbnailCard: View {
    let item: PDFPageItem
    let index: Int
    let isSelected: Bool
    let version: Int
    let totalCount: Int
    let onSelect: () -> Void
    let onMoveUp: () -> Void
    let onMoveDown: () -> Void
    let onRotateLeft: () -> Void
    let onRotateRight: () -> Void
    let onDuplicate: () -> Void
    let onDelete: () -> Void

    @ViewState private var thumb: NSImage? = nil

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img = thumb {
                        Image(nsImage: img)
                            .resizable()
                            .scaledToFit()
                    } else {
                        Rectangle().fill(Color.white)
                    }
                }
                .frame(maxWidth: 132, maxHeight: 170)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isSelected ? Color.accentColor : Color.gray.opacity(0.25), lineWidth: isSelected ? 2.5 : 1)
                )

                if !item.overlays.isEmpty {
                    Text("\(item.overlays.count)")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 2)
                        .background(Color.accentColor)
                        .clipShape(Capsule())
                        .padding(4)
                }
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)

            HStack(spacing: 4) {
                Text("\(index + 1)")
                    .font(.caption2.monospacedDigit().weight(isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? Color.accentColor : .secondary)

                Spacer()

                Button(action: onMoveUp) { Image(systemName: "arrow.up") }
                    .disabled(index == 0)
                    .help("페이지 위로 이동")
                Button(action: onMoveDown) { Image(systemName: "arrow.down") }
                    .disabled(index >= totalCount - 1)
                    .help("페이지 아래로 이동")
                Button(action: onRotateRight) { Image(systemName: "rotate.right") }
                    .help("90° 회전")
                Button(action: onDelete) { Image(systemName: "trash") }
                    .disabled(totalCount <= 1)
                    .help("페이지 삭제")
            }
            .buttonStyle(.borderless)
            .font(.system(size: 10))
            .padding(.horizontal, 6)
        }
        .padding(6)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? Color.accentColor.opacity(0.08) : Color.clear)
        )
        .contextMenu {
            Button("왼쪽 90° 회전", action: onRotateLeft)
            Button("오른쪽 90° 회전", action: onRotateRight)
            Divider()
            Button("위로 이동", action: onMoveUp).disabled(index == 0)
            Button("아래로 이동", action: onMoveDown).disabled(index >= totalCount - 1)
            Button("페이지 복제", action: onDuplicate)
            Divider()
            Button("페이지 삭제", role: .destructive, action: onDelete).disabled(totalCount <= 1)
        }
        .onAppear { regenerateThumb() }
        .onChange(of: version) { _ in regenerateThumb() }
    }

    private func regenerateThumb() {
        let maxDim = max(item.displaySize.width, item.displaySize.height, 1)
        let scale = min(0.32, 220 / maxDim)
        thumb = PDFEngine.renderPageImage(item: item, scale: scale)
    }
}
