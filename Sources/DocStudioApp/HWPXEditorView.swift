import SwiftUI
import AppKit
import DocStudioCore

struct HWPXEditorView: View {
    @ObservedObject var state: AppState

    @ViewState private var findText: String = ""
    @ViewState private var replaceText: String = ""
    @ViewState private var caseSensitive: Bool = false
    @ViewState private var newTableRows: Int = 3
    @ViewState private var newTableCols: Int = 3
    @ViewState private var showAddTablePopover: Bool = false

    var body: some View {
        let _ = state.hwpxRevision
        if let doc = state.hwpxDoc {
            VStack(spacing: 0) {
                hwpxToolbar(doc: doc)
                Divider()

                if state.showFindReplace {
                    findReplaceBar(doc: doc)
                    Divider()
                }

                HSplitView {
                    outlineSidebar(doc: doc)
                        .frame(minWidth: 185, idealWidth: 215, maxWidth: 270)

                    ScrollViewReader { proxy in
                        ScrollView {
                            VStack(alignment: .leading, spacing: 0) {
                                // A4 Paper Sheet
                                VStack(alignment: .leading, spacing: 10) {
                                    if doc.blocks.isEmpty {
                                        VStack(spacing: 10) {
                                            Text("문서가 비어 있습니다.")
                                                .foregroundStyle(.secondary)
                                            Button("첫 문단 추가") {
                                                state.mutateHWPX { $0.addParagraph(text: "") }
                                            }
                                        }
                                        .frame(maxWidth: .infinity)
                                        .padding(40)
                                    } else {
                                        ForEach(doc.blocks) { block in
                                            blockView(block: block, doc: doc)
                                                .id(block.id)
                                        }
                                    }
                                }
                                .padding(.horizontal, 48)
                                .padding(.vertical, 44)
                                .frame(maxWidth: 780, minHeight: 960, alignment: .topLeading)
                                .background(Color.white)
                                .foregroundStyle(Color(white: 0.1))
                                .clipShape(RoundedRectangle(cornerRadius: 4))
                                .shadow(color: .black.opacity(0.14), radius: 10, y: 2)
                                .padding(28)
                            }
                            .frame(maxWidth: .infinity)
                        }
                        .background(Color(nsColor: .underPageBackgroundColor))
                        .onReceive(NotificationCenter.default.publisher(for: .scrollToHWPXBlock)) { notif in
                            if let id = notif.object as? UUID {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    proxy.scrollTo(id, anchor: .top)
                                }
                            }
                        }
                    }
                }
            }
        } else {
            Text("열린 HWPX 문서가 없습니다.")
                .foregroundStyle(.secondary)
        }
    }

    // MARK: - Top Toolbar

    private func hwpxToolbar(doc: HWPXDocument) -> some View {
        HStack(spacing: 8) {
            Button {
                state.mutateHWPX { $0.addParagraph(text: "") }
            } label: {
                Label("문단 추가", systemImage: "text.badge.plus")
            }

            Button {
                showAddTablePopover.toggle()
            } label: {
                Label("표 추가", systemImage: "tablecells.badge.ellipsis")
            }
            .popover(isPresented: $showAddTablePopover) {
                VStack(alignment: .leading, spacing: 10) {
                    Text("새 표 삽입")
                        .font(.headline)
                    Stepper("행: \(newTableRows)행", value: $newTableRows, in: 1...20)
                    Stepper("열: \(newTableCols)열", value: $newTableCols, in: 1...10)
                    HStack {
                        Spacer()
                        Button("삽입") {
                            state.mutateHWPX { $0.addTable(rows: newTableRows, cols: newTableCols) }
                            showAddTablePopover = false
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(14)
                .frame(width: 210)
            }

            Divider().frame(height: 20)

            Button {
                state.showFindReplace.toggle()
            } label: {
                Label("찾기 및 바꾸기", systemImage: "magnifyingglass")
            }

            Button {
                state.exportCurrentHWPXToPDF()
            } label: {
                Label("PDF로 내보내기", systemImage: "doc.richtext")
            }

            Spacer()

            HStack(spacing: 10) {
                Text("문단 \(doc.paragraphCount)")
                Text("·")
                Text("표 \(doc.tableCount)")
                Text("·")
                Text("글자 \(doc.totalCharacterCount)")
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .buttonStyle(.bordered)
        .controlSize(.small)
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    // MARK: - Find & Replace Bar

    private func findReplaceBar(doc: HWPXDocument) -> some View {
        HStack(spacing: 8) {
            TextField("찾을 텍스트", text: $findText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            TextField("바꿀 텍스트", text: $replaceText)
                .textFieldStyle(.roundedBorder)
                .frame(maxWidth: 220)

            Toggle("대소문자 구분", isOn: $caseSensitive)
                .controlSize(.small)

            Button("모두 바꾸기") {
                var count = 0
                state.mutateHWPX {
                    count = $0.replaceAll(find: findText, replace: replaceText, caseSensitive: caseSensitive)
                }
                state.showToast(count > 0 ? "\(count)곳을 바꾸었습니다." : "일치하는 텍스트가 없습니다.")
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.small)
            .disabled(findText.isEmpty)

            Spacer()

            Button {
                state.showFindReplace = false
            } label: {
                Image(systemName: "xmark")
            }
            .buttonStyle(.borderless)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Outline Sidebar

    private func outlineSidebar(doc: HWPXDocument) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("문서 구조")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                Text("HWPX")
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.blue)
                    .padding(.horizontal, 6)
                    .padding(.vertical, 2)
                    .background(Color.blue.opacity(0.12))
                    .clipShape(Capsule())
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)

            Divider()

            List {
                ForEach(Array(doc.blocks.enumerated()), id: \.element.id) { idx, block in
                    Button {
                        NotificationCenter.default.post(name: .scrollToHWPXBlock, object: block.id)
                    } label: {
                        HStack(spacing: 6) {
                            switch block {
                            case .paragraph(let p):
                                Image(systemName: "text.alignleft")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                let trimmed = p.text.trimmingCharacters(in: .whitespacesAndNewlines)
                                Text(trimmed.isEmpty ? "(빈 문단 #\(idx + 1))" : trimmed)
                                    .font(.caption)
                                    .lineLimit(1)
                                    .foregroundStyle(trimmed.isEmpty ? .tertiary : .primary)

                            case .table(let t):
                                Image(systemName: "tablecells")
                                    .font(.caption2)
                                    .foregroundStyle(.blue)
                                let cols = t.rows.first?.count ?? 0
                                Text("표 (\(t.rows.count)×\(cols))")
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.primary)
                            }
                            Spacer()
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .listStyle(.sidebar)
        }
        .background(Color(nsColor: .controlBackgroundColor))
    }

    // MARK: - Block Views

    @ViewBuilder
    private func blockView(block: HWPXBlock, doc: HWPXDocument) -> some View {
        switch block {
        case .paragraph(let p):
            HWPXParagraphRow(
                paragraph: p,
                highlightQuery: findText,
                onChange: { newText in
                    state.mutateHWPX { $0.updateParagraphText(blockID: p.id, newText: newText) }
                },
                onInsertBelow: {
                    state.mutateHWPX { $0.addParagraph(afterBlockID: p.id, text: "") }
                },
                onDelete: {
                    state.mutateHWPX { $0.deleteBlock(blockID: p.id) }
                }
            )

        case .table(let t):
            HWPXTableEditorCard(
                table: t,
                highlightQuery: findText,
                onCellChange: { r, c, val in
                    state.mutateHWPX { $0.updateTableCell(blockID: t.id, row: r, col: c, newText: val) }
                },
                onAddRow: {
                    state.mutateHWPX { $0.addTableRow(blockID: t.id) }
                },
                onDeleteRow: { r in
                    state.mutateHWPX { $0.deleteTableRow(blockID: t.id, row: r) }
                },
                onInsertParagraphBelow: {
                    state.mutateHWPX { $0.addParagraph(afterBlockID: t.id, text: "") }
                },
                onDeleteTable: {
                    state.mutateHWPX { $0.deleteBlock(blockID: t.id) }
                }
            )
        }
    }
}

private struct HWPXParagraphRow: View {
    let paragraph: HWPXParagraphBlock
    let highlightQuery: String
    let onChange: (String) -> Void
    let onInsertBelow: () -> Void
    let onDelete: () -> Void

    @ViewState private var isHovering: Bool = false

    private var hasMatch: Bool {
        !highlightQuery.isEmpty && paragraph.text.localizedCaseInsensitiveContains(highlightQuery)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let imgData = paragraph.imageData, let nsImg = NSImage(data: imgData) {
                Image(nsImage: nsImg)
                    .resizable()
                    .scaledToFit()
                    .frame(maxWidth: 620, maxHeight: 340)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
            }

            HStack(alignment: .top, spacing: 6) {
                TextField(
                    "문단 내용을 입력하세요...",
                    text: Binding(
                        get: { paragraph.text },
                        set: { onChange($0) }
                    ),
                    axis: .vertical
                )
                .textFieldStyle(.plain)
                .font(.system(
                    size: max(12, min(26, paragraph.style.fontSizePt * 1.18)),
                    weight: paragraph.style.isBold ? .bold : .regular
                ))
                .foregroundStyle(Color(white: 0.1))
                .padding(.vertical, 5)
                .padding(.horizontal, 8)
                .background(
                    RoundedRectangle(cornerRadius: 5)
                        .fill(hasMatch ? Color.yellow.opacity(0.24) : (isHovering ? Color.gray.opacity(0.06) : Color.clear))
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 5)
                        .stroke(hasMatch ? Color.orange.opacity(0.5) : (isHovering ? Color.gray.opacity(0.22) : Color.clear), lineWidth: 1)
                )

                if isHovering {
                    HStack(spacing: 3) {
                        Button(action: onInsertBelow) {
                            Image(systemName: "plus.circle")
                                .foregroundStyle(.secondary)
                        }
                        .help("아래에 새 문단 추가")

                        Button(action: onDelete) {
                            Image(systemName: "trash")
                                .foregroundStyle(.red.opacity(0.8))
                        }
                        .help("문단 삭제")
                    }
                    .buttonStyle(.borderless)
                    .padding(.top, 6)
                }
            }
        }
        .onHover { isHovering = $0 }
    }
}

private struct HWPXTableEditorCard: View {
    let table: HWPXTableBlock
    let highlightQuery: String
    let onCellChange: (Int, Int, String) -> Void
    let onAddRow: () -> Void
    let onDeleteRow: (Int) -> Void
    let onInsertParagraphBelow: () -> Void
    let onDeleteTable: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                let cols = table.rows.first?.count ?? 0
                Label("표 (\(table.rows.count)행 × \(cols)열)", systemImage: "tablecells")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)

                Spacer()

                Button("행 추가", action: onAddRow)
                Button("아래 문단 추가", action: onInsertParagraphBelow)
                Button("표 삭제", role: .destructive, action: onDeleteTable)
            }
            .buttonStyle(.bordered)
            .controlSize(.mini)

            VStack(spacing: 0) {
                ForEach(Array(table.rows.enumerated()), id: \.offset) { rIdx, row in
                    HStack(spacing: 0) {
                        ForEach(Array(row.enumerated()), id: \.element.id) { cIdx, cell in
                            let matched = !highlightQuery.isEmpty && cell.text.localizedCaseInsensitiveContains(highlightQuery)
                            TextField(
                                "",
                                text: Binding(
                                    get: { cell.text },
                                    set: { onCellChange(rIdx, cIdx, $0) }
                                ),
                                axis: .vertical
                            )
                            .textFieldStyle(.plain)
                            .font(.system(size: 12.5, weight: rIdx == 0 ? .semibold : .regular))
                            .foregroundStyle(Color(white: 0.1))
                            .padding(.horizontal, 8)
                            .padding(.vertical, 6)
                            .frame(maxWidth: .infinity, minHeight: 30, alignment: .topLeading)
                            .background(
                                matched
                                ? Color.yellow.opacity(0.28)
                                : (rIdx == 0 ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color.white)
                            )
                            .overlay(
                                Rectangle()
                                    .stroke(Color.gray.opacity(0.35), lineWidth: 0.6)
                            )
                        }

                        if table.rows.count > 1 {
                            Button {
                                onDeleteRow(rIdx)
                            } label: {
                                Image(systemName: "minus.circle")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.borderless)
                            .padding(.horizontal, 4)
                            .help("\(rIdx + 1)번째 행 삭제")
                        }
                    }
                }
            }
            .overlay(
                Rectangle()
                    .stroke(Color.gray.opacity(0.5), lineWidth: 1)
            )
        }
        .padding(.vertical, 8)
    }
}

extension Notification.Name {
    static let scrollToHWPXBlock = Notification.Name("DocStudio.scrollToHWPXBlock")
}
