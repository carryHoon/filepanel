#if os(macOS)
import AppKit
import SwiftUI

/// 모든 탭이 같은 폭을 쓰도록
private let settingsWidth: CGFloat = 460

// MARK: - 일반

struct GeneralSettingsView: View {
    let controller: EdgePanelController

    private var launchAtLogin: LaunchAtLogin { controller.launchAtLogin }
    private let saveLocation = SaveLocation.shared

    var body: some View {
        Form {
            Section {
                Toggle("로그인 시 자동으로 열기", isOn: launchAtLoginBinding)
            } footer: {
                Group {
                    if launchAtLogin.needsApproval {
                        // 등록은 됐지만 시스템 설정에서 허용해야 실제로 실행된다
                        VStack(alignment: .leading, spacing: 4) {
                            Label("시스템 설정에서 허용해야 자동으로 열려요.", systemImage: "exclamationmark.triangle.fill")
                                .foregroundStyle(.orange)
                            Button("로그인 항목 설정 열기") { launchAtLogin.openLoginItemsSettings() }
                                .buttonStyle(.link)
                        }
                    } else if let error = launchAtLogin.lastError {
                        Label("설정을 바꾸지 못했어요: \(error)", systemImage: "exclamationmark.triangle.fill")
                            .foregroundStyle(.orange)
                    } else {
                        Text("시스템 설정 → 일반 → 로그인 항목에서도 바꿀 수 있어요.")
                            .foregroundStyle(.secondary)
                    }
                }
                .font(.callout)
            }

            Section {
                LabeledContent("저장 위치") {
                    HStack(spacing: 8) {
                        Label(saveLocation.displayName, systemImage: "folder.fill")
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(saveLocation.pathDescription)
                        Button("변경…") { saveLocation.choose() }
                    }
                }
            } header: {
                Text("변환한 파일")
            } footer: {
                VStack(alignment: .leading, spacing: 4) {
                    if saveLocation.folder == nil {
                        Text("처음 변환할 때 저장할 폴더를 물어봐요. 한 번 고르면 다음부터는 묻지 않아요.")
                    } else {
                        Text("변환할 때마다 묻지 않고 여기에 바로 저장해요.")
                    }
                    Text("고른 폴더에만 저장할 수 있도록 허용돼요.")
                }
                .font(.callout)
                .foregroundStyle(.secondary)
            }

            if let hotKeys = controller.hotKeys {
                ShortcutSection(hotKeys: hotKeys)
            }

            Section {
                Toggle("화면 가장자리 탭", isOn: Binding(
                    get: { controller.isTabVisible },
                    set: { controller.isTabVisible = $0 }
                ))

                if let menuBar = controller.menuBar {
                    Toggle("메뉴 막대 아이콘", isOn: Binding(
                        get: { menuBar.isVisible },
                        set: { menuBar.isVisible = $0 }
                    ))
                }
            } header: {
                Text("표시 위치")
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    // 둘 다 꺼도 된다. 앱을 다시 열면 이 설정 창이 열리므로 언제든 되돌릴 수 있다.
                    if isEverythingHidden {
                        Label("지금은 탭과 메뉴 막대 아이콘이 모두 꺼져 있어서 변환 화면을 열 수 없어요.", systemImage: "eye.slash")
                            .foregroundStyle(.orange)
                        if launchAtLogin.isEnabled || launchAtLogin.needsApproval {
                            Text("로그인 시 자동 실행이 켜져 있어서, 로그인할 때마다 보이지 않게 실행돼요.")
                                .foregroundStyle(.secondary)
                        }
                    }
                    Text("Finder나 Spotlight에서 앱을 다시 열면 언제든 이 설정 창이 열려요.")
                        .foregroundStyle(.secondary)
                }
                .font(.callout)
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    /// 승인 대기 중이어도 사용자가 켠 상태로 보이게 한다 (끄면 등록 해제)
    private var launchAtLoginBinding: Binding<Bool> {
        Binding(
            get: { launchAtLogin.isEnabled || launchAtLogin.needsApproval },
            set: { launchAtLogin.setEnabled($0) }
        )
    }

    private var isEverythingHidden: Bool {
        !controller.isTabVisible && !(controller.menuBar?.isVisible ?? false)
    }
}

// MARK: - 단축키

/// 단축키 설정: 누르면 기능 선택 화면(변환·배경 제거·고화질)이 뜬다
private struct ShortcutSection: View {
    @Bindable var hotKeys: HotKeyCenter
    @State private var isRecording = false
    @State private var monitor: Any?
    /// 기록 중에 보조키 하나만 눌려 있는 상태 (떼면 보조키 단축키로 정한다)
    @State private var pendingModifier: UInt16?
    @State private var modelState = SuperResolution.modelState
    @State private var isDownloadingModel = false
    /// 모델 내려받기에 실패한 이유 (실패해도 조용히 넘어가지 않고 보여준다)
    @State private var modelDownloadError: String?

    var body: some View {
        Section {
            Toggle("단축키로 기능 선택 열기", isOn: $hotKeys.isEnabled)
            LabeledContent("단축키") {
                HStack(spacing: 8) {
                    Button(isRecording ? "키를 누르세요…" : hotKeys.shortcut.displayString) {
                        isRecording ? stopRecording() : startRecording()
                    }
                    .monospaced()
                    if hotKeys.shortcut != .defaultValue && !isRecording {
                        Button("기본값") { hotKeys.shortcut = .defaultValue }
                            .buttonStyle(.link)
                    }
                }
            }
            .disabled(!hotKeys.isEnabled)

            if modelState != .unsupported {
                LabeledContent("고화질 AI 모델") {
                    switch modelState {
                    case .ready:
                        Label("준비됨", systemImage: "checkmark.circle.fill").foregroundStyle(.green)
                    case .downloading:
                        ProgressView().controlSize(.small)
                    default:
                        Button(isDownloadingModel ? "받는 중…" : "내려받기") { downloadModel() }
                            .disabled(isDownloadingModel)
                    }
                }
            }
        } header: {
            Text("빠른 실행")
        } footer: {
            VStack(alignment: .leading, spacing: 4) {
                if hotKeys.needsInputMonitoringPermission {
                    // 보조키 하나만 쓰는 단축키는 키보드 입력을 지켜봐야 해서 '입력 모니터링' 허용이 필요하다
                    VStack(alignment: .leading, spacing: 4) {
                        Label("보조키 하나만 쓰는 단축키는 ‘입력 모니터링’ 허용이 필요해요.", systemImage: "lock.shield")
                            .foregroundStyle(.orange)
                        Text("파일킷은 이 보조키가 단독으로 눌렸는지만 확인하고, 입력한 내용은 읽거나 저장하지 않아요.")
                            .foregroundStyle(.secondary)
                        HStack(spacing: 12) {
                            Button("입력 모니터링 설정 열기") { hotKeys.openInputMonitoringSettings() }
                                .buttonStyle(.link)
                            Button("허용했어요, 다시 확인") { hotKeys.register() }
                                .buttonStyle(.link)
                        }
                    }
                } else if hotKeys.registrationFailed {
                    Label("다른 앱이 이 단축키를 쓰고 있어요. 다른 키로 바꿔 주세요.", systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                } else if hotKeys.shortcut.blocksTyping {
                    Label("‘\(hotKeys.shortcut.keyName)’ 키를 단독으로 쓰면 다른 앱에서 이 글자를 입력할 수 없어요. F1~F12 같은 기능 키나 보조키를 추천해요.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Text("키 하나(F5 등), 보조키 하나(⌃ 등), 조합(⌃⌥Space 등) 모두 쓸 수 있어요. 단축키를 누르고 파일을 원하는 기능 위에 놓으면 돼요.")
                    .foregroundStyle(.secondary)
                if let modelDownloadError {
                    Label("AI 모델을 받지 못했어요: \(modelDownloadError)\n모델이 없어도 기본 방식으로 고화질 변환을 할 수 있어요.",
                          systemImage: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                if modelState == .needsDownload {
                    Text("AI 모델을 받으면 고화질 변환이 더 선명해져요. 모델이 없으면 기본 방식으로 키워요.")
                        .foregroundStyle(.secondary)
                }
            }
            .font(.callout)
        }
        .onDisappear(perform: stopRecording)
    }

    private func startRecording() {
        isRecording = true
        pendingModifier = nil
        hotKeys.suspend()
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.keyDown, .flagsChanged]) { event in
            switch event.type {
            case .keyDown:
                pendingModifier = nil
                if event.keyCode == 53 && event.modifierFlags.intersection(.deviceIndependentFlagsMask).isEmpty {
                    stopRecording() // esc 단독: 취소
                } else {
                    hotKeys.shortcut = Shortcut(event: event)
                    stopRecording()
                }
                return nil
            case .flagsChanged:
                let flags = event.modifierFlags.intersection([.command, .option, .control, .shift, .function])
                if Shortcut.modifierKeys[Int(event.keyCode)]?.flag == flags {
                    // 보조키 하나만 눌림: 다른 키 없이 떼면 그 보조키를 단축키로
                    pendingModifier = event.keyCode
                } else if flags.isEmpty, let pending = pendingModifier, let shortcut = Shortcut(modifierKeyCode: pending) {
                    hotKeys.shortcut = shortcut
                    stopRecording()
                } else {
                    pendingModifier = nil
                }
                return event
            default:
                return event
            }
        }
    }

    private func stopRecording() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        if isRecording { hotKeys.register() }
        isRecording = false
        pendingModifier = nil
    }

    private func downloadModel() {
        isDownloadingModel = true
        modelDownloadError = nil
        Task {
            do {
                try await SuperResolution.downloadModel()
            } catch {
                modelDownloadError = error.localizedDescription
            }
            isDownloadingModel = false
            modelState = SuperResolution.modelState
        }
    }
}

// MARK: - 가장자리 탭

struct EdgeTabSettingsView: View {
    @Bindable var controller: EdgePanelController

    var body: some View {
        Form {
            Section {
                Picker("가장자리", selection: $controller.edge) {
                    ForEach(PanelEdge.allCases) { edge in
                        Text(edge.displayName).tag(edge)
                    }
                }
                .pickerStyle(.segmented)

                Picker("모니터", selection: displayBinding) {
                    ForEach(controller.availableScreens, id: \.id) { screen in
                        Text(screen.name).tag(Optional(screen.id))
                    }
                }

                LabeledContent("세로 위치") {
                    Button("가운데로 되돌리기") { controller.resetVerticalPosition() }
                }
            } footer: {
                VStack(alignment: .leading, spacing: 6) {
                    if !controller.isTabVisible {
                        Label("가장자리 탭이 꺼져 있어요. 일반 탭에서 켤 수 있어요.", systemImage: "eye.slash")
                            .foregroundStyle(.secondary)
                    }
                    Text("탭을 위아래로 끌면 원하는 위치로 옮길 수 있어요.")
                        .foregroundStyle(.secondary)
                    if controller.edgeBordersAnotherScreen {
                        Label(
                            "이 가장자리 바로 옆에 다른 모니터가 있어서, 마우스가 넘어가 탭을 누르기 어려울 수 있어요.",
                            systemImage: "exclamationmark.triangle.fill"
                        )
                        .foregroundStyle(.orange)
                    }
                }
                .font(.callout)
            }
            .disabled(!controller.isTabVisible)
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
    }

    private var displayBinding: Binding<CGDirectDisplayID?> {
        Binding(
            get: { controller.selectedDisplayID },
            set: { newValue in
                if let newValue { controller.moveToScreen(newValue) }
            }
        )
    }
}

// MARK: - 정보

struct AboutSettingsView: View {
    private var version: String {
        let info = Bundle.main.infoDictionary
        let short = info?["CFBundleShortVersionString"] as? String ?? "–"
        let build = info?["CFBundleVersion"] as? String ?? "–"
        return "버전 \(short) (\(build))"
    }

    /// 받을 수 있는 형식
    private var inputSummary: (images: String, documents: String) {
        let inputs = ImageFormat.allCases
        let documents = inputs.filter { $0.isDocument || $0 == .pdf }
        let images = inputs.filter { !documents.contains($0) }
        return (images.map(\.displayName).joined(separator: ", "), documents.map(\.displayName).joined(separator: ", "))
    }

    var body: some View {
        Form {
            Section {
                HStack(spacing: 14) {
                    Image(nsImage: NSApp.applicationIconImage)
                        .resizable()
                        .frame(width: 56, height: 56)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("파일킷")
                            .font(.title3.weight(.semibold))
                        Text(version)
                            .foregroundStyle(.secondary)
                        Text("파일 변환 · 배경 제거 · 고화질 변환을 한곳에서")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 4)
            }

            Section("받는 형식") {
                LabeledContent("이미지") {
                    Text(inputSummary.images).multilineTextAlignment(.trailing)
                }
                LabeledContent("문서") {
                    Text(inputSummary.documents).multilineTextAlignment(.trailing)
                }
            }

            Section("변환 결과") {
                ForEach(ImageFormat.outputSections(for: [ImageFormat]()), id: \.title) { section in
                    LabeledContent(section.title) {
                        Text(section.formats.map(\.displayName).joined(separator: ", "))
                            .multilineTextAlignment(.trailing)
                    }
                }
            }

            Section {
                HStack {
                    Spacer()
                    Button("파일킷 종료") { NSApp.terminate(nil) }
                }
            }
        }
        .formStyle(.grouped)
        .frame(width: settingsWidth)
        .fixedSize(horizontal: false, vertical: true)
    }
}

#Preview("일반") {
    GeneralSettingsView(controller: EdgePanelController())
}

#Preview("가장자리 탭") {
    EdgeTabSettingsView(controller: EdgePanelController())
}

#Preview("정보") {
    AboutSettingsView()
}
#endif
