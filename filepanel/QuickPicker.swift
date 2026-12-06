#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - 단축키

/// 전역 단축키 한 개 (키 코드 + 보조키)
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    /// NSEvent.ModifierFlags의 원시값 (⌘⌥⌃⇧만)
    var modifiers: UInt
    /// 기록할 때 보인 글자 (예: "Space", "F")
    var keyName: String

    /// 기본값 ⌃⌥Space: 시스템(Spotlight ⌘Space, 입력 소스 ⌃Space)·주요 앱과 겹치지 않는 조합
    static let defaultValue = Shortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue,
        keyName: "Space"
    )

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var displayString: String {
        var text = ""
        if modifierFlags.contains(.control) { text += "⌃" }
        if modifierFlags.contains(.option) { text += "⌥" }
        if modifierFlags.contains(.shift) { text += "⇧" }
        if modifierFlags.contains(.command) { text += "⌘" }
        return text + keyName
    }

    /// Carbon 단축키 등록에 쓰는 보조키 값
    var carbonModifiers: UInt32 {
        var value: UInt32 = 0
        if modifierFlags.contains(.command) { value |= UInt32(cmdKey) }
        if modifierFlags.contains(.option) { value |= UInt32(optionKey) }
        if modifierFlags.contains(.control) { value |= UInt32(controlKey) }
        if modifierFlags.contains(.shift) { value |= UInt32(shiftKey) }
        return value
    }

    /// 키 입력 이벤트로 단축키를 만든다. ⌘·⌥·⌃ 중 하나는 있어야 한다 (글자만으로는 타이핑과 겹침).
    init?(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        guard !flags.intersection([.command, .option, .control]).isEmpty else { return nil }
        keyCode = UInt32(event.keyCode)
        modifiers = flags.rawValue
        keyName = Self.name(for: event)
    }

    init(keyCode: UInt32, modifiers: UInt, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
    }

    private static func name(for event: NSEvent) -> String {
        switch Int(event.keyCode) {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_F1...kVK_F20 where event.specialKey != nil:
            return event.charactersIgnoringModifiers.flatMap { _ in "F\(functionKeyNumber(event.keyCode))" } ?? "F"
        default:
            return (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }

    private static func functionKeyNumber(_ keyCode: UInt16) -> Int {
        let codes = [kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
                     kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20]
        return (codes.firstIndex(of: Int(keyCode)) ?? 0) + 1
    }
}

/// 전역 단축키를 등록한다.
/// Carbon의 RegisterEventHotKey는 샌드박스에서도 동작하고 '손쉬운 사용' 권한을 요구하지 않는다
/// (다른 앱의 키 입력을 엿보는 게 아니라 이 조합 하나만 시스템에 예약하는 방식).
@Observable
final class HotKeyCenter {
    private static let shortcutKey = "QuickPickerShortcut"
    private static let enabledKey = "QuickPickerShortcutEnabled"

    var shortcut: Shortcut {
        didSet {
            if let data = try? JSONEncoder().encode(shortcut) {
                UserDefaults.standard.set(data, forKey: Self.shortcutKey)
            }
            register()
        }
    }

    var isEnabled: Bool {
        didSet {
            UserDefaults.standard.set(isEnabled, forKey: Self.enabledKey)
            register()
        }
    }

    /// 다른 앱이 이미 같은 조합을 쓰고 있어 등록에 실패했는지
    private(set) var registrationFailed = false

    @ObservationIgnored var onPress: (() -> Void)?
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?

    init() {
        let defaults = UserDefaults.standard
        shortcut = defaults.data(forKey: Self.shortcutKey).flatMap { try? JSONDecoder().decode(Shortcut.self, from: $0) }
            ?? .defaultValue
        isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
    }

    /// 단축키를 새로 기록하는 동안에는 잠시 풀어 둔다 (기존 조합을 누르면 기능 선택 화면이 뜨지 않게)
    func suspend() {
        unregister()
    }

    func register() {
        unregister()
        registrationFailed = false
        guard isEnabled else { return }
        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4650_4E4C), id: 1) // 'FPNL'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        registrationFailed = status != noErr
    }

    private func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
    }

    private func installHandlerIfNeeded() {
        guard handlerRef == nil else { return }
        var eventType = EventTypeSpec(eventClass: OSType(kEventClassKeyboard), eventKind: UInt32(kEventHotKeyPressed))
        InstallEventHandler(GetApplicationEventTarget(), { _, _, userData in
            guard let userData else { return noErr }
            let center = Unmanaged<HotKeyCenter>.fromOpaque(userData).takeUnretainedValue()
            // 단축키 이벤트는 메인 스레드의 이벤트 루프에서 온다
            MainActor.assumeIsolated { center.onPress?() }
            return noErr
        }, 1, &eventType, Unmanaged.passUnretained(self).toOpaque(), &handlerRef)
    }
}

// MARK: - 기능 선택 화면 (단축키로 여는 HUD)

/// 단축키를 누르면 화면 가운데에 뜨는 기능 선택 화면.
/// 세 기능 타일 중 하나에 파일을 끌어 놓으면 된다.
/// - 배경 제거·고화질: 놓는 즉시 처리해서 저장 위치에 저장 (클릭 없음)
/// - 파일 변환: 결과 형식을 골라야 하므로 같은 자리에서 변환 카드로 바뀐다
@Observable
final class QuickPickerController {
    enum TileState: Equatable {
        case idle
        case working
        case done(count: Int, files: [URL])
        case failed(String)
    }

    private(set) var isShowingConverter = false
    var targetedTool: FileTool?
    private(set) var states: [FileTool: TileState] = [:]

    @ObservationIgnored private var panel: QuickPickerPanel?
    @ObservationIgnored private let converterDropModel = FileDropModel()

    private static let pickerSize = NSSize(width: 540, height: 236)
    private static let converterSize = NSSize(width: EdgePanelController.contentWidth, height: EdgePanelController.panelHeight)

    var isVisible: Bool { panel?.isVisible == true }

    func toggle() {
        isVisible ? close() : show()
    }

    func show() {
        let panel = panel ?? makePanel()
        self.panel = panel
        isShowingConverter = false
        targetedTool = nil
        // 끝난 작업 결과는 지우고, 진행 중인 작업 표시는 남긴다
        states = states.filter { $0.value == .working }
        installContent(in: panel)

        // 마우스가 있는 화면 가운데, 약간 위쪽 (Spotlight와 비슷한 자리)
        let screen = NSScreen.screens.first { $0.frame.contains(NSEvent.mouseLocation) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = Self.pickerSize
            panel.setFrame(NSRect(x: visible.midX - size.width / 2, y: visible.midY + visible.height * 0.08,
                                  width: size.width, height: size.height), display: true)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func close() {
        panel?.orderOut(nil)
        isShowingConverter = false
    }

    // MARK: 동작

    /// 타일에 파일을 놓았을 때
    func drop(_ urls: [URL], on tool: FileTool) {
        targetedTool = nil
        guard !urls.isEmpty else { return }
        switch tool {
        case .convert:
            openConverter(with: urls)
        case .removeBackground, .upscale:
            process(urls, with: tool)
        }
    }

    /// 타일을 클릭했을 때: 변환은 변환 카드로, 나머지는 파일 선택 창을 띄워 바로 처리
    func select(_ tool: FileTool) {
        switch tool {
        case .convert:
            openConverter(with: [])
        case .removeBackground, .upscale:
            let open = NSOpenPanel()
            open.allowsMultipleSelection = true
            open.canChooseDirectories = false
            open.allowedContentTypes = ImageFormat.allCases.filter { tool.accepts($0) }.map(\.utType)
            open.message = "\(tool.title)할 이미지를 선택하세요"
            NSApp.activate()
            guard open.runModal() == .OK else { return }
            panel?.makeKeyAndOrderFront(nil)
            process(open.urls, with: tool)
        }
    }

    func revealInFinder(_ files: [URL]) {
        NSWorkspace.shared.activateFileViewerSelecting(files)
    }

    private func openConverter(with urls: [URL]) {
        guard let panel else { return }
        isShowingConverter = true
        installContent(in: panel)
        // 카드 크기로 바꾸되, 화면에서 보던 자리의 가운데를 유지한다
        let frame = panel.frame
        let size = Self.converterSize
        panel.setFrame(NSRect(x: frame.midX - size.width / 2, y: frame.maxY - size.height,
                              width: size.width, height: size.height), display: true, animate: true)
        converterDropModel.deliver(urls, tool: .convert)
    }

    private func process(_ urls: [URL], with tool: FileTool) {
        let files = urls.compactMap { url in ImageFormat.detect(at: url).map { (url: url, format: $0) } }
            .filter { tool.accepts($0.format) }
        guard !files.isEmpty else {
            states[tool] = .failed("이미지 파일만 할 수 있어요")
            return
        }
        guard let folder = SaveLocation.shared.folderForWriting() else {
            states[tool] = .failed("저장 위치를 고르지 않았어요")
            return
        }
        states[tool] = .working
        let factor = UpscaleFactor(rawValue: UserDefaults.standard.integer(forKey: "UpscaleFactor")) ?? .x2

        Task {
            let (saved, failedCount) = await Task.detached {
                var saved: [URL] = []
                var failedCount = 0
                for file in files {
                    do {
                        switch tool {
                        case .removeBackground:
                            saved.append(try await ImageTools.removeBackground(file.url, format: file.format, into: folder))
                        case .upscale:
                            saved.append(try await ImageTools.upscale(file.url, format: file.format, factor: factor, into: folder))
                        case .convert:
                            break
                        }
                    } catch {
                        failedCount += 1
                    }
                }
                return (saved, failedCount)
            }.value
            if saved.isEmpty {
                states[tool] = .failed(failedCount > 0 ? "처리하지 못했어요" : "처리할 파일이 없어요")
            } else {
                states[tool] = .done(count: saved.count, files: saved)
            }
        }
    }

    // MARK: 창 구성

    private func makePanel() -> QuickPickerPanel {
        let panel = QuickPickerPanel()
        panel.onCancel = { [weak self] in self?.close() }
        return panel
    }

    /// 기능 선택 화면 또는 변환 카드를 창에 넣는다. 파일 드롭은 AppKit 컨테이너가 받는다.
    private func installContent(in panel: QuickPickerPanel) {
        let size = isShowingConverter ? Self.converterSize : Self.pickerSize
        let rootView: AnyView = if isShowingConverter {
            AnyView(QuickPickerConverterCard(controller: self).environment(converterDropModel))
        } else {
            AnyView(QuickPickerView(controller: self))
        }
        let hosting = NSHostingView(rootView: rootView.frame(width: size.width, height: size.height))
        hosting.sizingOptions = []
        hosting.frame = NSRect(origin: .zero, size: size)
        hosting.autoresizingMask = [.width, .height]

        let container: NSView
        if isShowingConverter {
            let drop = DropContainerView(frame: hosting.frame)
            drop.dropModel = converterDropModel
            container = drop
        } else {
            let drop = QuickPickerDropView(frame: hosting.frame)
            drop.controller = self
            container = drop
        }
        container.autoresizingMask = [.width, .height]
        container.addSubview(hosting)
        panel.contentView = container
    }
}

/// 테두리 없는 떠 있는 창. 키 입력(Esc)을 받고, 다른 곳을 클릭하면 닫힌다.
private final class QuickPickerPanel: NSPanel {
    var onCancel: (() -> Void)?

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        isFloatingPanel = true
        level = .floating
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        backgroundColor = .clear
        isOpaque = false
        hasShadow = true
        hidesOnDeactivate = false
        isMovableByWindowBackground = true
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    // 다른 창을 클릭해 포커스를 잃으면 닫는다 (파일 선택 창이 떠 있는 동안은 제외)
    override func resignKey() {
        super.resignKey()
        DispatchQueue.main.async { [weak self] in
            guard let self, self.isVisible, NSApp.modalWindow == nil,
                  !(NSApp.keyWindow is NSOpenPanel), NSApp.keyWindow !== self else { return }
            self.onCancel?()
        }
    }
}

/// 기능 선택 화면의 드롭 처리. 마우스가 있는 칸(왼쪽부터 변환·배경 제거·고화질)의 기능으로 보낸다.
private final class QuickPickerDropView: NSView {
    weak var controller: QuickPickerController?

    override init(frame frameRect: NSRect) {
        super.init(frame: frameRect)
        registerForDraggedTypes([.fileURL])
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    private func tool(at sender: any NSDraggingInfo) -> FileTool {
        let x = convert(sender.draggingLocation, from: nil).x
        let index = min(max(Int(x / max(bounds.width, 1) * 3), 0), 2)
        return FileTool.allCases[index]
    }

    override func draggingEntered(_ sender: any NSDraggingInfo) -> NSDragOperation {
        draggingUpdated(sender)
    }

    override func draggingUpdated(_ sender: any NSDraggingInfo) -> NSDragOperation {
        guard !fileURLs(from: sender).isEmpty else { return [] }
        let tool = tool(at: sender)
        if controller?.targetedTool != tool { controller?.targetedTool = tool }
        return .copy
    }

    override func draggingExited(_ sender: (any NSDraggingInfo)?) {
        controller?.targetedTool = nil
    }

    override func performDragOperation(_ sender: any NSDraggingInfo) -> Bool {
        let urls = fileURLs(from: sender)
        guard !urls.isEmpty else { return false }
        let tool = tool(at: sender)
        // 드래그 처리 중에 창 크기를 바꾸면 드래그가 꼬이므로 콜백이 끝난 뒤 처리한다
        DispatchQueue.main.async { [weak self] in self?.controller?.drop(urls, on: tool) }
        return true
    }

    private func fileURLs(from sender: any NSDraggingInfo) -> [URL] {
        sender.draggingPasteboard.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL] ?? []
    }
}

// MARK: - 화면

/// 가장자리 카드와 같은 유리 느낌의 배경
private struct GlassCardBackground: ViewModifier {
    let cornerRadius: CGFloat

    func body(content: Content) -> some View {
        content
            .background {
                ZStack {
                    Rectangle().fill(.ultraThinMaterial)
                    LinearGradient(colors: [.white.opacity(0.14), .white.opacity(0.03), .clear], startPoint: .top, endPoint: .center)
                }
            }
            .clipShape(.rect(cornerRadius: cornerRadius))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius)
                    .strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.45), .white.opacity(0.10), .white.opacity(0.22)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 1
                    )
            }
    }
}

private struct QuickPickerView: View {
    let controller: QuickPickerController

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("파일을 원하는 기능 위에 놓으세요")
                    .font(.headline)
                Spacer()
                Text("1 · 2 · 3 으로 선택 · esc 닫기")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
            }
            HStack(spacing: 10) {
                ForEach(Array(FileTool.allCases.enumerated()), id: \.element) { index, tool in
                    QuickPickerTile(
                        tool: tool,
                        number: index + 1,
                        isTargeted: controller.targetedTool == tool,
                        state: controller.states[tool] ?? .idle,
                        onSelect: { controller.select(tool) },
                        onReveal: { controller.revealInFinder($0) }
                    )
                    .keyboardShortcut(KeyEquivalent(Character("\(index + 1)")), modifiers: [])
                }
            }
        }
        .padding(16)
        .modifier(GlassCardBackground(cornerRadius: 22))
        .animation(.snappy(duration: 0.18), value: controller.targetedTool)
    }
}

private struct QuickPickerTile: View {
    let tool: FileTool
    let number: Int
    let isTargeted: Bool
    let state: QuickPickerController.TileState
    let onSelect: () -> Void
    let onReveal: ([URL]) -> Void

    var body: some View {
        Button(action: onSelect) {
            VStack(spacing: 8) {
                Group {
                    switch state {
                    case .working:
                        ProgressView().controlSize(.regular)
                    case .done:
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                    case .failed:
                        Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
                    case .idle:
                        Image(systemName: tool.symbol).foregroundStyle(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.primary))
                    }
                }
                .font(.system(size: 30, weight: .light))
                .frame(height: 38)

                Text(tool.title)
                    .font(.callout.weight(.semibold))
                Text(caption)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.center)
            }
            .padding(10)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(isTargeted ? AnyShapeStyle(.tint.opacity(0.16)) : AnyShapeStyle(.fill.quaternary), in: .rect(cornerRadius: 14))
            .overlay {
                RoundedRectangle(cornerRadius: 14)
                    .strokeBorder(isTargeted ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator),
                                  style: StrokeStyle(lineWidth: isTargeted ? 2 : 1, dash: isTargeted ? [] : [5, 4]))
            }
            .overlay(alignment: .topLeading) {
                Text("\(number)")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .padding(8)
            }
            .overlay(alignment: .bottom) {
                if case .done(_, let files) = state {
                    Button("Finder에서 보기") { onReveal(files) }
                        .buttonStyle(.link)
                        .font(.caption)
                        .padding(.bottom, 6)
                }
            }
            .contentShape(.rect(cornerRadius: 14))
        }
        .buttonStyle(.plain)
        .frame(height: 168)
        .accessibilityLabel(tool.title)
        .accessibilityHint("파일을 끌어 놓거나 눌러서 선택")
    }

    private var caption: String {
        switch state {
        case .idle: tool.subtitle
        case .working: "처리 중…"
        case .done(let count, _): "\(count)개를 ‘\(SaveLocation.shared.displayName)’에 저장했어요"
        case .failed(let message): message
        }
    }
}

/// 기능 선택 화면에서 변환을 고르면 보이는 변환 카드 (가장자리 패널과 같은 화면)
private struct QuickPickerConverterCard: View {
    let controller: QuickPickerController

    var body: some View {
        ContentView()
            .modifier(GlassCardBackground(cornerRadius: 20))
    }
}
#endif
