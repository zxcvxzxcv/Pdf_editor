import SwiftUI
import UniformTypeIdentifiers
import DocStudioCore

struct ContentView: View {
    @ObservedObject var state: AppState
    @ViewState private var isDropTargeted: Bool = false

    var body: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch state.mode {
                case .welcome:
                    welcomeView
                case .pdf:
                    PDFEditorView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let toast = state.statusToast {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(MonoTheme.accentForeground)
                    Text(toast)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(MonoTheme.accentForeground)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    Capsule()
                        .fill(MonoTheme.accentSolid)
                )
                .shadow(color: .black.opacity(0.22), radius: 10, y: 4)
                .padding(.bottom, 22)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: state.statusToast)
        .navigationTitle(windowTitle)
        .toolbar {
            ToolbarItemGroup(placement: .navigation) {
                if state.mode != .welcome {
                    Button {
                        state.mode = .welcome
                    } label: {
                        Label("홈", systemImage: "house")
                    }
                    .help("시작 화면으로 돌아가기")
                }

                Button {
                    state.openFileDialog()
                } label: {
                    Label("열기", systemImage: "folder")
                }
                .help("PDF 파일 열기 (⌘O)")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if state.mode == .pdf {
                    Button {
                        state.showSearchBar.toggle()
                    } label: {
                        Label("검색", systemImage: "magnifyingglass")
                    }
                    .help("PDF 텍스트 검색 (⌘F)")

                    Button {
                        state.exportCurrentPageAsPNG()
                    } label: {
                        Label("PNG 내보내기", systemImage: "photo.on.rectangle")
                    }
                    .help("현재 페이지를 PNG 이미지로 내보내기 (⇧⌘E)")

                    Button {
                        state.saveDocument()
                    } label: {
                        Label("저장", systemImage: "square.and.arrow.down")
                    }
                    .help("현재 PDF 저장 (⌘S)")

                    Button {
                        state.saveDocumentAs()
                    } label: {
                        Label("다른 이름으로 저장", systemImage: "square.and.arrow.down.on.square")
                    }
                    .help("다른 이름으로 저장 (⇧⌘S)")
                }

                Button {
                    state.cycleAppearance()
                } label: {
                    Label(state.appearance.title, systemImage: state.appearance.symbolName)
                }
                .help("외관 전환: 시스템 / 라이트 / 다크 (현재: \(state.appearance.title))")
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(MonoTheme.borderStrong, style: StrokeStyle(lineWidth: 2.5, dash: [8, 6]))
                    .background(
                        RoundedRectangle(cornerRadius: 12)
                            .fill(MonoTheme.accentSoft)
                    )
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 38))
                                .foregroundStyle(MonoTheme.inkPrimary)
                            Text("PDF 파일을 놓아서 열기")
                                .font(.title3.weight(.semibold))
                                .foregroundStyle(MonoTheme.inkPrimary)
                            Text("여러 PDF를 함께 놓으면 자동으로 병합됩니다")
                                .font(.caption)
                                .foregroundStyle(MonoTheme.inkSecondary)
                        }
                    )
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .alert("알림", isPresented: Binding(
            get: { state.errorMessage != nil },
            set: { if !$0 { state.errorMessage = nil } }
        )) {
            Button("확인", role: .cancel) { state.errorMessage = nil }
        } message: {
            Text(state.errorMessage ?? "")
        }
    }

    private var windowTitle: String {
        if state.mode == .welcome {
            return "PdfStudio — PDF 편집기"
        }
        return state.isDirty ? "\(state.documentTitle) — 편집됨" : state.documentTitle
    }

    // MARK: - Welcome Studio Screen (Achromatic Monochrome)

    private var welcomeView: some View {
        VStack(spacing: 28) {
            Spacer()

            VStack(spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .fill(Color(red: 75.0 / 255.0, green: 75.0 / 255.0, blue: 75.0 / 255.0))
                        .frame(width: 74, height: 74)
                        .shadow(color: .black.opacity(0.24), radius: 12, y: 4)

                    Image(systemName: "doc.on.doc")
                        .font(.system(size: 32, weight: .medium))
                        .foregroundStyle(Color(red: 243.0 / 255.0, green: 243.0 / 255.0, blue: 243.0 / 255.0))
                }

                Text("PdfStudio")
                    .font(.system(size: 30, weight: .bold, design: .default))
                    .tracking(-0.5)
                    .foregroundStyle(MonoTheme.inkPrimary)

                Text("macOS 네이티브 무채색 PDF 편집기")
                    .font(.subheadline)
                    .foregroundStyle(MonoTheme.inkSecondary)
            }

            // 2x2 Achromatic Action Cards
            LazyVGrid(
                columns: [GridItem(.fixed(248), spacing: 14), GridItem(.fixed(248), spacing: 14)],
                spacing: 14
            ) {
                WelcomeActionCard(
                    icon: "folder",
                    title: "PDF 열기",
                    subtitle: "기존 PDF 문서를 열어 편집·주석·서명"
                ) {
                    state.openFileDialog()
                }

                WelcomeActionCard(
                    icon: "doc.on.doc",
                    title: "여러 PDF 병합",
                    subtitle: "여러 PDF를 한 번에 합쳐서 페이지 정리"
                ) {
                    state.mergeMultiplePDFsFromWelcome()
                }

                WelcomeActionCard(
                    icon: "doc.badge.plus",
                    title: "새 PDF 문서",
                    subtitle: "빈 A4 문서에 텍스트·도형·서명 작성"
                ) {
                    state.createNewPDF()
                }

                WelcomeActionCard(
                    icon: "photo.stack",
                    title: "이미지로 PDF 만들기",
                    subtitle: "PNG · JPG · HEIC 이미지를 PDF로 변환"
                ) {
                    state.createPDFFromImages()
                }
            }

            // Drop zone hint
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .foregroundStyle(MonoTheme.inkSecondary)
                Text("또는 PDF 파일을 이 창으로 드래그해서 바로 여세요")
                    .font(.caption)
                    .foregroundStyle(MonoTheme.inkSecondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(MonoTheme.borderSubtle, style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )

            Spacer()

            HStack(spacing: 12) {
                featureBadge("병합 · 분할 · 회전")
                featureBadge("화이트아웃 & 텍스트 덮어쓰기")
                featureBadge("서명 · 형광펜 · 도형")
                featureBadge("텍스트 검색 · PNG 내보내기")
            }
            .padding(.bottom, 22)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(MonoTheme.surfaceWindow)
    }

    private func featureBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(MonoTheme.inkSecondary)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(MonoTheme.surfaceControl)
            .overlay(
                Capsule()
                    .stroke(MonoTheme.borderSubtle, lineWidth: 0.75)
            )
            .clipShape(Capsule())
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard !providers.isEmpty else { return false }
        let group = DispatchGroup()
        var droppedURLs: [URL] = []
        let lock = NSLock()

        for provider in providers {
            guard provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) else { continue }
            group.enter()
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                defer { group.leave() }
                if let data = item as? Data,
                   let url = URL(dataRepresentation: data, relativeTo: nil) {
                    lock.lock()
                    droppedURLs.append(url)
                    lock.unlock()
                } else if let url = item as? URL {
                    lock.lock()
                    droppedURLs.append(url)
                    lock.unlock()
                }
            }
        }

        group.notify(queue: .main) {
            guard !droppedURLs.isEmpty else { return }
            Task { @MainActor in
                state.openURLs(droppedURLs)
            }
        }
        return true
    }
}

private struct WelcomeActionCard: View {
    let icon: String
    let title: String
    let subtitle: String
    let action: () -> Void

    @ViewState private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 12) {
                ZStack {
                    RoundedRectangle(cornerRadius: 9)
                        .fill(isHovering ? MonoTheme.accentSolid : MonoTheme.surfaceControl)
                        .frame(width: 38, height: 38)

                    Image(systemName: icon)
                        .font(.system(size: 17, weight: .medium))
                        .foregroundStyle(isHovering ? MonoTheme.accentForeground : MonoTheme.inkPrimary)
                }

                VStack(alignment: .leading, spacing: 4) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(MonoTheme.inkPrimary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(MonoTheme.inkSecondary)
                        .multilineTextAlignment(.leading)
                        .lineLimit(2)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 118, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(MonoTheme.surfaceCard)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isHovering ? MonoTheme.borderStrong : MonoTheme.borderSubtle, lineWidth: isHovering ? 1.4 : 1)
            )
            .shadow(color: .black.opacity(isHovering ? 0.10 : 0.03), radius: isHovering ? 10 : 3, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
