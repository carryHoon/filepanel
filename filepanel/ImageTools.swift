import CoreGraphics
import CoreImage
import Foundation
import ImageIO
import Vision
#if canImport(VideoToolbox)
import CoreMedia
import VideoToolbox
#endif

/// 파일킷의 세 가지 기능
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

    /// Vision의 피사체 분리(사진 앱의 '피사체 들어올리기'와 같은 기술)로 피사체를 찾고,
    /// 흐린 마스크 가장자리를 원본 픽셀에 맞게 다듬어(BackgroundMatte) 투명 PNG로 저장한다
    static func removeBackground(_ source: URL, format: ImageFormat, into folder: URL) async throws -> URL {
        let access = folder.startAccessingSecurityScopedResource()
        defer { if access { folder.stopAccessingSecurityScopedResource() } }

        let loaded = try ImageConverter.loadForProcessing(source, format: format)
        let handler = ImageRequestHandler(loaded.image)
        let request = GenerateForegroundInstanceMaskRequest()
        guard let observation = try await request.perform(on: loaded.image), !observation.allInstances.isEmpty else {
            throw ToolError.noSubject
        }
        let mask = try observation.generateScaledMask(for: observation.allInstances, scaledToImageFrom: handler)
        // 마스크는 색이 아니라 0~1 값이므로 색 변환 없이 읽는다
        let maskImage = CIImage(cvPixelBuffer: mask, options: [.colorSpace: NSNull()])
        guard let cutout = BackgroundMatte.cutout(CIImage(cgImage: loaded.image), mask: maskImage),
              let image = cgImage(from: cutout) else { throw ImageConverter.ConversionError.unwritable }

        let baseName = source.deletingPathExtension().lastPathComponent + " 배경 제거"
        let destination = ImageConverter.uniqueURL(baseName: baseName, fileExtension: "png", in: folder)
        try ImageConverter.write(image, properties: loaded.properties, as: .png, to: destination)
        return destination
    }

    // MARK: - 고화질 변환

    /// 이미지를 2배/4배로 키운다.
    /// Apple의 AI 초해상도(VideoToolbox)를 쓸 수 있으면 그것으로, 아니면 Lanczos 확대로 처리한다.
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
        result = try? await SuperResolution.upscale(CIImage(cgImage: loaded.image), factor: scale)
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

    /// AI를 쓸 수 없을 때의 고품질 보간(Lanczos) 확대.
    /// 선명화(언샤프 마스크)는 원본 대비 오차를 오히려 키워서(측정상 2배 확대 PSNR 34.8 → 31.9dB) 넣지 않는다.
    private static func lanczosUpscale(_ image: CGImage, factor: Int) -> CGImage? {
        let scaled = CIImage(cgImage: image)
            .clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(factor), kCIInputAspectRatioKey: 1])
            .cropped(to: CGRect(x: 0, y: 0, width: image.width * factor, height: image.height * factor))
        return cgImage(from: scaled)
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

    /// AI에 한 번에 넣을 수 있는 조각의 최대 크기
    private static let maxTileSide = 1920
    /// 조각을 이 픽셀만큼 겹쳐 처리하고 가운데만 써서 이음매가 보이지 않게 한다
    private static let tileOverlap = 32

    /// 이 Mac의 AI가 지원하는 배율. Mac마다 달라서(4배만 되는 경우가 있다) 가장 큰 값을 쓰고,
    /// 더 작은 배율은 AI 결과를 고품질로 줄여서 만든다 (2배: Lanczos보다 PSNR 약 2dB 높음).
    private static var modelFactor: Int? {
        guard VTSuperResolutionScalerConfiguration.isSupported else { return nil }
        return VTSuperResolutionScalerConfiguration.supportedScaleFactors.max()
    }

    /// 상태 확인용 기준 크기의 설정 (모델은 크기와 무관하게 같다)
    private static func configuration(width: Int = 1024, height: Int = 1024) -> VTSuperResolutionScalerConfiguration? {
        guard let modelFactor else { return nil }
        return VTSuperResolutionScalerConfiguration(
            frameWidth: width, frameHeight: height, scaleFactor: modelFactor,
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

    /// 모델이 준비돼 있으면 AI로 키운다. 아니면 nil (호출한 쪽이 다른 방법으로 키운다).
    /// 큰 이미지는 1920픽셀 이하 조각으로 나눠 처리해 이어 붙이고, 투명도는 AI 대신 Lanczos로 따로 키운다.
    static func upscale(_ image: CIImage, factor: Int) async throws -> CGImage? {
        guard let modelFactor, modelFactor >= factor else { return nil }
        let width = Int(image.extent.width), height = Int(image.extent.height)
        let tileWidth = min(width, maxTileSide), tileHeight = min(height, maxTileSide)
        guard let configuration = configuration(width: tileWidth, height: tileHeight),
              configuration.configurationModelStatus == .ready,
              let source = makePixelBuffer(attributes: configuration.sourcePixelBufferAttributes, width: tileWidth, height: tileHeight),
              let destination = makePixelBuffer(attributes: configuration.destinationPixelBufferAttributes,
                                                width: tileWidth * modelFactor, height: tileHeight * modelFactor),
              let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let canvas = CGContext(data: nil, width: width * factor, height: height * factor, bitsPerComponent: 8,
                                     bytesPerRow: 0, space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue),
              let canvasData = canvas.data,
              let sourceFrame = VTFrameProcessorFrame(buffer: source, presentationTimeStamp: .zero),
              let destinationFrame = VTFrameProcessorFrame(buffer: destination, presentationTimeStamp: .zero),
              let parameters = VTSuperResolutionScalerParameters(
                sourceFrame: sourceFrame, previousFrame: nil, previousOutputFrame: nil,
                opticalFlow: nil, submissionMode: .random, destinationFrame: destinationFrame
              ) else { return nil }

        let context = CIContext(options: [.workingColorSpace: colorSpace])
        let transparent = hasTransparency(image, context: context)
        // AI에는 불투명한 색만 넣는다. 투명한 곳을 주변 색으로 채워 두어야 가장자리에 검은 테두리가 생기지 않는다.
        let opaque = transparent ? filledTransparency(image) : image

        let processor = VTFrameProcessor()
        try processor.startSession(configuration: configuration)
        defer { processor.endSession() }

        // 조각마다: 겹침을 포함해 AI에 넣고, 결과 중 겹치지 않는 가운데(core)만 캔버스의 제자리에 그린다.
        // 좌표는 위에서부터 센 픽셀 (Core Image는 아래에서부터라 뒤집어서 쓴다).
        for core in tileCores(width: width, height: height, tileWidth: tileWidth, tileHeight: tileHeight) {
            let tileX = min(max(core.minX - tileOverlap, 0), width - tileWidth)
            let tileY = min(max(core.minY - tileOverlap, 0), height - tileHeight)
            let tileInImage = CGRect(x: tileX, y: height - tileY - tileHeight, width: tileWidth, height: tileHeight)
            context.render(opaque.cropped(to: tileInImage)
                .transformed(by: CGAffineTransform(translationX: -tileInImage.minX, y: -tileInImage.minY)), to: source)
            try await processor.process(parameters: parameters)

            var output = CIImage(cvPixelBuffer: destination)
            if modelFactor != factor {
                output = output.clampedToExtent().applyingFilter("CILanczosScaleTransform", parameters: [
                    kCIInputScaleKey: CGFloat(factor) / CGFloat(modelFactor), kCIInputAspectRatioKey: 1,
                ])
            }
            let coreInTile = CGRect(x: (core.minX - tileX) * factor, y: (tileY + tileHeight - core.maxY) * factor,
                                    width: core.width * factor, height: core.height * factor)
            let pointer = canvasData + core.minY * factor * canvas.bytesPerRow + core.minX * factor * 4
            context.render(output, toBitmap: pointer, rowBytes: canvas.bytesPerRow, bounds: coreInTile,
                           format: .RGBA8, colorSpace: colorSpace)
        }
        guard let color = canvas.makeImage() else { return nil }
        guard transparent else { return color }

        // 투명도는 Lanczos로 키워서 입힌다
        let outputExtent = CGRect(x: 0, y: 0, width: width * factor, height: height * factor)
        let alpha = image.clampedToExtent()
            .applyingFilter("CILanczosScaleTransform", parameters: [kCIInputScaleKey: CGFloat(factor), kCIInputAspectRatioKey: 1])
            .cropped(to: outputExtent)
        let combined = CIImage(cgImage: color).applyingFilter("CIBlendWithAlphaMask", parameters: [
            kCIInputBackgroundImageKey: CIImage(color: .clear).cropped(to: outputExtent),
            kCIInputMaskImageKey: alpha,
        ])
        return ImageTools.cgImage(from: combined.cropped(to: outputExtent))
    }

    /// 픽셀 단위 사각형 (위에서부터 센 좌표)
    private struct PixelRect {
        let minX, minY, width, height: Int
        var maxY: Int { minY + height }
    }

    /// 이미지를 조각 크기 이하의 고른 칸으로 나눈다.
    /// 각 칸에 겹침을 더해도 조각 크기를 넘지 않게 칸 크기를 정한다.
    private static func tileCores(width: Int, height: Int, tileWidth: Int, tileHeight: Int) -> [PixelRect] {
        func spans(length: Int, tile: Int) -> [(start: Int, end: Int)] {
            let usable = tile < length ? tile - tileOverlap * 2 : tile
            let count = max(Int((Double(length) / Double(max(usable, 1))).rounded(.up)), 1)
            return (0..<count).map { (length * $0 / count, length * ($0 + 1) / count) }
        }
        let columns = spans(length: width, tile: tileWidth)
        return spans(length: height, tile: tileHeight).flatMap { row in
            columns.map { column in
                PixelRect(minX: column.start, minY: row.start, width: column.end - column.start, height: row.end - row.start)
            }
        }
    }

    /// 실제로 투명한 픽셀이 있는지 (알파 채널만 있고 모두 불투명한 스크린샷 등은 AI로 처리한다)
    private static func hasTransparency(_ image: CIImage, context: CIContext) -> Bool {
        let minimum = image.applyingFilter("CIAreaMinimumAlpha", parameters: [kCIInputExtentKey: CIVector(cgRect: image.extent)])
        var pixel: [Float] = [1, 1, 1, 1]
        context.render(minimum, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: 0, y: 0, width: 1, height: 1),
                       format: .RGBAf, colorSpace: nil)
        return pixel[3] < 0.999
    }

    /// 투명한 곳을 주변 색으로 채운 불투명 이미지
    private static func filledTransparency(_ image: CIImage) -> CIImage {
        let spread = image.clampedToExtent()
            .applyingGaussianBlur(sigma: 12)
            .unpremultiplyingAlpha()
            .settingAlphaOne(in: image.extent)
            .cropped(to: image.extent)
        return image.composited(over: spread)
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
