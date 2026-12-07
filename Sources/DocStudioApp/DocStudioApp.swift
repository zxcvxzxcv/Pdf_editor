import SwiftUI
import AppKit
import DocStudioCore

final class DocStudioAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        onOpenURLs?(urls)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}

@main
struct DocStudioApp: App {
    @NSApplicationDelegateAdaptor(DocStudioAppDelegate.self) private var appDelegate
    @StateObject private var state = AppState()

    var body: some Scene {
        WindowGroup {
            ContentView(state: state)
                .frame(minWidth: 960, minHeight: 660)
                .onAppear {
                    appDelegate.onOpenURLs = { urls in
                        if let first = urls.first {
                            Task { @MainActor in
                                state.openURL(first)
                            }
                        }
                    }
                    // Support passing a file path on the command line (e.g. `open DocStudio.app --args file.pdf`)
                    let args = CommandLine.arguments.dropFirst()
                    if let filePath = args.first(where: { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }) {
                        state.openURL(URL(fileURLWithPath: filePath))
                    }
                }
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("새 PDF 문서") { state.createNewPDF() }
                    .keyboardShortcut("n", modifiers: .command)

                Button("새 HWPX 문서") { state.createNewHWPX() }
                    .keyboardShortcut("n", modifiers: [.command, .shift])

                Divider()

                Button("파일 열기 (PDF / HWPX / HWP)...") { state.openFileDialog() }
                    .keyboardShortcut("o", modifiers: .command)

                Button("여러 PDF 병합해서 열기...") { state.mergeMultiplePDFsFromWelcome() }
            }

            CommandGroup(replacing: .saveItem) {
                Button("저장") { state.saveDocument() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(state.mode == .welcome)

                Button("다른 이름으로 저장...") { state.saveDocumentAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(state.mode != .pdf && state.mode != .hwpx)

                Divider()

                if state.mode == .hwpx {
                    Button("PDF로 내보내기...") { state.exportCurrentHWPXToPDF() }
                        .keyboardShortcut("e", modifiers: [.command, .shift])
                } else if state.mode == .hwp {
                    Button("HWPX로 변환하여 편집") { state.convertCurrentHWPToHWPX() }
                    Button("PDF로 내보내기...") { state.exportCurrentHWPToPDF() }
                }
            }

            CommandGroup(replacing: .undoRedo) {
                Button("실행 취소") { state.undoPDF() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(state.mode != .pdf || !state.canUndo)

                Button("다시 실행") { state.redoPDF() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(state.mode != .pdf || !state.canRedo)
            }

            CommandMenu("도구") {
                if state.mode == .pdf {
                    Button("선택 (V)") { state.activeTool = .select }
                    Button("텍스트 추가 (T)") { state.activeTool = .text }
                    Button("화이트아웃 가리기 (W)") { state.activeTool = .whiteout }
                    Button("화이트아웃 + 텍스트 덮어쓰기 (O)") { state.activeTool = .overwriteText }
                    Button("형광펜 (H)") { state.activeTool = .highlight }
                    Button("자유 펜 그리기 (P)") { state.activeTool = .pen }
                    Divider()
                    Button("사각형 (R)") { state.activeTool = .rectangle }
                    Button("원 (E)") { state.activeTool = .ellipse }
                    Button("직선 (L)") { state.activeTool = .line }
                    Button("화살표 (A)") { state.activeTool = .arrow }
                    Divider()
                    Button("서명 삽입...") { state.showSignaturePad = true }
                    Button("이미지/도장 삽입...") { state.pickImageToInsert() }
                    Divider()
                    Button("PDF 병합...") { state.mergePDFIntoCurrent() }
                    Button("PDF 분할...") { state.showSplitSheet = true }
                } else if state.mode == .hwpx {
                    Button("문단 추가") { state.mutateHWPX { $0.addParagraph(text: "") } }
                    Button("표 추가 (3×3)") { state.mutateHWPX { $0.addTable(rows: 3, cols: 3) } }
                    Divider()
                    Button("찾기 및 바꾸기") { state.showFindReplace.toggle() }
                        .keyboardShortcut("f", modifiers: .command)
                }
            }

            CommandMenu("보기") {
                Button("확대") { state.zoom = min(3.0, state.zoom + 0.15) }
                    .keyboardShortcut("+", modifiers: .command)
                    .disabled(state.mode != .pdf)

                Button("축소") { state.zoom = max(0.35, state.zoom - 0.15) }
                    .keyboardShortcut("-", modifiers: .command)
                    .disabled(state.mode != .pdf)

                Button("실제 크기 (100%)") { state.zoom = 1.0 }
                    .keyboardShortcut("0", modifiers: .command)
                    .disabled(state.mode != .pdf)
            }
        }
    }
}
