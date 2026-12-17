#if os(macOS)
import AppKit
import Observation

/// 변환한 파일을 저장할 폴더. 한 번 정해 두면 변환할 때마다 묻지 않는다.
///
/// 권한: 샌드박스 앱이라 마음대로 폴더에 쓸 수 없다.
/// - 앱이 미리 정해 둔 기본 폴더는 없다 (App Store 심사 2.4.5(i): 저장 위치는 사용자가 표준 선택 창에서 골라야 한다).
/// - 처음 변환할 때 폴더 선택 창을 띄우고, 사용자가 고르는 것이 곧 권한 허용이다.
///   고른 폴더는 보안 범위 북마크로 저장해서 앱을 다시 켜도 권한이 유지된다.
/// - 폴더가 지워지거나 옮겨져 쓸 수 없게 되면, 변환 전에 확인해서 다시 고르도록 안내한다.
@MainActor
@Observable
final class SaveLocation {
    static let shared = SaveLocation()

    private static let bookmarkKey = "OutputFolderBookmark"

    /// 현재 저장 폴더. 아직 고르지 않았으면 nil.
    private(set) var folder: URL?

    private init() {
        folder = Self.resolveBookmark()
    }

    /// 화면에 보여줄 폴더 이름
    var displayName: String {
        guard let folder else { return "선택 안 됨" }
        return FileManager.default.displayName(atPath: folder.path)
    }

    /// 도움말에 보여줄 전체 경로
    var pathDescription: String {
        folder?.path ?? "처음 변환할 때 저장할 폴더를 물어봐요"
    }

    // MARK: - 바꾸기

    /// 폴더 선택 창을 띄워 저장 위치를 바꾼다. 고르면 true.
    @discardableResult
    func choose(message: String = "변환한 파일을 저장할 폴더를 선택하세요. 고른 폴더에만 파일을 저장할 수 있게 허용돼요.") -> Bool {
        let panel = NSOpenPanel()
        panel.canChooseFiles = false
        panel.canChooseDirectories = true
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "이 폴더에 저장"
        panel.message = message
        // 미리 정한 위치를 강요하지 않는다. 이미 고른 폴더가 있을 때만 그 위치에서 연다.
        if let folder { panel.directoryURL = folder }
        // Dock 아이콘 없는 앱이라 먼저 활성화해야 선택 창이 다른 앱 뒤에 숨지 않는다
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        return set(url)
    }

    @discardableResult
    private func set(_ url: URL) -> Bool {
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return false
        }
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        folder = url
        return true
    }

    // MARK: - 권한 확인

    /// 지금 저장 폴더에 쓸 수 있는지 확인한다. 고르지 않았거나, 없어졌거나, 권한이 없으면 false.
    func isWritable() -> Bool {
        guard let folder else { return false }
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && FileManager.default.isWritableFile(atPath: folder.path)
    }

    /// 변환 직전에 호출: 쓸 수 있으면 폴더를, 아니면 고르게 한 뒤 그 폴더를 돌려준다.
    /// 사용자가 취소하면 nil.
    func folderForWriting() -> URL? {
        if isWritable(), let folder { return folder }
        let reason = folder == nil
            ? "변환한 파일을 저장할 폴더를 선택하세요. 한 번 고르면 다음부터는 묻지 않아요."
            : "‘\(displayName)’ 폴더를 찾을 수 없거나 저장 권한이 없어요. 저장할 폴더를 다시 선택해 주세요."
        guard choose(message: reason), isWritable() else { return nil }
        return folder
    }

    // MARK: - 북마크

    private static func resolveBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            // 폴더가 지워졌으면 북마크를 버리고 다음 변환 때 다시 묻는다
            UserDefaults.standard.removeObject(forKey: bookmarkKey)
            return nil
        }
        // 폴더 이름이 바뀌는 등으로 오래된 북마크는 새로 만들어 둔다
        if isStale, url.startAccessingSecurityScopedResource() {
            defer { url.stopAccessingSecurityScopedResource() }
            if let fresh = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) {
                UserDefaults.standard.set(fresh, forKey: bookmarkKey)
            }
        }
        return url
    }
}
#endif
