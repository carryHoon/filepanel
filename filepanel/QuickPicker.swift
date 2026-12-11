#if os(macOS)
import AppKit
import Carbon.HIToolbox
import SwiftUI

// MARK: - 단축키

/// 전역 단축키 한 개. 세 가지 형태를 지원한다.
/// - 조합키: ⌃⌥Space 처럼 보조키 + 키
/// - 단일 키: F5, Z 처럼 키 하나
/// - 보조키만: ⌃ 처럼 보조키 하나를 눌렀다 떼기
struct Shortcut: Codable, Equatable {
    var keyCode: UInt32
    /// NSEvent.ModifierFlags의 원시값 (⌘⌥⌃⇧만)
    var modifiers: UInt
    /// 기록할 때 보인 글자 (예: "Space", "F")
    var keyName: String
    /// 보조키 하나만 눌렀다 떼는 단축키인지 (예전에 저장한 값에는 없어서 옵셔널)
    var isModifierOnly: Bool?

    var modifierOnly: Bool { isModifierOnly == true }

    /// 글자·숫자·띄어쓰기처럼 타이핑에 쓰는 키를 보조키 없이 지정했는지.
    /// 이런 키는 다른 앱에서 그 글자를 입력할 수 없게 되므로 설정에서 경고한다.
    var blocksTyping: Bool {
        guard !modifierOnly, modifierFlags.intersection([.command, .option, .control]).isEmpty else { return false }
        return !Self.functionKeys.contains(Int(keyCode)) && ![kVK_Escape, kVK_Help, kVK_Home, kVK_End, kVK_PageUp, kVK_PageDown].contains(Int(keyCode))
    }

    /// 기본값 ⌃⌥Space: 시스템(Spotlight ⌘Space, 입력 소스 ⌃Space)·주요 앱과 겹치지 않는 조합
    static let defaultValue = Shortcut(
        keyCode: UInt32(kVK_Space),
        modifiers: NSEvent.ModifierFlags([.control, .option]).rawValue,
        keyName: "Space"
    )

    var modifierFlags: NSEvent.ModifierFlags { NSEvent.ModifierFlags(rawValue: modifiers) }

    var displayString: String {
        if modifierOnly { return keyName }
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

    /// 키 입력 이벤트로 단축키를 만든다 (보조키 없이 키 하나도 된다)
    init(event: NSEvent) {
        let flags = event.modifierFlags.intersection([.command, .option, .control, .shift])
        keyCode = UInt32(event.keyCode)
        modifiers = flags.rawValue
        keyName = Self.name(for: event)
    }

    /// 보조키 하나만 눌렀다 뗀 것으로 단축키를 만든다
    init?(modifierKeyCode: UInt16) {
        guard let entry = Self.modifierKeys[Int(modifierKeyCode)] else { return nil }
        keyCode = UInt32(modifierKeyCode)
        modifiers = entry.flag.rawValue
        keyName = entry.name
        isModifierOnly = true
    }

    /// 보조키 키 코드 → (플래그, 표시 이름). 왼쪽·오른쪽 키를 같은 것으로 본다.
    static let modifierKeys: [Int: (flag: NSEvent.ModifierFlags, name: String)] = [
        kVK_Control: (.control, "⌃ Control"), kVK_RightControl: (.control, "⌃ Control"),
        kVK_Option: (.option, "⌥ Option"), kVK_RightOption: (.option, "⌥ Option"),
        kVK_Command: (.command, "⌘ Command"), kVK_RightCommand: (.command, "⌘ Command"),
        kVK_Shift: (.shift, "⇧ Shift"), kVK_RightShift: (.shift, "⇧ Shift"),
        kVK_Function: (.function, "fn"),
    ]

    init(keyCode: UInt32, modifiers: UInt, keyName: String) {
        self.keyCode = keyCode
        self.modifiers = modifiers
        self.keyName = keyName
        isModifierOnly = nil
    }

    private static let functionKeys = [
        kVK_F1, kVK_F2, kVK_F3, kVK_F4, kVK_F5, kVK_F6, kVK_F7, kVK_F8, kVK_F9, kVK_F10,
        kVK_F11, kVK_F12, kVK_F13, kVK_F14, kVK_F15, kVK_F16, kVK_F17, kVK_F18, kVK_F19, kVK_F20,
    ]

    private static func name(for event: NSEvent) -> String {
        let code = Int(event.keyCode)
        if let index = functionKeys.firstIndex(of: code) { return "F\(index + 1)" }
        switch code {
        case kVK_Space: return "Space"
        case kVK_Return: return "↩"
        case kVK_Tab: return "⇥"
        case kVK_LeftArrow: return "←"
        case kVK_RightArrow: return "→"
        case kVK_UpArrow: return "↑"
        case kVK_DownArrow: return "↓"
        case kVK_Escape: return "esc"
        default: return (event.charactersIgnoringModifiers ?? "?").uppercased()
        }
    }
}

/// 전역 단축키를 등록한다.
/// - 일반 단축키(조합키·단일 키): Carbon의 RegisterEventHotKey. 샌드박스에서도 동작하고 권한이 필요 없다
///   (다른 앱의 키 입력을 엿보는 게 아니라 이 키 하나만 시스템에 예약하는 방식).
/// - 보조키만(⌃ 한 번 누르기 등): 시스템에 '예약'할 방법이 없어서 키보드 입력을 지켜봐야 하고,
///   그래서 macOS의 '입력 모니터링' 권한이 필요하다. 이 경우에만 권한을 요청한다.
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
    /// 보조키 단축키를 쓰려면 '입력 모니터링' 권한이 필요한데 아직 허용되지 않았는지
    private(set) var needsInputMonitoringPermission = false

    @ObservationIgnored var onPress: (() -> Void)?
    @ObservationIgnored private var hotKeyRef: EventHotKeyRef?
    @ObservationIgnored private var handlerRef: EventHandlerRef?
    @ObservationIgnored private var modifierTap: ModifierTapMonitor?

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
        needsInputMonitoringPermission = false
        guard isEnabled else { return }

        if shortcut.modifierOnly {
            // 권한이 없으면 시스템 요청 창을 띄운다 (한 번만 뜨고, 이후엔 시스템 설정에서 켜야 한다)
            guard CGPreflightListenEventAccess() || CGRequestListenEventAccess() else {
                needsInputMonitoringPermission = true
                return
            }
            let monitor = ModifierTapMonitor(flag: shortcut.modifierFlags) { [weak self] in self?.onPress?() }
            registrationFailed = !monitor.start()
            modifierTap = monitor
            return
        }

        installHandlerIfNeeded()
        let id = EventHotKeyID(signature: OSType(0x4650_4E4C), id: 1) // 'FPNL'
        let status = RegisterEventHotKey(shortcut.keyCode, shortcut.carbonModifiers, id, GetApplicationEventTarget(), 0, &hotKeyRef)
        registrationFailed = status != noErr
    }

    private func unregister() {
        if let hotKeyRef { UnregisterEventHotKey(hotKeyRef) }
        hotKeyRef = nil
        modifierTap?.stop()
        modifierTap = nil
    }

    /// 시스템 설정 → 개인정보 보호 및 보안 → 입력 모니터링
    func openInputMonitoringSettings() {
        if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_ListenEvent") {
            NSWorkspace.shared.open(url)
        }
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

/// 보조키 하나를 '단독으로' 눌렀다 떼는 것을 감지한다.
/// 다른 키나 마우스와 함께 쓰면(⌃C, ⌃+클릭 등) 무시하고, 길게 누르다 떼도 무시한다.
/// 키 입력 내용은 읽지 않고 보조키 상태 변화만 보며, 입력을 가로채지 않는 '듣기 전용'이다.
final class ModifierTapMonitor {
    private let flag: NSEvent.ModifierFlags
    private let action: () -> Void
    private var tap: CFMachPort?
    private var source: CFRunLoopSource?
    private var pressedAt: TimeInterval?

    /// 이보다 오래 누르고 있다 떼면 단축키로 보지 않는다
    private static let maxTapDuration: TimeInterval = 0.4

    init(flag: NSEvent.ModifierFlags, action: @escaping () -> Void) {
        self.flag = flag
        self.action = action
    }

    func start() -> Bool {
        let types: [CGEventType] = [.flagsChanged, .keyDown, .leftMouseDown, .rightMouseDown, .otherMouseDown, .scrollWheel]
        let mask = types.reduce(CGEventMask(0)) { $0 | (1 << CGEventMask($1.rawValue)) }
        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap, place: .tailAppendEventTap, options: .listenOnly,
            eventsOfInterest: mask,
            callback: { _, type, event, userInfo in
                if let userInfo {
                    let monitor = Unmanaged<ModifierTapMonitor>.fromOpaque(userInfo).takeUnretainedValue()
                    MainActor.assumeIsolated { monitor.handle(type, event) }
                }
                return Unmanaged.passUnretained(event)
            },
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else { return false }
        self.tap = tap
        source = CFMachPortCreateRunLoopSource(nil, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)
        return true
    }

    func stop() {
        if let tap { CGEvent.tapEnable(tap: tap, enable: false) }
        if let source { CFRunLoopRemoveSource(CFRunLoopGetMain(), source, .commonModes) }
        tap = nil
        source = nil
    }

    private func handle(_ type: CGEventType, _ event: CGEvent) {
        switch type {
        case .tapDisabledByTimeout, .tapDisabledByUserInput:
            // 시스템이 탭을 잠시 끈 경우 다시 켠다
            if let tap { CGEvent.tapEnable(tap: tap, enable: true) }
        case .flagsChanged:
            let flags = NSEvent.ModifierFlags(rawValue: UInt(event.flags.rawValue))
                .intersection([.command, .option, .control, .shift, .function])
            if flags == flag {
                // 이 보조키만 눌린 상태로 막 들어옴
                pressedAt = ProcessInfo.processInfo.systemUptime
            } else if flags.isEmpty, let pressedAt,
                      ProcessInfo.processInfo.systemUptime - pressedAt < Self.maxTapDuration {
                self.pressedAt = nil
                action()
            } else {
                // 다른 보조키가 섞이면 단독 누르기가 아니다
                pressedAt = nil
            }
        default:
            // 보조키를 누른 채 다른 키를 치거나 클릭하면 단축키가 아니다
            pressedAt = nil
        }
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
    @ObservationIgnored private let outsideClicks = OutsideClickMonitor()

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

        // 단축키를 누른 순간의 마우스 위치를 가운데로 띄운다 (화면 밖으로는 나가지 않게)
        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first { NSMouseInRect(mouse, $0.frame, false) } ?? NSScreen.main
        if let visible = screen?.visibleFrame {
            let size = Self.pickerSize
            let x = min(max(mouse.x - size.width / 2, visible.minX + 8), visible.maxX - size.width - 8)
            let y = min(max(mouse.y - size.height / 2, visible.minY + 8), visible.maxY - size.height - 8)
            panel.setFrame(NSRect(x: x, y: y, width: size.width, height: size.height), display: true)
        }
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        outsideClicks.start { [weak self] in self?.close() }
    }

    func close() {
        outsideClicks.stop()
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

    /// 타일을 클릭하거나 1·2·3을 눌렀을 때: 세 기능 모두 바로 파일 선택 창을 띄운다.
    /// 배경 제거·고화질은 고르는 즉시 처리하고, 변환은 결과 형식을 골라야 해서 파일이 담긴 변환 카드로 넘어간다.
    func select(_ tool: FileTool) {
        let open = NSOpenPanel()
        open.allowsMultipleSelection = true
        open.canChooseDirectories = false
        open.allowedContentTypes = ImageFormat.allCases.filter { tool.accepts($0) }.map(\.utType)
        open.message = tool == .convert ? "변환할 파일을 선택하세요" : "\(tool.title)할 이미지를 선택하세요"
        NSApp.activate()
        guard open.runModal() == .OK, !open.urls.isEmpty else { return }
        panel?.makeKeyAndOrderFront(nil)
        drop(open.urls, on: tool)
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
        // 위치는 사용자가 끌어서 옮긴다 (WindowDragArea가 직접 이동을 시작한다)
        isMovable = true
        isMovableByWindowBackground = false
    }

    override var canBecomeKey: Bool { true }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }

    // 바깥 클릭으로 닫기는 컨트롤러의 OutsideClickMonitor가 맡는다.
    // (Finder에서 파일을 끌어오려고 누른 채 끄는 동작에는 닫히지 않는다)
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
                Text("1 · 2 · 3 으로 선택 · 끌어서 이동")
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                Button {
                    controller.close()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.title3)
                        .symbolRenderingMode(.hierarchical)
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .help("닫기 (esc)")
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
        // 타일 바깥(제목줄·여백)을 잡고 끌면 창이 움직인다
        .background { WindowDragArea() }
        .modifier(GlassCardBackground(cornerRadius: 22))
        .animation(.snappy(duration: 0.18), value: controller.targetedTool)
    }
}

/// 잡고 끌면 창 전체가 움직이는 영역 (테두리 없는 창이라 제목 막대 대신 쓴다)
private struct WindowDragArea: NSViewRepresentable {
    func makeNSView(context: Context) -> NSView { DragView() }
    func updateNSView(_ nsView: NSView, context: Context) {}

    private final class DragView: NSView {
        override var mouseDownCanMoveWindow: Bool { true }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func mouseDown(with event: NSEvent) {
            window?.performDrag(with: event)
        }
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
            .background { WindowDragArea() }
            .modifier(GlassCardBackground(cornerRadius: 20))
    }
}
#endif
