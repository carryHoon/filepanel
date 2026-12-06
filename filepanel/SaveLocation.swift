#if os(macOS)
import AppKit
import Observation

/// 변환한 파일을 저장할 폴더. 설정에서 한 번 정해 두면 변환할 때마다 묻지 않는다.
///
/// 권한: 샌드박스 앱이라 마음대로 폴더에 쓸 수 없다.
/// - 기본값인 '다운로드' 폴더는 앱 권한(Downloads 폴더 읽기/쓰기)으로 묻지 않고 바로 쓸 수 있다.
/// - 다른 폴더는 사용자가 폴더 선택 창에서 직접 고르는 것이 곧 권한 허용이다.
///   고른 폴더는 보안 범위 북마크로 저장해서 앱을 다시 켜도 권한이 유지된다.
/// - 폴더가 지워지거나 옮겨져 쓸 수 없게 되면, 변환 전에 확인해서 다시 고르도록 안내한다.
@MainActor
@Observable
final class SaveLocation {
    static let shared = SaveLocation()

    private static let bookmarkKey = "OutputFolderBookmark"

    /// 현재 저장 폴더
    private(set) var folder: URL
    /// 사용자가 직접 고른 폴더인지 (아니면 기본값인 다운로드 폴더)
    private(set) var isCustom: Bool

    /// 실제 사용자 다운로드 폴더 (샌드박스 앱의 FileManager는 컨테이너 안의 경로를 돌려주므로 홈 경로로 만든다)
    static var downloadsFolder: URL {
        let home = getpwuid(getuid()).flatMap { String(validatingCString: $0.pointee.pw_dir) } ?? NSHomeDirectory()
        return URL(fileURLWithPath: home, isDirectory: true).appendingPathComponent("Downloads", isDirectory: true)
    }

    private init() {
        if let url = Self.resolveBookmark() {
            folder = url
            isCustom = true
        } else {
            folder = Self.downloadsFolder
            isCustom = false
        }
    }

    /// 화면에 보여줄 폴더 이름
    var displayName: String {
        isCustom ? FileManager.default.displayName(atPath: folder.path) : "다운로드"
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
        panel.directoryURL = folder
        // Dock 아이콘 없는 앱이라 먼저 활성화해야 선택 창이 다른 앱 뒤에 숨지 않는다
        NSApp.activate()
        guard panel.runModal() == .OK, let url = panel.url else { return false }
        set(url)
        return true
    }

    /// 기본값(다운로드 폴더)으로 되돌린다
    func resetToDownloads() {
        stopAccessing()
        UserDefaults.standard.removeObject(forKey: Self.bookmarkKey)
        folder = Self.downloadsFolder
        isCustom = false
    }

    private func set(_ url: URL) {
        // 다운로드 폴더를 직접 고른 경우는 북마크 없이 기본값으로 둔다
        if url.standardizedFileURL.path == Self.downloadsFolder.standardizedFileURL.path {
            resetToDownloads()
            return
        }
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope, includingResourceValuesForKeys: nil, relativeTo: nil) else {
            return
        }
        stopAccessing()
        UserDefaults.standard.set(bookmark, forKey: Self.bookmarkKey)
        folder = url
        isCustom = true
    }

    // MARK: - 권한 확인

    /// 지금 저장 폴더에 쓸 수 있는지 확인한다. 없어졌거나 권한이 없으면 false.
    func isWritable() -> Bool {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }
        var isDirectory: ObjCBool = false
        return FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory)
            && isDirectory.boolValue
            && FileManager.default.isWritableFile(atPath: folder.path)
    }

    /// 변환 직전에 호출: 쓸 수 있으면 폴더를, 아니면 다시 고르게 한 뒤 그 폴더를 돌려준다.
    /// 사용자가 취소하면 nil.
    func folderForWriting() -> URL? {
        if isWritable() { return folder }
        let reason = isCustom
            ? "‘\(displayName)’ 폴더를 찾을 수 없거나 저장 권한이 없어요. 저장할 폴더를 다시 선택해 주세요."
            : "다운로드 폴더에 저장할 수 없어요. 저장할 폴더를 선택해 주세요."
        guard choose(message: reason), isWritable() else { return nil }
        return folder
    }

    // MARK: - 북마크

    private static func resolveBookmark() -> URL? {
        guard let data = UserDefaults.standard.data(forKey: bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: .withSecurityScope, relativeTo: nil, bookmarkDataIsStale: &isStale) else {
            // 폴더가 지워졌으면 북마크를 버리고 기본값으로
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

    private func stopAccessing() {
        // 변환기는 쓸 때마다 접근을 열고 닫으므로 여기서 따로 유지 중인 접근은 없다
    }
}
#endif
