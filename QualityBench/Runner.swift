import Foundation

/// 앱의 실제 배경 제거·고화질 변환 코드로 테스트 이미지를 처리한다 (run.sh 가 앱 소스와 함께 컴파일한다).
/// 사용법: Runner <removeBackground|upscale2|upscale4> <입력 폴더> <출력 폴더>
@main
struct Runner {
    static func main() async throws {
        let arguments = CommandLine.arguments
        guard arguments.count == 4 else {
            print("사용법: Runner <removeBackground|upscale2|upscale4> <입력 폴더> <출력 폴더>")
            exit(1)
        }
        let input = URL(fileURLWithPath: arguments[2])
        let output = URL(fileURLWithPath: arguments[3])
        try FileManager.default.createDirectory(at: output, withIntermediateDirectories: true)

        let files = try FileManager.default.contentsOfDirectory(at: input, includingPropertiesForKeys: nil)
            .filter { ImageFormat.detect(at: $0) != nil }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for file in files {
            guard let format = ImageFormat.detect(at: file) else { continue }
            let start = Date()
            do {
                let saved: URL
                switch arguments[1] {
                case "removeBackground": saved = try await ImageTools.removeBackground(file, format: format, into: output)
                case "upscale2": saved = try await ImageTools.upscale(file, format: format, factor: .x2, into: output)
                case "upscale4": saved = try await ImageTools.upscale(file, format: format, factor: .x4, into: output)
                default: print("알 수 없는 작업: \(arguments[1])"); exit(1)
                }
                // 채점 스크립트가 원본과 짝지을 수 있게 원본 이름으로 바꾼다
                let renamed = output.appendingPathComponent(file.deletingPathExtension().lastPathComponent)
                    .appendingPathExtension(saved.pathExtension)
                try? FileManager.default.removeItem(at: renamed)
                try FileManager.default.moveItem(at: saved, to: renamed)
                print(String(format: "%.1fs  %@", Date().timeIntervalSince(start), file.lastPathComponent))
            } catch {
                print("실패  \(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
    }
}
