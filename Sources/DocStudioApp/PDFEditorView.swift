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
            Rectangle().fill(MonoTheme.borderSubtle).frame(height: 1)

            if state.showSearchBar {
                searchBar
                Rectangle().fill(MonoTheme.borderSubtle).frame(height: 1)
            }

            HSplitView {
                pageSidebar
                    .frame(minWidth: 172, idealWidth: 190, maxWidth: 245)

                canvasDesk
                    .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)

                inspectorPanel
                    .frame(minWidth: 236, idealWidth: 262, maxWidth: 308)
            }
        }
        .background(MonoTheme.surfaceWindow)
        .sheet(isPresented: $state.showSignaturePad) {
            SignaturePadView(state: state)
                .tint(MonoTheme.accentSolid)
        }
        .sheet(isPresented: $state.showSplitSheet) {
            PDFSplitSheet(state: state)
                .tint(MonoTheme.accentSolid)
        }
    }

    // MARK: - Top Tool Strip

    private var toolStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 4) {
                ForEach(PDFTool.allCases) { tool in
                    let isActive = state.activeTool == tool
                    ToolChipButton(tool: tool, isActive: isActive) {
                        if tool == .signature {
                            state.showSignaturePad = true
                        } else if tool == .image {
                            state.pickImageToInsert()
                        } else {
                            state.activeTool = tool
                        }
                    }
                }

                Rectangle()
                    .fill(MonoTheme.borderSubtle)
                    .frame(width: 1, height: 26)
                    .padding(.horizontal, 6)

                HStack(spacing: 4) {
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
                .buttonStyle(MonoSecondaryButtonStyle())

                Rectangle()
                    .fill(MonoTheme.borderSubtle)
                    .frame(width: 1, height: 26)
                    .padding(.horizontal, 6)

                HStack(spacing: 4) {
                    Button {
                        state.mergePDFIntoCurrent()
                    } label: {
                        Label("병합", systemImage: "doc.on.doc")
                    }
                    .help("다른 PDF 파일을 현재 문서에 병합")

                    Button {
                        state.showSplitSheet = true
                    } label: {
                        Label("분할", systemImage: "scissors")
                    }
                    .help("페이지 범위를 추출해 새 PDF로 저장")
                }
                .buttonStyle(MonoSecondaryButtonStyle())

                Rectangle()
                    .fill(MonoTheme.borderSubtle)
                    .frame(width: 1, height: 26)
                    .padding(.horizontal, 6)

                HStack(spacing: 4) {
                    Button { state.zoom = max(0.35, state.zoom - 0.15) } label: {
                        Image(systemName: "minus.magnifyingglass")
                    }
                    .help("축소 (⌘-)")

                    Text("\(Int((state.zoom * 100).rounded()))%")
                        .font(.caption.monospacedDigit().weight(.medium))
                        .foregroundStyle(MonoTheme.inkPrimary)
                        .frame(width: 44)

                    Button { state.zoom = min(3.0, state.zoom + 0.15) } label: {
                        Image(systemName: "plus.magnifyingglass")
                    }
                    .help("확대 (⌘+)")

                    Button("100%") { state.zoom = 1.0 }
                        .help("실제 크기 (⌘0)")
                }
                .buttonStyle(MonoSecondaryButtonStyle())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 7)
        }
        .background(MonoTheme.surfaceWindow)
    }

    // MARK: - Search Bar

    private var searchBar: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.caption)
                .foregroundStyle(MonoTheme.inkSecondary)

            TextField("PDF 텍스트 검색...", text: $state.searchQuery)
                .textFieldStyle(.plain)
                .font(.callout)
                .foregroundStyle(MonoTheme.inkPrimary)
                .frame(maxWidth: 260)
                .onSubmit {
                    state.performSearch()
                }
                .onChange(of: state.searchQuery) { _ in
                    state.performSearch()
                }

            if !state.searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                if state.searchMatchedPages.isEmpty {
                    Text("일치 없음")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkTertiary)
                } else {
                    Text("\(state.searchMatchCursor + 1) / \(state.searchMatchedPages.count)페이지 일치")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MonoTheme.inkSecondary)

                    HStack(spacing: 4) {
                        Button { state.jumpToPreviousSearchMatch() } label: {
                            Image(systemName: "chevron.up")
                        }
                        Button { state.jumpToNextSearchMatch() } label: {
                            Image(systemName: "chevron.down")
                        }
                    }
                    .buttonStyle(MonoSecondaryButtonStyle())
                }
            }

            Spacer()

            Button {
                state.showSearchBar = false
                state.searchQuery = ""
                state.searchMatchedPages = []
            } label: {
                Image(systemName: "xmark")
                    .font(.caption)
                    .foregroundStyle(MonoTheme.inkSecondary)
            }
            .buttonStyle(.plain)
            .help("검색 닫기")
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 7)
        .background(MonoTheme.surfacePanel)
    }

    // MARK: - Left Page Thumbnail Sidebar

    private var pageSidebar: some View {
        VStack(spacing: 0) {
            HStack {
                Text("페이지 (\(state.pdfPages.count))")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(MonoTheme.inkSecondary)
                Spacer()
                Button {
                    state.appendImagesAsPages()
                } label: {
                    Image(systemName: "photo.badge.plus")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkPrimary)
                }
                .buttonStyle(.plain)
                .help("이미지를 새 페이지로 추가")

                Button {
                    state.addBlankPageAfterCurrent()
                } label: {
                    Image(systemName: "plus")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(MonoTheme.inkPrimary)
                }
                .buttonStyle(.plain)
                .help("현재 페이지 뒤에 빈 페이지 추가")
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)

            Rectangle().fill(MonoTheme.borderSubtle).frame(height: 1)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(spacing: 10) {
                        ForEach(Array(state.pdfPages.enumerated()), id: \.element.id) { idx, item in
                            PDFThumbnailCard(
                                item: item,
                                index: idx,
                                isSelected: idx == state.currentPageIndex,
                                isSearchMatch: state.searchMatchedPages.contains(idx),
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
                            .id(item.id)
                        }
                    }
                    .padding(10)
                }
                .onChange(of: state.currentPageIndex) { newIdx in
                    if state.pdfPages.indices.contains(newIdx) {
                        withAnimation(.easeInOut(duration: 0.18)) {
                            proxy.scrollTo(state.pdfPages[newIdx].id, anchor: .center)
                        }
                    }
                }
            }
        }
        .background(MonoTheme.surfacePanel)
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
                            .padding(36)
                    }
                    .frame(minWidth: 500, minHeight: 500)
                } else {
                    Text("표시할 페이지가 없습니다.")
                        .foregroundStyle(MonoTheme.inkSecondary)
                        .padding(40)
                }
            }
            .background(MonoTheme.canvasDesk)

            Rectangle().fill(MonoTheme.borderSubtle).frame(height: 1)

            HStack {
                Label(toolHintText, systemImage: "info.circle")
                    .font(.caption)
                    .foregroundStyle(MonoTheme.inkSecondary)
                    .lineLimit(1)
                Spacer()
                if !state.pdfPages.isEmpty {
                    HStack(spacing: 8) {
                        Button {
                            if state.currentPageIndex > 0 {
                                state.currentPageIndex -= 1
                                state.selectedElementID = nil
                            }
                        } label: {
                            Image(systemName: "chevron.left")
                                .foregroundStyle(state.currentPageIndex > 0 ? MonoTheme.inkPrimary : MonoTheme.inkTertiary)
                        }
                        .disabled(state.currentPageIndex <= 0)

                        Text("\(state.currentPageIndex + 1) / \(state.pdfPages.count)")
                            .font(.caption.monospacedDigit().weight(.medium))
                            .foregroundStyle(MonoTheme.inkPrimary)

                        Button {
                            if state.currentPageIndex < state.pdfPages.count - 1 {
                                state.currentPageIndex += 1
                                state.selectedElementID = nil
                            }
                        } label: {
                            Image(systemName: "chevron.right")
                                .foregroundStyle(state.currentPageIndex < state.pdfPages.count - 1 ? MonoTheme.inkPrimary : MonoTheme.inkTertiary)
                        }
                        .disabled(state.currentPageIndex >= state.pdfPages.count - 1)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 7)
            .background(MonoTheme.surfaceWindow)
        }
    }

    private var toolHintText: String {
        switch state.activeTool {
        case .select: return "클릭해 이동·크기 조절, 방향키로 미세 이동, 텍스트 더블 클릭 수정, Delete 삭제"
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
        .background(MonoTheme.surfacePanel)
    }

    @ViewBuilder
    private func selectedElementInspector(_ sel: OverlayElement) -> some View {
        HStack {
            Text("선택된 개체 속성")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MonoTheme.inkPrimary)
            Spacer()
            Text(kindLabel(sel.kind))
                .font(.caption2.weight(.semibold))
                .foregroundStyle(MonoTheme.accentForeground)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(MonoTheme.accentSolid)
                .clipShape(Capsule())
        }

        if sel.kind == .text {
            MonoSectionBox(title: "텍스트 내용") {
                TextEditor(text: Binding(
                    get: { state.selectedOverlay?.text ?? "" },
                    set: { val in state.updateSelectedOverlay { $0.text = val } }
                ))
                .font(.body)
                .frame(height: 82)
                .scrollContentBackground(.hidden)
                .padding(4)
                .background(MonoTheme.surfaceWindow)
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(MonoTheme.borderSubtle))
            }

            MonoSectionBox(title: "글꼴 및 서식") {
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
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Slider(value: Binding(
                        get: { state.selectedOverlay?.fontSize ?? 14 },
                        set: { val in state.updateSelectedOverlay { $0.fontSize = val } }
                    ), in: 8...64, step: 1)
                    Text("\(Int(sel.fontSize))pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MonoTheme.inkPrimary)
                        .frame(width: 34, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    monoToggleChip("B", isOn: sel.isBold) {
                        state.updateSelectedOverlay({ $0.isBold.toggle() }, recordUndo: true)
                    }
                    .help("굵게")

                    monoToggleChip("I", isOn: sel.isItalic, italic: true) {
                        state.updateSelectedOverlay({ $0.isItalic.toggle() }, recordUndo: true)
                    }
                    .help("기울임")

                    Spacer()

                    HStack(spacing: 2) {
                        alignChip("text.alignleft", selected: sel.textAlignment == 0) {
                            state.updateSelectedOverlay({ $0.textAlignment = 0 }, recordUndo: true)
                        }
                        alignChip("text.aligncenter", selected: sel.textAlignment == 1) {
                            state.updateSelectedOverlay({ $0.textAlignment = 1 }, recordUndo: true)
                        }
                        alignChip("text.alignright", selected: sel.textAlignment == 2) {
                            state.updateSelectedOverlay({ $0.textAlignment = 2 }, recordUndo: true)
                        }
                    }
                    .padding(2)
                    .background(MonoTheme.surfaceControl)
                    .clipShape(RoundedRectangle(cornerRadius: 6))
                }

                ColorPicker("글자 색상", selection: Binding(
                    get: { Color(nsColor: (state.selectedOverlay?.strokeColor ?? .black).nsColor) },
                    set: { col in
                        state.updateSelectedOverlay { $0.strokeColor = CodableColor(nsColor: NSColor(col)) }
                    }
                ))
                .font(.caption)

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
                    .font(.caption)
                }
            }
        }

        if sel.kind == .whiteout || sel.kind == .highlight {
            MonoSectionBox(title: sel.kind == .whiteout ? "화이트아웃 색상" : "형광펜 색상") {
                ColorPicker(sel.kind == .whiteout ? "가리기 배경색" : "형광펜 색상", selection: Binding(
                    get: { Color(nsColor: (state.selectedOverlay?.fillColor ?? .white).nsColor) },
                    set: { col in
                        state.updateSelectedOverlay { $0.fillColor = CodableColor(nsColor: NSColor(col)) }
                    }
                ))
                .font(.caption)
            }
        }

        if [.freehand, .rectangle, .ellipse, .line, .arrow].contains(sel.kind) {
            MonoSectionBox(title: "선 및 채우기") {
                ColorPicker("선 색상", selection: Binding(
                    get: { Color(nsColor: (state.selectedOverlay?.strokeColor ?? .black).nsColor) },
                    set: { col in
                        state.updateSelectedOverlay { $0.strokeColor = CodableColor(nsColor: NSColor(col)) }
                    }
                ))
                .font(.caption)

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
                            get: { Color(nsColor: (state.selectedOverlay?.fillColor ?? .lightGray).nsColor) },
                            set: { col in
                                state.updateSelectedOverlay { $0.fillColor = CodableColor(nsColor: NSColor(col)) }
                            }
                        ))
                        .font(.caption)
                    }
                }

                HStack {
                    Text("선 굵기")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Slider(value: Binding(
                        get: { state.selectedOverlay?.lineWidth ?? 2.0 },
                        set: { val in state.updateSelectedOverlay { $0.lineWidth = val } }
                    ), in: 0.5...16, step: 0.5)
                    Text(String(format: "%.1f", sel.lineWidth))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MonoTheme.inkPrimary)
                        .frame(width: 28, alignment: .trailing)
                }
            }
        }

        MonoSectionBox(title: "투명도 및 배치") {
            HStack {
                Text("투명도")
                    .font(.caption)
                    .foregroundStyle(MonoTheme.inkSecondary)
                Slider(value: Binding(
                    get: { state.selectedOverlay?.opacity ?? 1.0 },
                    set: { val in state.updateSelectedOverlay { $0.opacity = val } }
                ), in: 0.1...1.0)
                Text("\(Int((sel.opacity * 100).rounded()))%")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(MonoTheme.inkPrimary)
                    .frame(width: 34, alignment: .trailing)
            }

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
            .buttonStyle(MonoSecondaryButtonStyle())

            HStack(spacing: 6) {
                Button { state.duplicateSelectedOverlay() } label: {
                    Label("복제", systemImage: "plus.square.on.square")
                        .frame(maxWidth: .infinity)
                }
                Button { state.deleteSelectedOverlay() } label: {
                    Label("삭제", systemImage: "trash")
                        .frame(maxWidth: .infinity)
                }
            }
            .buttonStyle(MonoSecondaryButtonStyle())
        }
    }

    private var toolDefaultInspector: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("도구 기본 설정")
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(MonoTheme.inkPrimary)

            MonoSectionBox(title: "텍스트 / 덮어쓰기") {
                Picker("글꼴", selection: $state.fontName) {
                    ForEach(availableFonts, id: \.name) { f in
                        Text(f.label).tag(f.name)
                    }
                }
                .labelsHidden()

                HStack {
                    Text("크기")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Slider(value: $state.fontSize, in: 8...48, step: 1)
                    Text("\(Int(state.fontSize))pt")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MonoTheme.inkPrimary)
                        .frame(width: 32, alignment: .trailing)
                }

                HStack(spacing: 6) {
                    monoToggleChip("굵게", isOn: state.isBold) {
                        state.isBold.toggle()
                    }
                    monoToggleChip("기울임", isOn: state.isItalic, italic: true) {
                        state.isItalic.toggle()
                    }
                }
            }

            MonoSectionBox(title: "잉크 · 색상 · 선") {
                HStack(spacing: 8) {
                    Text("잉크 프리셋")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Spacer()
                    inkSwatch(.black, "검정")
                    inkSwatch(.charcoal, "차콜")
                    inkSwatch(.midGray, "회색")
                    inkSwatch(.white, "흰색")
                }

                ColorPicker("글자 / 선 색상", selection: Binding(
                    get: { Color(nsColor: state.strokeColor.nsColor) },
                    set: { state.strokeColor = CodableColor(nsColor: NSColor($0)) }
                ))
                .font(.caption)

                ColorPicker("화이트아웃 배경색", selection: Binding(
                    get: { Color(nsColor: state.whiteoutColor.nsColor) },
                    set: { state.whiteoutColor = CodableColor(nsColor: NSColor($0)) }
                ))
                .font(.caption)

                VStack(alignment: .leading, spacing: 5) {
                    Text("형광펜 색상")
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                    HStack(spacing: 8) {
                        highlightSwatch(.highlightGray, "모노 회색")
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
                        .foregroundStyle(MonoTheme.inkSecondary)
                    Slider(value: $state.lineWidth, in: 1...12, step: 0.5)
                    Text(String(format: "%.1f", state.lineWidth))
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(MonoTheme.inkPrimary)
                        .frame(width: 28, alignment: .trailing)
                }
            }

            MonoSectionBox(title: "현재 페이지 작업") {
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
                .buttonStyle(MonoSecondaryButtonStyle())

                HStack(spacing: 6) {
                    Button {
                        state.addBlankPageAfterCurrent()
                    } label: {
                        Label("빈 페이지", systemImage: "doc.badge.plus")
                            .frame(maxWidth: .infinity)
                    }
                    Button {
                        state.deletePage(at: state.currentPageIndex)
                    } label: {
                        Label("페이지 삭제", systemImage: "trash")
                            .frame(maxWidth: .infinity)
                    }
                    .disabled(state.pdfPages.count <= 1)
                }
                .buttonStyle(MonoSecondaryButtonStyle())
            }
        }
    }

    // MARK: - Monochrome Helper Controls

    private func monoToggleChip(_ label: String, isOn: Bool, italic: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(label)
                .font(.caption.weight(isOn ? .bold : .medium))
                .italic(italic)
                .foregroundStyle(isOn ? MonoTheme.accentForeground : MonoTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(
                    RoundedRectangle(cornerRadius: 6)
                        .fill(isOn ? MonoTheme.accentSolid : MonoTheme.surfaceControl)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(isOn ? MonoTheme.borderStrong : MonoTheme.borderSubtle, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func alignChip(_ symbol: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.caption)
                .foregroundStyle(selected ? MonoTheme.accentForeground : MonoTheme.inkSecondary)
                .frame(width: 26, height: 22)
                .background(
                    RoundedRectangle(cornerRadius: 4)
                        .fill(selected ? MonoTheme.accentSolid : Color.clear)
                )
        }
        .buttonStyle(.plain)
    }

    private func inkSwatch(_ color: CodableColor, _ title: String) -> some View {
        let active = state.strokeColor == color
        return Circle()
            .fill(Color(nsColor: color.nsColor))
            .frame(width: 17, height: 17)
            .overlay(
                Circle()
                    .stroke(MonoTheme.borderMedium, lineWidth: 0.75)
            )
            .overlay(
                Circle()
                    .stroke(active ? MonoTheme.borderStrong : Color.clear, lineWidth: 2)
                    .padding(-2.5)
            )
            .onTapGesture { state.strokeColor = color }
            .help(title)
    }

    private func highlightSwatch(_ color: CodableColor, _ title: String) -> some View {
        let active = state.highlightColor == color
        return Circle()
            .fill(Color(nsColor: color.nsColor).opacity(0.95))
            .frame(width: 20, height: 20)
            .overlay(
                Circle().stroke(active ? MonoTheme.borderStrong : MonoTheme.borderSubtle, lineWidth: active ? 2.2 : 1)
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

private struct ToolChipButton: View {
    let tool: PDFTool
    let isActive: Bool
    let action: () -> Void

    @ViewState private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Image(systemName: tool.symbolName)
                    .font(.system(size: 13, weight: isActive ? .semibold : .regular))
                Text(tool.title)
                    .font(.system(size: 10, weight: isActive ? .semibold : .regular))
            }
            .frame(minWidth: 46, minHeight: 38)
            .padding(.horizontal, 5)
            .background(
                RoundedRectangle(cornerRadius: 7)
                    .fill(isActive ? MonoTheme.accentSolid : (isHovering ? MonoTheme.accentHover : Color.clear))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 7)
                    .stroke(isActive ? MonoTheme.borderStrong : Color.clear, lineWidth: 1)
            )
            .foregroundStyle(isActive ? MonoTheme.accentForeground : MonoTheme.inkPrimary)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
        .help(tool.tooltip)
    }
}

private struct PDFThumbnailCard: View {
    let item: PDFPageItem
    let index: Int
    let isSelected: Bool
    let isSearchMatch: Bool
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
                .frame(maxWidth: 134, maxHeight: 172)
                .background(Color.white)
                .clipShape(RoundedRectangle(cornerRadius: 4))
                .shadow(color: .black.opacity(0.14), radius: 3, y: 1)
                .overlay(
                    RoundedRectangle(cornerRadius: 4)
                        .stroke(isSelected ? MonoTheme.borderStrong : MonoTheme.borderSubtle, lineWidth: isSelected ? 2 : 1)
                )

                HStack(spacing: 3) {
                    if isSearchMatch {
                        Image(systemName: "magnifyingglass")
                            .font(.system(size: 8, weight: .bold))
                            .foregroundStyle(MonoTheme.accentForeground)
                            .padding(3.5)
                            .background(MonoTheme.accentSolid)
                            .clipShape(Circle())
                    }
                    if !item.overlays.isEmpty {
                        Text("\(item.overlays.count)")
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(MonoTheme.accentForeground)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(MonoTheme.accentSolid)
                            .clipShape(Capsule())
                    }
                }
                .padding(4)
            }
            .contentShape(Rectangle())
            .onTapGesture(perform: onSelect)

            HStack(spacing: 5) {
                Text("\(index + 1)")
                    .font(.caption2.monospacedDigit().weight(isSelected ? .bold : .regular))
                    .foregroundStyle(isSelected ? MonoTheme.inkPrimary : MonoTheme.inkSecondary)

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
            .foregroundStyle(MonoTheme.inkSecondary)
            .font(.system(size: 10))
            .padding(.horizontal, 6)
        }
        .padding(7)
        .background(
            RoundedRectangle(cornerRadius: 8)
                .fill(isSelected ? MonoTheme.accentSoft : Color.clear)
        )
        .contextMenu {
            Button("왼쪽 90° 회전", action: onRotateLeft)
            Button("오른쪽 90° 회전", action: onRotateRight)
            Divider()
            Button("위로 이동", action: onMoveUp).disabled(index == 0)
            Button("아래로 이동", action: onMoveDown).disabled(index >= totalCount - 1)
            Button("페이지 복제", action: onDuplicate)
            Divider()
            Button("페이지 삭제", action: onDelete).disabled(totalCount <= 1)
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
