import SwiftUI
import DocStudioCore

struct PDFSplitSheet: View {
    @ObservedObject var state: AppState
    @Environment(\.dismiss) private var dismiss

    @ViewState private var rangeText: String = ""
    @ViewState private var validationError: String? = nil

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label("PDF 페이지 분할 / 추출", systemImage: "scissors")
                    .font(.headline)
                    .foregroundStyle(MonoTheme.inkPrimary)
                Spacer()
                Button("닫기") { dismiss() }
                    .buttonStyle(MonoSecondaryButtonStyle())
                    .keyboardShortcut(.cancelAction)
            }

            Text("총 \(state.pdfPages.count)페이지 중 새 PDF로 추출할 범위를 입력하세요.")
                .font(.subheadline)
                .foregroundStyle(MonoTheme.inkSecondary)

            TextField("예: 1-3, 5, 7-9", text: $rangeText)
                .textFieldStyle(.roundedBorder)
                .onAppear {
                    rangeText = "\(state.currentPageIndex + 1)"
                }

            HStack(spacing: 6) {
                Button("현재 페이지만") {
                    rangeText = "\(state.currentPageIndex + 1)"
                }
                Button("앞 절반") {
                    let mid = max(1, state.pdfPages.count / 2)
                    rangeText = "1-\(mid)"
                }
                Button("뒷 절반") {
                    let mid = max(1, state.pdfPages.count / 2)
                    let start = min(state.pdfPages.count, mid + 1)
                    rangeText = "\(start)-\(state.pdfPages.count)"
                }
                Button("홀수 페이지") {
                    rangeText = stride(from: 1, through: state.pdfPages.count, by: 2).map(String.init).joined(separator: ", ")
                }
                Button("짝수 페이지") {
                    let evens = stride(from: 2, through: state.pdfPages.count, by: 2).map(String.init)
                    rangeText = evens.isEmpty ? "1" : evens.joined(separator: ", ")
                }
            }
            .buttonStyle(MonoSecondaryButtonStyle())

            if let err = validationError {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle")
                    Text(err)
                }
                .font(.caption)
                .foregroundStyle(MonoTheme.inkPrimary)
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(MonoTheme.surfaceControl)
                .overlay(
                    RoundedRectangle(cornerRadius: 6)
                        .stroke(MonoTheme.borderMedium, lineWidth: 1)
                )
                .clipShape(RoundedRectangle(cornerRadius: 6))
            }

            HStack {
                Spacer()
                Button("추출하여 저장...") {
                    do {
                        _ = try PDFEngine.parsePageRange(rangeText, totalPages: state.pdfPages.count)
                        validationError = nil
                        dismiss()
                        DispatchQueue.main.async {
                            state.splitPDF(rangeText: rangeText)
                        }
                    } catch {
                        validationError = error.localizedDescription
                    }
                }
                .buttonStyle(MonoPrimaryButtonStyle())
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 450)
        .background(MonoTheme.surfaceWindow)
    }
}
