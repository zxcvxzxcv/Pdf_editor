import SwiftUI
import AppKit
import DocStudioCore

struct HWPViewerView: View {
    @ObservedObject var state: AppState

    var body: some View {
        if let doc = state.hwpDoc {
            VStack(spacing: 0) {
                // Top action banner
                HStack(spacing: 10) {
                    Image(systemName: "doc.text.magnifyingglass")
                        .foregroundStyle(.orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("구형 HWP 5.0 바이너리 문서 (v\(doc.versionString)) — 미리보기 모드")
                            .font(.subheadline.weight(.semibold))
                        Text(doc.warningMessage ?? "원본 .hwp를 HWPX로 변환하면 문단과 표를 바로 편집·저장할 수 있습니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    Button {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(doc.plainText, forType: .string)
                        state.showToast("전체 텍스트를 클립보드에 복사했습니다.")
                    } label: {
                        Label("텍스트 복사", systemImage: "doc.on.clipboard")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        state.exportCurrentHWPToPDF()
                    } label: {
                        Label("PDF로 내보내기", systemImage: "doc.richtext")
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)

                    Button {
                        state.convertCurrentHWPToHWPX()
                    } label: {
                        Label("HWPX로 변환하여 편집", systemImage: "pencil.and.outline")
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(nsColor: .windowBackgroundColor))

                Divider()

                ScrollView {
                    VStack(alignment: .leading, spacing: 12) {
                        if doc.blocks.isEmpty {
                            Text("표시할 텍스트 내용이 없습니다.")
                                .foregroundStyle(.secondary)
                                .padding(40)
                        } else {
                            ForEach(Array(doc.blocks.enumerated()), id: \.offset) { _, block in
                                switch block {
                                case .paragraph(let text):
                                    Text(text.isEmpty ? " " : text)
                                        .font(.system(size: 13.5))
                                        .foregroundStyle(Color(white: 0.1))
                                        .textSelection(.enabled)
                                        .frame(maxWidth: .infinity, alignment: .leading)

                                case .table(let rows):
                                    VStack(spacing: 0) {
                                        ForEach(Array(rows.enumerated()), id: \.offset) { rIdx, row in
                                            HStack(spacing: 0) {
                                                ForEach(Array(row.enumerated()), id: \.offset) { _, cell in
                                                    Text(cell.isEmpty ? " " : cell)
                                                        .font(.system(size: 12.5, weight: rIdx == 0 ? .semibold : .regular))
                                                        .foregroundStyle(Color(white: 0.1))
                                                        .textSelection(.enabled)
                                                        .padding(.horizontal, 8)
                                                        .padding(.vertical, 6)
                                                        .frame(maxWidth: .infinity, minHeight: 28, alignment: .topLeading)
                                                        .background(rIdx == 0 ? Color(red: 0.95, green: 0.96, blue: 0.98) : Color.white)
                                                        .overlay(Rectangle().stroke(Color.gray.opacity(0.35), lineWidth: 0.6))
                                                }
                                            }
                                        }
                                    }
                                    .overlay(Rectangle().stroke(Color.gray.opacity(0.5), lineWidth: 1))
                                    .padding(.vertical, 6)
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 52)
                    .padding(.vertical, 46)
                    .frame(maxWidth: 780, minHeight: 960, alignment: .topLeading)
                    .background(Color.white)
                    .clipShape(RoundedRectangle(cornerRadius: 4))
                    .shadow(color: .black.opacity(0.14), radius: 10, y: 2)
                    .padding(28)
                    .frame(maxWidth: .infinity)
                }
                .background(Color(nsColor: .underPageBackgroundColor))
            }
        }
    }
}
