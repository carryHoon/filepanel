import SwiftUI

@main struct MyApp: App {
    #if os(macOS)
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    #endif

    var body: some Scene {
        #if os(macOS)
        // macOS에선 일반 창 없이 가장자리 패널·메뉴 막대만 띄운다. 설정 창은 AppKit으로 직접 관리한다.
        Settings { EmptyView() }
            .commands {
                // 설정 창이 열려 앱 메뉴가 보일 때 '설정…(⌘,)'이 빈 SwiftUI 설정 대신 우리 설정 창을 열게 한다
                CommandGroup(replacing: .appSettings) {
                    Button("설정…") { appDelegate.showSettings() }
                        .keyboardShortcut(",", modifiers: .command)
                }
            }
        #else
        WindowGroup {
            ContentView()
        }
        #endif
    }
}

#if os(macOS)
final class AppDelegate: NSObject, NSApplicationDelegate {
    private let panelController = EdgePanelController()
    /// 메뉴 막대 아이콘은 앱이 뜬 뒤에 만들어야 해서 실행 완료 시점에 생성한다
    private var menuBarController: MenuBarController?
    /// 단축키 → 기능 선택 화면(변환·배경 제거·고화질)
    private let hotKeys = HotKeyCenter()
    private let quickPicker = QuickPickerController()

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Xcode 프리뷰·코드 실행용으로 뜬 복사본은 메뉴 막대 아이콘·탭을 만들지 않는다.
        // (만들면 프리뷰가 끝난 뒤에도 남아 아이콘이 두 개가 되거나, 실제 앱이 중복 실행으로 오인돼 꺼졌음)
        if ProcessInfo.processInfo.environment["XCODE_RUNNING_FOR_PREVIEWS"] == "1" {
            return
        }

        // 같은 앱이 이미 떠 있으면(예: 다운로드 폴더와 응용 프로그램 폴더에 하나씩 있는 경우)
        // 메뉴 막대 아이콘·가장자리 탭이 두 개씩 생기므로, 새로 뜬 쪽은 아무것도 만들지 않고 종료한다
        if isAnotherInstanceRunning {
            NSApp.terminate(nil)
            return
        }

        let menuBar = MenuBarController()
        menuBar.onOpenSettings = { [panelController] in panelController.showSettings() }
        panelController.menuBar = menuBar
        menuBarController = menuBar

        panelController.hotKeys = hotKeys
        hotKeys.onPress = { [quickPicker] in quickPicker.toggle() }
        hotKeys.register()

        panelController.show()

        // 탭과 메뉴 막대 아이콘을 모두 꺼둔 상태로 실행하면 화면에 아무것도 안 보여 헷갈리므로 설정 창을 연다
        if !panelController.isTabVisible && !menuBar.isVisible {
            showSettings()
        }
        // 패널이 먼저 보이고 나서 물어봐야 무엇을 자동으로 열지 사용자가 알 수 있다
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) { [weak self] in
            guard let self else { return }
            let isFirstLaunch = self.panelController.launchAtLogin.askIfNeeded()
            // 첫 실행에는 변환 화면을 한 번 펼쳐서, Dock 아이콘이 없어도 앱이 어디 있는지 바로 알 수 있게 한다
            if isFirstLaunch {
                self.revealConverter()
            }
        }
    }

    /// 가장자리 탭이 켜져 있으면 탭을 펼치고, 아니면 메뉴 막대 팝오버를 연다
    private func revealConverter() {
        if panelController.isTabVisible {
            panelController.setExpanded(true)
        } else {
            menuBarController?.showPopover()
        }
    }

    /// 실행 중임을 표시하는 잠금 파일. 프로세스가 끝나면(강제 종료·충돌 포함) 시스템이 잠금을 자동으로 푼다.
    private var instanceLock: Int32 = -1

    /// 실제로 동작 중인 다른 복사본이 있는지.
    /// 같은 번들 ID의 프로세스 목록으로 판단하면 Xcode 프리뷰용 복사본(아무것도 띄우지 않고 남아 있음)까지 세어져
    /// 빌드해서 실행한 앱이 바로 꺼졌다. 그래서 탭·아이콘을 띄운 복사본만 잡는 잠금 파일로 판단한다.
    private var isAnotherInstanceRunning: Bool {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let path = folder.appendingPathComponent("instance.lock").path
        instanceLock = open(path, O_CREAT | O_RDWR, 0o644)
        guard instanceLock >= 0 else { return false }
        // 다른 복사본이 잠금을 쥐고 있으면 실패한다 (기다리지 않음)
        return flock(instanceLock, LOCK_EX | LOCK_NB) != 0
    }

    func showSettings() {
        panelController.showSettings()
    }

    /// 이미 실행 중일 때 Finder·Launchpad·Spotlight에서 앱을 다시 열면 설정 창을 연다.
    /// 메뉴 막대 아이콘이나 탭을 숨겨도 언제든 설정에 들어올 수 있는 통로다. (Rectangle·BetterDisplay와 같은 방식)
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        showSettings()
        return false
    }
}
#endif
