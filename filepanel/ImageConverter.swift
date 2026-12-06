import CoreGraphics
import Foundation
import ImageIO
import PDFKit
import UniformTypeIdentifiers
#if canImport(AppKit)
import AppKit
#endif

/// ImageIO 기반 이미지 변환기 (PDF 입력은 CGPDFDocument로 페이지를 렌더링)
nonisolated enum ImageConverter {
    enum ConversionError: LocalizedError {
        case unreadable
        case unwritable

        var errorDescription: String? {
            switch self {
            case .unreadable: "파일을 읽을 수 없어요."
            case .unwritable: "파일을 저장할 수 없어요."
            }
        }
    }

    /// PDF 페이지를 이미지로 만들 때의 배율 (1 = 72dpi). 300dpi는 인쇄 품질로, 작은 글자도 또렷하다.
    private static let pdfRenderScale: CGFloat = 300 / 72
    /// 너무 큰 PDF 페이지가 메모리를 과하게 쓰지 않도록 한 변의 최대 픽셀
    private static let pdfMaxPixelSide: CGFloat = 8000
    /// 한 번에 이미지로 바꿀 PDF 최대 페이지 수 (실수로 수백 쪽 문서를 넣는 경우 대비)
    private static let pdfMaxPages = 200

    /// `source`를 `format`으로 변환해 `folder`에 저장하고, 저장된 파일 URL들을 반환한다.
    /// 여러 쪽짜리 PDF를 이미지로 바꾸면 페이지마다 파일이 생긴다 (이름-1, 이름-2 …).
    static func convert(_ source: URL, from sourceFormat: ImageFormat, to format: ImageFormat, into folder: URL) throws -> [URL] {
        // 파일 선택기/드래그로 받은 URL은 샌드박스 접근 권한을 명시적으로 열어야 한다
        let sourceAccess = source.startAccessingSecurityScopedResource()
        let folderAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if sourceAccess { source.stopAccessingSecurityScopedResource() }
            if folderAccess { folder.stopAccessingSecurityScopedResource() }
        }

        let baseName = source.deletingPathExtension().lastPathComponent

        #if canImport(AppKit)
        // SVG → PDF는 래스터로 바꾸지 않고 벡터 그대로 옮긴다 (확대해도 선명)
        if sourceFormat == .svg && format == .pdf {
            let destinationURL = uniqueURL(baseName: baseName, fileExtension: "pdf", in: folder)
            try writeVectorPDF(fromSVG: source, to: destinationURL)
            return [destinationURL]
        }
        #endif

        if sourceFormat == .pdf {
            return try convertPDFPages(source, baseName: baseName, to: format, into: folder)
        }

        let page = sourceFormat == .svg ? try rasterizeSVG(source) : try loadImage(source)
        let destinationURL = uniqueURL(baseName: baseName, fileExtension: format.fileExtension, in: folder)
        try write(page.image, properties: page.properties, as: format, to: destinationURL)
        return [destinationURL]
    }

    /// PDF를 한 쪽씩 그려서 바로 저장한다. 300dpi 쪽 이미지는 장당 수십 MB라 한꺼번에 들고 있지 않는다.
    private static func convertPDFPages(_ source: URL, baseName: String, to format: ImageFormat, into folder: URL) throws -> [URL] {
        guard let document = PDFDocument(url: source), document.pageCount > 0 else {
            throw ConversionError.unreadable
        }
        let pageCount = min(document.pageCount, pdfMaxPages)
        var saved: [URL] = []
        for index in 0..<pageCount {
            try autoreleasepool {
                guard let page = document.page(at: index) else { throw ConversionError.unreadable }
                let box = page.bounds(for: .cropBox)
                let longSide = max(box.width, box.height, 1)
                guard let image = render(page, scale: min(pdfRenderScale, pdfMaxPixelSide / longSide)) else {
                    throw ConversionError.unreadable
                }
                let name = pageCount > 1 ? "\(baseName)-\(index + 1)" : baseName
                let destinationURL = uniqueURL(baseName: name, fileExtension: format.fileExtension, in: folder)
                // 300dpi로 표시되게 해상도 정보를 같이 저장한다 (인쇄·문서 앱에서 원래 종이 크기로 보임)
                let properties: [CFString: Any] = [kCGImagePropertyDPIWidth: 300, kCGImagePropertyDPIHeight: 300]
                try write(image, properties: properties, as: format, to: destinationURL)
                saved.append(destinationURL)
            }
        }
        return saved
    }

    /// PDF 한 쪽을 흰 종이 위에 그린 이미지. PDFKit으로 그려서 양식 입력값·주석(메모, 서명)도 함께 나온다.
    static func render(_ page: PDFPage, scale: CGFloat) -> CGImage? {
        let box = page.bounds(for: .cropBox)
        // 페이지 회전(90/270도)을 반영한 실제 보이는 크기
        let rotated = page.rotation % 180 != 0
        let pageSize = rotated ? CGSize(width: box.height, height: box.width) : box.size
        let width = max(Int((pageSize.width * scale).rounded()), 1)
        let height = max(Int((pageSize.height * scale).rounded()), 1)

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { return nil }

        // 문서는 흰 종이 위에 그려진다고 가정한다 (투명 배경이면 글자가 안 보이는 경우가 많음)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(CGRect(x: 0, y: 0, width: width, height: height))
        context.interpolationQuality = .high
        context.setShouldAntialias(true)
        context.setAllowsFontSmoothing(false)
        context.setShouldSubpixelPositionFonts(true)
        context.scaleBy(x: scale, y: scale)
        // PDFKit의 draw는 쪽 회전과 원점 이동을 직접 처리한다
        page.draw(with: .cropBox, to: context)
        return context.makeImage()
    }

    // MARK: - 읽기

    struct LoadedImage {
        let image: CGImage
        /// 원본 메타데이터 (촬영 정보, 색 프로필 등). 회전 정보는 이미 픽셀에 반영했으므로 뺀다.
        let properties: [CFString: Any]
    }

    /// 배경 제거·고화질 변환용으로 이미지를 회전까지 반영해 읽는다 (SVG는 래스터로 그린다)
    static func loadForProcessing(_ url: URL, format: ImageFormat) throws -> LoadedImage {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }
        return format == .svg ? try rasterizeSVG(url) : try loadImage(url)
    }

    private static func loadImage(_ url: URL) throws -> LoadedImage {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
            throw ConversionError.unreadable
        }
        var properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any] ?? [:]
        let orientation = properties[kCGImagePropertyOrientation] as? UInt32 ?? 1

        let image: CGImage?
        if orientation == 1 {
            // 회전이 없으면 원본 그대로 디코딩 (16비트·HDR 같은 원본 깊이 유지)
            image = CGImageSourceCreateImageAtIndex(source, 0, nil)
        } else {
            // 회전 정보가 있으면 픽셀 자체를 돌려서 저장한다.
            // BMP·ICO·PDF처럼 회전 태그를 모르는 형식에서도 사진이 눕지 않게 하기 위해서다.
            let width = properties[kCGImagePropertyPixelWidth] as? Int ?? 0
            let height = properties[kCGImagePropertyPixelHeight] as? Int ?? 0
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: max(width, height, 1),
            ]
            image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }
        guard let image else { throw ConversionError.unreadable }

        properties[kCGImagePropertyOrientation] = nil
        if var tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any] {
            tiff[kCGImagePropertyTIFFOrientation] = nil
            properties[kCGImagePropertyTIFFDictionary] = tiff
        }
        return LoadedImage(image: image, properties: properties)
    }

    /// SVG를 래스터로 그릴 때 한 변의 최소/최대 픽셀. 아이콘처럼 작은 SVG도 선명하게 키워서 그린다.
    private static let svgMinPixelSide: CGFloat = 2048
    private static let svgMaxPixelSide: CGFloat = 8192

    #if canImport(AppKit)
    private static func loadSVG(_ url: URL) throws -> (image: NSImage, size: CGSize) {
        guard let image = NSImage(contentsOf: url), image.size.width > 0, image.size.height > 0 else {
            throw ConversionError.unreadable
        }
        return (image, image.size)
    }

    /// SVG를 투명 배경 비트맵으로 그린다
    private static func rasterizeSVG(_ url: URL) throws -> LoadedImage {
        let (svg, size) = try loadSVG(url)
        let longSide = max(size.width, size.height)
        let scale = min(max(svgMinPixelSide / longSide, 1), svgMaxPixelSide / longSide)
        let width = max(Int(size.width * scale), 1)
        let height = max(Int(size.height * scale), 1)
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else { throw ConversionError.unreadable }
        context.interpolationQuality = .high
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        svg.draw(in: CGRect(x: 0, y: 0, width: width, height: height))
        NSGraphicsContext.restoreGraphicsState()
        guard let image = context.makeImage() else { throw ConversionError.unreadable }
        return LoadedImage(image: image, properties: [:])
    }

    /// SVG를 원래 크기의 PDF 한 쪽에 벡터로 그린다
    private static func writeVectorPDF(fromSVG url: URL, to destination: URL) throws {
        let (svg, size) = try loadSVG(url)
        var mediaBox = CGRect(origin: .zero, size: size)
        guard let context = CGContext(destination as CFURL, mediaBox: &mediaBox, nil) else {
            throw ConversionError.unwritable
        }
        context.beginPDFPage(nil)
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: false)
        svg.draw(in: mediaBox)
        NSGraphicsContext.restoreGraphicsState()
        context.endPDFPage()
        context.closePDF()
    }
    #else
    private static func rasterizeSVG(_ url: URL) throws -> LoadedImage {
        throw ConversionError.unreadable
    }
    #endif

    // MARK: - 쓰기

    static func write(_ image: CGImage, properties: [CFString: Any], as format: ImageFormat, to url: URL) throws {
        var image = image
        if !format.supportsAlpha, let flattened = flattenedOnWhite(image) {
            image = flattened
        }

        // 아이콘은 정사각형 규격 크기 여러 장, 나머지는 원본 한 장
        let frames: [CGImage] = if let sizes = format.iconSizes {
            try sizes.map { try squareIcon(from: image, size: $0) }
        } else {
            [image]
        }

        guard let destination = CGImageDestinationCreateWithURL(
            url as CFURL,
            format.utType.identifier as CFString,
            frames.count,
            nil
        ) else {
            throw ConversionError.unwritable
        }

        var options = format.iconSizes == nil ? properties : [:]
        if format.isLossy {
            options[kCGImageDestinationLossyCompressionQuality] = 0.9
        }
        for frame in frames {
            CGImageDestinationAddImage(destination, frame, options as CFDictionary)
        }

        guard CGImageDestinationFinalize(destination) else {
            // 실패하면 반쯤 쓰인 파일이 남지 않게 지운다
            try? FileManager.default.removeItem(at: url)
            throw ConversionError.unwritable
        }
    }

    /// 비율을 유지한 채 투명한 정사각형 가운데에 맞춰 넣은 아이콘 한 장
    private static func squareIcon(from image: CGImage, size: Int) throws -> CGImage {
        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: 0,
                space: colorSpace, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              ) else {
            throw ConversionError.unwritable
        }
        let scale = CGFloat(size) / CGFloat(max(image.width, image.height, 1))
        let drawSize = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
        let origin = CGPoint(x: (CGFloat(size) - drawSize.width) / 2, y: (CGFloat(size) - drawSize.height) / 2)
        context.interpolationQuality = .high
        context.draw(image, in: CGRect(origin: origin, size: drawSize))
        guard let icon = context.makeImage() else { throw ConversionError.unwritable }
        return icon
    }

    /// 투명 영역을 흰색으로 채운 이미지를 만든다 (JPEG에서 투명 영역이 검게 나오는 것 방지)
    private static func flattenedOnWhite(_ image: CGImage) -> CGImage? {
        let opaqueAlphaInfos: [CGImageAlphaInfo] = [.none, .noneSkipFirst, .noneSkipLast]
        guard !opaqueAlphaInfos.contains(image.alphaInfo) else { return nil }

        guard let colorSpace = CGColorSpace(name: CGColorSpace.sRGB),
              let context = CGContext(
                data: nil,
                width: image.width,
                height: image.height,
                bitsPerComponent: 8,
                bytesPerRow: 0,
                space: colorSpace,
                bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue
              ) else {
            return nil
        }

        let rect = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(red: 1, green: 1, blue: 1, alpha: 1))
        context.fill(rect)
        context.draw(image, in: rect)
        return context.makeImage()
    }

    /// 같은 이름의 파일이 있으면 "이름 2", "이름 3"처럼 번호를 붙인다
    static func uniqueURL(baseName: String, fileExtension: String, in folder: URL) -> URL {
        var candidate = folder.appendingPathComponent(baseName).appendingPathExtension(fileExtension)
        var index = 2
        while FileManager.default.fileExists(atPath: candidate.path) {
            candidate = folder
                .appendingPathComponent("\(baseName) \(index)")
                .appendingPathExtension(fileExtension)
            index += 1
        }
        return candidate
    }
}
