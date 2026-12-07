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
                case .hwpx:
                    HWPXEditorView(state: state)
                case .hwp:
                    HWPViewerView(state: state)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if let toast = state.statusToast {
                HStack(spacing: 8) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                    Text(toast)
                        .font(.callout)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(.ultraThickMaterial)
                .clipShape(Capsule())
                .shadow(color: .black.opacity(0.18), radius: 8, y: 3)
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
                .help("PDF, HWPX, HWP 파일 열기 (⌘O)")
            }

            ToolbarItemGroup(placement: .primaryAction) {
                if state.mode == .pdf || state.mode == .hwpx {
                    Button {
                        state.saveDocument()
                    } label: {
                        Label("저장", systemImage: "square.and.arrow.down")
                    }
                    .help("현재 문서 저장 (⌘S)")

                    Button {
                        state.saveDocumentAs()
                    } label: {
                        Label("다른 이름으로 저장", systemImage: "square.and.arrow.down.on.square")
                    }
                }
            }
        }
        .onDrop(of: [.fileURL], isTargeted: $isDropTargeted) { providers in
            handleDrop(providers: providers)
        }
        .overlay {
            if isDropTargeted {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(Color.accentColor, style: StrokeStyle(lineWidth: 3, dash: [8, 6]))
                    .background(Color.accentColor.opacity(0.08))
                    .overlay(
                        VStack(spacing: 8) {
                            Image(systemName: "arrow.down.doc.fill")
                                .font(.system(size: 40))
                                .foregroundStyle(Color.accentColor)
                            Text("PDF, HWPX, HWP 파일을 놓아서 열기")
                                .font(.title3.weight(.semibold))
                        }
                    )
                    .padding(16)
                    .allowsHitTesting(false)
            }
        }
        .alert("오류", isPresented: Binding(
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
            return "DocStudio — PDF · HWPX 통합 편집기"
        }
        return state.isDirty ? "\(state.documentTitle) — 편집됨" : state.documentTitle
    }

    // MARK: - Welcome Studio Screen

    private var welcomeView: some View {
        VStack(spacing: 28) {
            Spacer()

            VStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 20)
                        .fill(
                            LinearGradient(
                                colors: [Color(red: 0.14, green: 0.44, blue: 0.94), Color(red: 0.25, green: 0.62, blue: 0.98)],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                        .frame(width: 72, height: 72)
                        .shadow(color: .blue.opacity(0.3), radius: 12, y: 4)

                    Image(systemName: "doc.text.fill.viewfinder")
                        .font(.system(size: 34, weight: .semibold))
                        .foregroundStyle(.white)
                }

                Text("DocStudio")
                    .font(.system(size: 30, weight: .bold))

                Text("macOS용 PDF · HWPX 통합 문서 편집기 & 구형 HWP 뷰어")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }

            // Action Cards
            LazyVGrid(columns: [GridItem(.fixed(240), spacing: 16), GridItem(.fixed(240), spacing: 16)], spacing: 16) {
                WelcomeActionCard(
                    icon: "folder.badge.plus",
                    accent: .blue,
                    title: "문서 열기",
                    subtitle: "PDF, HWPX, 구형 HWP 파일 열기"
                ) {
                    state.openFileDialog()
                }

                WelcomeActionCard(
                    icon: "doc.on.doc.fill",
                    accent: .indigo,
                    title: "PDF 여러 개 병합",
                    subtitle: "여러 PDF를 한 번에 합쳐서 편집"
                ) {
                    state.mergeMultiplePDFsFromWelcome()
                }

                WelcomeActionCard(
                    icon: "doc.badge.plus",
                    accent: .teal,
                    title: "새 PDF 문서",
                    subtitle: "빈 A4 PDF에 텍스트·서명·도형 작성"
                ) {
                    state.createNewPDF()
                }

                WelcomeActionCard(
                    icon: "square.and.pencil",
                    accent: .orange,
                    title: "새 HWPX 문서",
                    subtitle: "한글(HWPX) 본문·표 작성 및 PDF 변환"
                ) {
                    state.createNewHWPX()
                }
            }

            // Drop zone hint
            HStack(spacing: 8) {
                Image(systemName: "arrow.down.doc")
                    .foregroundStyle(.secondary)
                Text("또는 PDF · HWPX · HWP 파일을 이 창으로 드래그해서 바로 여세요")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .background(
                RoundedRectangle(cornerRadius: 10)
                    .strokeBorder(Color.gray.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [5, 4]))
            )

            Spacer()

            HStack(spacing: 18) {
                featureBadge("PDF 병합·분할·회전")
                featureBadge("화이트아웃 & 텍스트 덮어쓰기")
                featureBadge("서명·형광펜·도형")
                featureBadge("HWPX 본문·표 편집")
                featureBadge("HWP → HWPX/PDF 변환")
            }
            .padding(.bottom, 22)
        }
        .padding(30)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }

    private func featureBadge(_ text: String) -> some View {
        Text(text)
            .font(.caption2)
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.gray.opacity(0.1))
            .clipShape(Capsule())
    }

    private func handleDrop(providers: [NSItemProvider]) -> Bool {
        guard let provider = providers.first else { return false }
        provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
            guard let data = item as? Data,
                  let url = URL(dataRepresentation: data, relativeTo: nil) else { return }
            Task { @MainActor in
                state.openURL(url)
            }
        }
        return true
    }
}

private struct WelcomeActionCard: View {
    let icon: String
    let accent: Color
    let title: String
    let subtitle: String
    let action: () -> Void

    @ViewState private var isHovering: Bool = false

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 10) {
                Image(systemName: icon)
                    .font(.system(size: 24, weight: .medium))
                    .foregroundStyle(accent)

                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.leading)
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, minHeight: 108, alignment: .topLeading)
            .background(
                RoundedRectangle(cornerRadius: 12)
                    .fill(Color(nsColor: .controlBackgroundColor))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12)
                    .stroke(isHovering ? accent.opacity(0.75) : Color.gray.opacity(0.22), lineWidth: isHovering ? 1.5 : 1)
            )
            .shadow(color: .black.opacity(isHovering ? 0.1 : 0.04), radius: isHovering ? 8 : 3, y: 2)
        }
        .buttonStyle(.plain)
        .onHover { isHovering = $0 }
    }
}
