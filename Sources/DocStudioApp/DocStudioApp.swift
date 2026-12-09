import SwiftUI
import AppKit
import DocStudioCore

final class DocStudioAppDelegate: NSObject, NSApplicationDelegate {
    var onOpenURLs: (([URL]) -> Void)?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        if let iconURL = Bundle.main.url(forResource: "AppIcon", withExtension: "icns"),
           let icon = NSImage(contentsOf: iconURL) {
            NSApp.applicationIconImage = icon
        }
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
                .tint(MonoTheme.accentSolid)
                .frame(minWidth: 960, minHeight: 660)
                .onAppear {
                    state.applyAppearance()
                    appDelegate.onOpenURLs = { urls in
                        guard !urls.isEmpty else { return }
                        Task { @MainActor in
                            state.openURLs(urls)
                        }
                    }
                    // Support passing file paths on the command line (e.g. `open DocStudio.app --args file.pdf`)
                    let filePaths = CommandLine.arguments
                        .dropFirst()
                        .filter { !$0.hasPrefix("-") && FileManager.default.fileExists(atPath: $0) }
                        .map { URL(fileURLWithPath: $0) }
                    if !filePaths.isEmpty {
                        state.openURLs(filePaths)
                    }
                }
        }
        .defaultSize(width: 1240, height: 820)
        .commands {
            CommandGroup(replacing: .newItem) {
                Button("새 PDF 문서") { state.createNewPDF() }
                    .keyboardShortcut("n", modifiers: .command)

                Button("PDF 열기...") { state.openFileDialog() }
                    .keyboardShortcut("o", modifiers: .command)

                Divider()

                Button("여러 PDF 병합해서 열기...") { state.mergeMultiplePDFsFromWelcome() }
                Button("이미지로 PDF 만들기...") { state.createPDFFromImages() }
            }

            CommandGroup(replacing: .saveItem) {
                Button("저장") { state.saveDocument() }
                    .keyboardShortcut("s", modifiers: .command)
                    .disabled(state.mode != .pdf)

                Button("다른 이름으로 저장...") { state.saveDocumentAs() }
                    .keyboardShortcut("s", modifiers: [.command, .shift])
                    .disabled(state.mode != .pdf)

                Divider()

                Button("현재 페이지 PNG로 내보내기...") { state.exportCurrentPageAsPNG() }
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(state.mode != .pdf)
            }

            CommandGroup(replacing: .undoRedo) {
                Button("실행 취소") { state.undoPDF() }
                    .keyboardShortcut("z", modifiers: .command)
                    .disabled(state.mode != .pdf || !state.canUndo)

                Button("다시 실행") { state.redoPDF() }
                    .keyboardShortcut("z", modifiers: [.command, .shift])
                    .disabled(state.mode != .pdf || !state.canRedo)

                Divider()

                Button("선택 개체 복제") { state.duplicateSelectedOverlay() }
                    .keyboardShortcut("d", modifiers: .command)
                    .disabled(state.mode != .pdf || state.selectedElementID == nil)

                Button("문서 내 텍스트 검색") {
                    state.showSearchBar.toggle()
                }
                .keyboardShortcut("f", modifiers: .command)
                .disabled(state.mode != .pdf)
            }

            CommandMenu("도구") {
                Button("선택 (V)") { state.activeTool = .select }
                    .disabled(state.mode != .pdf)
                Button("텍스트 추가 (T)") { state.activeTool = .text }
                    .disabled(state.mode != .pdf)
                Button("화이트아웃 가리기 (W)") { state.activeTool = .whiteout }
                    .disabled(state.mode != .pdf)
                Button("화이트아웃 + 텍스트 덮어쓰기 (O)") { state.activeTool = .overwriteText }
                    .disabled(state.mode != .pdf)
                Button("형광펜 (H)") { state.activeTool = .highlight }
                    .disabled(state.mode != .pdf)
                Button("자유 펜 그리기 (P)") { state.activeTool = .pen }
                    .disabled(state.mode != .pdf)
                Divider()
                Button("사각형 (R)") { state.activeTool = .rectangle }
                    .disabled(state.mode != .pdf)
                Button("원 (E)") { state.activeTool = .ellipse }
                    .disabled(state.mode != .pdf)
                Button("직선 (L)") { state.activeTool = .line }
                    .disabled(state.mode != .pdf)
                Button("화살표 (A)") { state.activeTool = .arrow }
                    .disabled(state.mode != .pdf)
                Divider()
                Button("서명 삽입...") { state.showSignaturePad = true }
                    .disabled(state.mode != .pdf)
                Button("이미지/도장 삽입...") { state.pickImageToInsert() }
                    .disabled(state.mode != .pdf)
                Divider()
                Button("PDF 병합...") { state.mergePDFIntoCurrent() }
                    .disabled(state.mode != .pdf)
                Button("이미지 페이지 추가...") { state.appendImagesAsPages() }
                    .disabled(state.mode != .pdf)
                Button("PDF 분할...") { state.showSplitSheet = true }
                    .disabled(state.mode != .pdf)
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

                Divider()

                Menu("외관 (무채색 테마)") {
                    ForEach(MonoAppearance.allCases) { item in
                        Button {
                            state.appearance = item
                        } label: {
                            if state.appearance == item {
                                Label(item.title, systemImage: "checkmark")
                            } else {
                                Text(item.title)
                            }
                        }
                    }
                }
            }
        }
    }
}
