import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision
#if canImport(VideoToolbox)
import CoreMedia
import VideoToolbox
#endif

/// 파일패널의 세 가지 기능
nonisolated enum FileTool: String, CaseIterable, Identifiable {
    case convert, removeBackground, upscale

    var id: Self { self }

    var title: String {
        switch self {
        case .convert: "파일 변환"
        case .removeBackground: "배경 제거"
        case .upscale: "고화질 변환"
        }
    }

    /// 헤더 전환 버튼에 쓰는 짧은 이름
    var shortTitle: String {
        switch self {
        case .convert: "변환"
        case .removeBackground: "배경 제거"
        case .upscale: "고화질"
        }
    }

    var subtitle: String {
        switch self {
        case .convert: "형식은 자동으로 인식해요"
        case .removeBackground: "피사체만 남기고 투명하게"
        case .upscale: "해상도를 키우고 선명하게"
        }
    }

    var symbol: String {
        switch self {
        case .convert: "arrow.triangle.2.circlepath"
        case .removeBackground: "person.crop.rectangle.badge.plus"
        case .upscale: "arrow.up.left.and.arrow.down.right"
        }
    }

    /// 이 기능에 넣을 수 있는 파일인지 (배경 제거·고화질은 이미지 전용)
    func accepts(_ format: ImageFormat) -> Bool {
        switch self {
        case .convert: true
        case .removeBackground, .upscale: !format.isDocument && format != .pdf
        }
    }
}

/// 고화질 변환 배율
nonisolated enum UpscaleFactor: Int, CaseIterable, Identifiable {
    case x2 = 2, x4 = 4

    var id: Self { self }
    var displayName: String { "\(rawValue)배" }
}

/// 배경 제거와 고화질 변환. 모두 이 Mac 안에서만 처리하고 파일을 밖으로 보내지 않는다.
nonisolated enum ImageTools {
    enum ToolError: LocalizedError {
        case noSubject
        case tooLarge

        var errorDescription: String? {
            switch self {
            case .noSubject: "사진에서 피사체를 찾지 못했어요."
            case .tooLarge: "이미지가 너무 커서 더 키울 수 없어요."
            }
        }
    }

    /// 결과 이미지 한 변의 최대 픽셀 (메모리·저장 형식 한계)
    private static let maxOutputSide = 16_384

    // MARK: - 배경 제거

    /// Vision의 피사체 분리(사진 앱의 '피사체 들어올리기'와 같은 기술)로 배경을 지우고 투명 PNG로 저장한다
    static func removeBackground(_ source: URL, format: ImageFormat, into folder: URL) async throws -> URL {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        let loaded = try ImageConverter.loadForProcessing(source, format: format)
        let handler = ImageRequestHandler(loaded.image)
        let request = GenerateForegroundInstanceMaskRequest()
        guard let observation = try await request.perform(on: loaded.image), !observation.allInstances.isEmpty else {
            throw ToolError.noSubject
        }
        let masked = try observation.generateMaskedImage(for: observation.allInstances, imageFrom: handler, croppedToInstancesExtent: false)
        guard let image = cgImage(from: CIImage(cvPixelBuffer: masked)) else { throw ImageConverter.ConversionError.unwritable }

        let baseName = source.deletingPathExtension().lastPathComponent + " 배경 제거"
        let destination = ImageConverter.uniqueURL(baseName: baseName, fileExtension: "png", in: folder)
        try ImageConverter.write(image, properties: loaded.properties, as: .png, to: destination)
        return destination
    }

    // MARK: - 고화질 변환

    /// 이미지를 2배/4배로 키운다.
    /// Apple의 AI 초해상도(VideoToolbox)를 쓸 수 있으면 그것으로, 아니면 Lanczos 확대 + 선명화로 처리한다.
    static func upscale(_ source: URL, format: ImageFormat, factor: UpscaleFactor, into folder: URL) async throws -> URL {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        let loaded = try ImageConverter.loadForProcessing(source, format: format)
        let scale = factor.rawValue
        guard loaded.image.width * scale <= maxOutputSide, loaded.image.height * scale <= maxOutputSide else {
            throw ToolError.tooLarge
        }

        var result: CGImage?
        #if canImport(VideoToolbox)
        if !hasAlpha(loaded.image) {
            result = try? await SuperResolution.upscale(loaded.image, factor: scale)
        }
        #endif
        if result == nil {
            result = lanczosUpscale(loaded.image, factor: scale)
        }
        guard let image = result else { throw ImageConverter.ConversionError.unwritable }

        // 원본과 같은 형식으로 저장한다. 쓸 수 없는 형식(WebP·RAW 등)은 PNG로.
        let output = ImageFormat.canWrite(format) ? format : .png
        let baseName = source.deletingPathExtension().lastPathComponent + " \(scale)x"
        let destination = ImageConverter.uniqueURL(baseName: baseName, fileExtension: output.fileExtension, in: folder)
        var properties = loaded.properties
        // 픽셀 크기 정보는 새 크기로 다시 쓰이도록 뺀다
        properties[kCGImagePropertyPixelWidth] = nil
        properties[kCGImagePropertyPixelHeight] = nil
        try ImageConverter.write(image, properties: properties, as: output, to: destination)
        return destination
    }

    /// 고품질 보간(Lanczos)으로 키운 뒤 가장자리만 살짝 선명하게 한다
    private static func lanczosUpscale(_ image: CGImage, factor: Int) -> CGImage? {
        let input = CIImage(cgImage: image)
        let scaled = input
            .clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(factor), kCIInputAspectRatioKey: 1])
            .applyingFilter("CIUnsharpMask", parameters: [kCIInputRadiusKey: 1.2 * Double(factor), kCIInputIntensityKey: 0.45])
            .cropped(to: CGRect(x: 0, y: 0, width: image.width * factor, height: image.height * factor))
        return cgImage(from: scaled)
    }

    private static func hasAlpha(_ image: CGImage) -> Bool {
        ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo)
    }

    private static let ciContext = CIContext(options: [.workingColorSpace: CGColorSpace(name: CGColorSpace.sRGB) as Any])

    static func cgImage(from image: CIImage) -> CGImage? {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB) else { return nil }
        return ciContext.createCGImage(image, from: image.extent.integral, format: .RGBA8, colorSpace: colorSpace)
    }
}

#if canImport(VideoToolbox)
/// Apple의 기기 내 AI 초해상도 (macOS 26+). 이미지 입력은 가로·세로 최대 1920픽셀까지 지원한다.
/// 처음 쓸 때 시스템이 AI 모델을 내려받아야 할 수 있어서, 설정에서 사용자가 직접 받도록 한다.
nonisolated enum SuperResolution {
    enum ModelState: Equatable {
        case unsupported
        case needsDownload
        case downloading
        case ready
    }

    /// 상태 확인용 기준 크기의 설정 (모델은 크기와 무관하게 같다)
    private static func configuration(width: Int = 1024, height: Int = 1024, factor: Int = 2) -> VTSuperResolutionScalerConfiguration? {
        guard VTSuperResolutionScalerConfiguration.isSupported,
              VTSuperResolutionScalerConfiguration.supportedScaleFactors.contains(factor) else { return nil }
        return VTSuperResolutionScalerConfiguration(
            frameWidth: width, frameHeight: height, scaleFactor: factor,
            inputType: .image, usePrecomputedFlow: false,
            qualityPrioritization: .normal, revision: VTSuperResolutionScalerConfiguration.defaultRevision
        )
    }

    static var modelState: ModelState {
        guard let configuration = configuration() else { return .unsupported }
        switch configuration.configurationModelStatus {
        case .ready: return .ready
        case .downloading: return .downloading
        default: return .needsDownload
        }
    }

    /// AI 모델을 내려받는다 (시스템이 Apple 서버에서 받는다)
    static func downloadModel() async throws {
        guard let configuration = configuration() else { return }
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            configuration.downloadConfigurationModel { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            }
        }
    }

    /// 모델이 준비돼 있고 크기가 맞으면 AI로 키운다. 아니면 nil (호출한 쪽이 다른 방법으로 키운다).
    static func upscale(_ image: CGImage, factor: Int) async throws -> CGImage? {
        guard let configuration = configuration(width: image.width, height: image.height, factor: factor),
              configuration.configurationModelStatus == .ready else { return nil }

        guard let source = makePixelBuffer(attributes: configuration.sourcePixelBufferAttributes, width: image.width, height: image.height),
              let destination = makePixelBuffer(attributes: configuration.destinationPixelBufferAttributes,
                                                width: image.width * factor, height: image.height * factor) else { return nil }
        let context = CIContext()
        context.render(CIImage(cgImage: image), to: source)

        guard let sourceFrame = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: .zero),
              let destinationFrame = VTFrameProcessorFrame(buffer: destination, presentationTimeStamp: .zero),
              let parameters = VTSuperResolutionScalerParameters(
                sourceFrame: sourceFrame, previousFrame: nil, previousOutputFrame: nil,
                opticalFlow: nil, submissionMode: .random, destinationFrame: destinationFrame
              ) else { return nil }

        let processor = VTFrameProcessor()
        try processor.startSession(configuration: configuration)
        defer { processor.endSession() }
        try await processor.process(parameters: parameters)
        return ImageTools.cgImage(from: CIImage(cvPixelBuffer: destination))
    }

    private static func makePixelBuffer(attributes: [String: Any], width: Int, height: Int) -> CVPixelBuffer? {
        var attributes = attributes
        attributes[kCVPixelBufferWidthKey as String] = width
        attributes[kCVPixelBufferHeightKey as String] = height
        attributes[kCVPixelBufferIOSurfacePropertiesKey as String] = [String: Any]()
        // 지원 형식 목록 중 첫 번째를 쓴다 (속성에 형식이 배열로 들어 있을 수 있다)
        let formatValue = attributes[kCVPixelBufferPixelFormatTypeKey as String]
        let pixelFormat = (formatValue as? [NSNumber])?.first?.uint32Value
            ?? (formatValue as? NSNumber)?.uint32Value
            ?? kCVPixelFormatType_32BGRA
        attributes[kCVPixelBufferPixelFormatTypeKey as String] = pixelFormat
        var buffer: CVPixelBuffer?
        CVPixelBufferCreate(kCFAllocatorDefault, width, height, pixelFormat, attributes as CFDictionary, &buffer)
        return buffer
    }
}
#endif
