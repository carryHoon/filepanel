#if os(macOS)
import AppKit
import Compression
import PDFKit
import Vision

/// macOS 내장 문서 엔진(NSAttributedString, TextEdit과 같은 엔진)으로 워드 계열 문서를 변환한다.
/// 글자 스타일·문단·목록·표·이미지는 대체로 유지되지만, Word 전용 레이아웃
/// (머리글/바닥글, 각주, 도형)은 달라질 수 있다.
///
/// 품질을 위해 하는 일
/// - 문서 → PDF: 원본 용지·여백을 따르고, 한국어는 어절 단위로 줄을 바꾸며,
///   이 Mac에 없는 글꼴(맑은 고딕 등)은 비슷한 글꼴로 바꿔 줄 간격이 들쭉날쭉하지 않게 한다.
/// - PDF → 문서: 줄마다 끊긴 글자를 위치 정보로 다시 문단으로 묶고, 스캔 PDF는 문서 인식(OCR)으로 글자를 읽는다.
nonisolated enum DocumentConverter {
    enum DocumentError: LocalizedError {
        case unreadable
        case noText
        case unwritable

        var errorDescription: String? {
            switch self {
            case .unreadable: "문서를 열 수 없어요."
            case .noText: "PDF에서 글자를 찾지 못했어요."
            case .unwritable: "문서를 저장할 수 없어요."
            }
        }
    }

    /// 읽은 문서와 원본의 쪽 설정 (용지 크기·여백)
    /// 만든 뒤에는 바꾸지 않으므로 스레드 사이에 넘겨도 안전하다 (HTML은 메인 스레드에서 읽어 넘겨받는다)
    private struct Document: @unchecked Sendable {
        var content: NSAttributedString
        var layout: PageLayout
        var fonts = FontHints()
    }

    /// 쪽 설정. 원본에 정보가 없으면 A4·2.54cm(Word 기본값)를 쓴다.
    private struct PageLayout {
        var paperSize = CGSize(width: 595.28, height: 841.89)
        var margins = NSEdgeInsets(top: 72, left: 72, bottom: 72, right: 72)

        var textSize: CGSize {
            CGSize(width: paperSize.width - margins.left - margins.right,
                   height: paperSize.height - margins.top - margins.bottom)
        }

        /// 문서 속성에서 용지·여백을 읽는다. 말이 안 되는 값(0, 너무 큰 여백)은 무시한다.
        init(attributes: [NSAttributedString.DocumentAttributeKey: Any] = [:]) {
            if let size = (attributes[.paperSize] as? NSValue)?.sizeValue,
               (200...3000).contains(size.width), (200...3000).contains(size.height) {
                paperSize = size
            }
            func margin(_ key: NSAttributedString.DocumentAttributeKey) -> CGFloat? {
                guard let value = (attributes[key] as? NSNumber).map({ CGFloat($0.doubleValue) }),
                      (0...paperSize.width / 3).contains(value) else { return nil }
                return value
            }
            margins.top = margin(.topMargin) ?? margins.top
            margins.left = margin(.leftMargin) ?? margins.left
            margins.bottom = margin(.bottomMargin) ?? margins.bottom
            margins.right = margin(.rightMargin) ?? margins.right
        }

        var documentAttributes: [NSAttributedString.DocumentAttributeKey: Any] {
            [
                .paperSize: NSValue(size: paperSize),
                .topMargin: margins.top, .leftMargin: margins.left,
                .bottomMargin: margins.bottom, .rightMargin: margins.right,
            ]
        }
    }

    /// 잘못된 입력으로 끝없이 페이지가 늘어나는 것을 막는 상한
    private static let maxPages = 2000
    /// 스캔 PDF를 글자 인식할 때의 해상도. 300dpi가 OCR 정확도와 속도의 균형점이다.
    private static let ocrScale: CGFloat = 300 / 72
    private static let ocrMaxPixelSide: CGFloat = 5000

    static func convert(_ source: URL, from sourceFormat: ImageFormat, to format: ImageFormat, into folder: URL) async throws -> [URL] {
        let sourceAccess = source.startAccessingSecurityScopedResource()
        let folderAccess = folder.startAccessingSecurityScopedResource()
        defer {
            if sourceAccess { source.stopAccessingSecurityScopedResource() }
            if folderAccess { folder.stopAccessingSecurityScopedResource() }
        }

        let document = sourceFormat == .pdf ? try await extractText(fromPDF: source) : try await read(source, as: sourceFormat)
        let baseName = source.deletingPathExtension().lastPathComponent

        switch format {
        case .pdf:
            let url = ImageConverter.uniqueURL(baseName: baseName, fileExtension: "pdf", in: folder)
            try write(makePDF(from: document, title: baseName), to: url)
            return [url]

        case .png, .jpeg, .jpg:
            // 문서 → PDF로 조판한 뒤, 기존 PDF → 이미지 경로로 페이지마다 한 장씩 만든다
            let workDirectory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: workDirectory, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: workDirectory) }
            let pdfURL = workDirectory.appendingPathComponent(baseName).appendingPathExtension("pdf")
            try write(makePDF(from: document, title: baseName), to: pdfURL)
            return try ImageConverter.convert(pdfURL, from: .pdf, to: format, into: folder)

        default:
            guard let type = documentType(for: format) else { throw DocumentError.unwritable }
            // 원본의 용지·여백을 그대로 넘겨서 Word에서 열어도 같은 쪽 설정이 되게 한다
            var attributes = document.layout.documentAttributes
            attributes[.documentType] = type
            if type == .plain {
                attributes = [.documentType: type, .characterEncoding: String.Encoding.utf8.rawValue]
            }
            let content = document.content
            let data: Data
            do {
                data = try content.data(from: NSRange(location: 0, length: content.length), documentAttributes: attributes)
            } catch {
                throw DocumentError.unwritable
            }
            let url = ImageConverter.uniqueURL(baseName: baseName, fileExtension: format.fileExtension, in: folder)
            try write(data, to: url)
            return [url]
        }
    }

    // MARK: - 읽기

    private static func documentType(for format: ImageFormat) -> NSAttributedString.DocumentType? {
        switch format {
        case .docx: .officeOpenXML
        case .doc: .docFormat
        case .rtf: .rtf
        case .rtfd: .rtfd
        case .odt: .openDocument
        case .txt: .plain
        case .html: .html
        case .webArchive: .webArchive
        default: nil
        }
    }

    private static func read(_ url: URL, as format: ImageFormat) async throws -> Document {
        switch format {
        case .txt:
            return Document(content: try readPlainText(url), layout: PageLayout())
        case .markdown:
            guard let text = try? readPlainText(url).string else { throw DocumentError.unreadable }
            return Document(content: MarkdownReader.attributedString(from: text), layout: PageLayout())
        case .html, .webArchive:
            // HTML·웹 아카이브는 WebKit으로 읽어서 메인 스레드에서만 열 수 있다
            guard let type = documentType(for: format) else { throw DocumentError.unreadable }
            return try await MainActor.run { try readAttributed(url, type: type) }
        default:
            guard let type = documentType(for: format) else { throw DocumentError.unreadable }
            var document = try readAttributed(url, type: type)
            // DOCX·ODT는 원본이 지정한 글꼴 이름을 파일에서 직접 읽어 둔다 (없는 글꼴은 macOS가 Times로 바꿔 버리기 때문)
            if format == .docx || format == .odt {
                document.fonts = FontHints(declaredIn: url)
            }
            // macOS 문서 엔진이 버리는 줄 간격·문단 간격·들여쓰기를 원본 XML에서 다시 입힌다
            if format == .docx {
                document.content = DocxParagraphs.apply(to: document.content, docx: url)
            }
            return document
        }
    }

    private static func readAttributed(_ url: URL, type: NSAttributedString.DocumentType) throws -> Document {
        var attributes: NSDictionary?
        let options: [NSAttributedString.DocumentReadingOptionKey: Any] = [.documentType: type, .timeout: 20]
        do {
            let content = try NSAttributedString(url: url, options: options, documentAttributes: &attributes)
            let documentAttributes = attributes as? [NSAttributedString.DocumentAttributeKey: Any] ?? [:]
            return Document(content: content, layout: PageLayout(attributes: documentAttributes))
        } catch {
            throw DocumentError.unreadable
        }
    }

    /// 텍스트 파일을 여러 인코딩으로 차례로 시도해 읽는다.
    /// 윈도우 메모장에서 저장한 옛 한글(CP949/EUC-KR) 파일은 macOS의 자동 추측으로는 못 읽는 경우가 있다.
    private static func readPlainText(_ url: URL) throws -> NSAttributedString {
        guard let data = try? Data(contentsOf: url) else { throw DocumentError.unreadable }
        let attributes: [NSAttributedString.Key: Any] = [.font: NSFont.systemFont(ofSize: 11)]

        // BOM이 있거나 UTF-8이면 그대로
        if let string = String(data: data, encoding: .utf8) ?? decodeWithBOM(data) {
            return NSAttributedString(string: string, attributes: attributes)
        }
        // 한국어 → 일본어 → 중국어 순. 서유럽(Latin-1)은 어떤 바이트든 읽혀서 맨 마지막에 둔다.
        let fallbacks: [CFStringEncodings] = [.dosKorean, .EUC_KR, .shiftJIS, .GB_18030_2000, .big5]
        for encoding in fallbacks {
            let nsEncoding = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(encoding.rawValue))
            if let string = String(data: data, encoding: String.Encoding(rawValue: nsEncoding)) {
                return NSAttributedString(string: string, attributes: attributes)
            }
        }
        if let string = String(data: data, encoding: .windowsCP1252) ?? String(data: data, encoding: .isoLatin1) {
            return NSAttributedString(string: string, attributes: attributes)
        }
        throw DocumentError.unreadable
    }

    private static func decodeWithBOM(_ data: Data) -> String? {
        let bytes = [UInt8](data.prefix(2))
        guard bytes == [0xFF, 0xFE] || bytes == [0xFE, 0xFF] else { return nil }
        return String(data: data, encoding: .utf16)
    }

    // MARK: - PDF → 문서

    /// PDF의 글자를 문단 단위로 다시 묶어 뽑아낸다. 글자 정보가 없는 쪽(스캔)은 문서 인식(OCR)으로 읽는다.
    private static func extractText(fromPDF url: URL) async throws -> Document {
        guard let pdf = PDFDocument(url: url), pdf.pageCount > 0 else { throw DocumentError.unreadable }
        let result = NSMutableAttributedString()
        var layout = PageLayout()
        if let first = pdf.page(at: 0) {
            layout.paperSize = visibleSize(of: first)
        }

        for index in 0..<min(pdf.pageCount, maxPages) {
            guard let page = pdf.page(at: index) else { continue }
            var pageText = PDFTextReflow.paragraphs(in: page)
            if pageText.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                pageText = (try? await recognizeText(on: page)) ?? NSAttributedString()
            }
            guard pageText.length > 0 else { continue }
            if result.length > 0 {
                // 쪽 나눔 문자: Word·Pages에서 열면 원본처럼 다음 쪽에서 시작한다
                result.append(NSAttributedString(string: "\u{0C}"))
            }
            result.append(pageText)
        }
        // 글자가 하나도 없으면 빈 문서를 만들지 않고 알려준다
        guard !result.string.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw DocumentError.noText
        }
        return Document(content: result, layout: layout)
    }

    /// 회전을 반영한 실제 보이는 쪽 크기
    private static func visibleSize(of page: PDFPage) -> CGSize {
        let box = page.bounds(for: .cropBox)
        return page.rotation % 180 == 0 ? box.size : CGSize(width: box.height, height: box.width)
    }

    /// 스캔한 쪽을 이미지로 그려 문서 인식(OCR)으로 문단·표를 읽는다 (기기 안에서만 처리)
    private static func recognizeText(on page: PDFPage) async throws -> NSAttributedString {
        let size = visibleSize(of: page)
        let scale = min(ocrScale, ocrMaxPixelSide / max(size.width, size.height, 1))
        guard let image = ImageConverter.render(page, scale: scale) else { return NSAttributedString() }

        var request = RecognizeDocumentsRequest()
        request.textRecognitionOptions.recognitionLanguages = [
            Locale.Language(identifier: "ko"), Locale.Language(identifier: "en"),
            Locale.Language(identifier: "ja"), Locale.Language(identifier: "zh-Hans"),
        ]
        request.textRecognitionOptions.useLanguageCorrection = true
        guard let document = try await request.perform(on: image).first?.document else {
            return NSAttributedString()
        }

        // 표 안의 글자는 표로 따로 넣으므로 문단 목록에서는 뺀다
        let tableBoxes = document.tables.map { $0.boundingRegion.boundingBox.cgRect }
        func isInsideTable(_ box: CGRect) -> Bool {
            tableBoxes.contains { $0.insetBy(dx: -0.005, dy: -0.005).contains(CGPoint(x: box.midX, y: box.midY)) }
        }

        // 문단과 표를 위에서 아래 순서로 섞어서 넣는다 (Vision 좌표는 아래가 0)
        var blocks: [(top: CGFloat, text: NSAttributedString)] = []
        let bodyFont = NSFont.systemFont(ofSize: 11)
        for paragraph in document.paragraphs {
            let box = paragraph.boundingRegion.boundingBox.cgRect
            guard !isInsideTable(box) else { continue }
            let text = paragraph.transcript.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !text.isEmpty else { continue }
            let joined = text.components(separatedBy: .newlines).reduce("") { PDFTextReflow.join($0, $1) }
            blocks.append((box.maxY, NSAttributedString(string: joined + "\n", attributes: [
                .font: bodyFont, .paragraphStyle: PDFTextReflow.bodyParagraphStyle,
            ])))
        }
        for table in document.tables {
            let rows = table.rows.map { row in
                row.map { $0.content.text.transcript.trimmingCharacters(in: .whitespacesAndNewlines) }
            }
            blocks.append((table.boundingRegion.boundingBox.cgRect.maxY, makeTable(rows, font: bodyFont)))
        }

        let result = NSMutableAttributedString()
        for block in blocks.sorted(by: { $0.top > $1.top }) {
            result.append(block.text)
        }
        return result
    }

    /// 인식한 표를 문서 표(NSTextTable)로 만든다. Word·Pages에서 열면 실제 표로 보인다.
    private static func makeTable(_ rows: [[String]], font: NSFont) -> NSAttributedString {
        let columnCount = rows.map(\.count).max() ?? 0
        guard columnCount > 0 else { return NSAttributedString() }
        let table = NSTextTable()
        table.numberOfColumns = columnCount
        table.collapsesBorders = true
        table.layoutAlgorithm = .automaticLayoutAlgorithm

        let result = NSMutableAttributedString()
        for (rowIndex, row) in rows.enumerated() {
            for column in 0..<columnCount {
                let block = NSTextTableBlock(table: table, startingRow: rowIndex, rowSpan: 1, startingColumn: column, columnSpan: 1)
                block.setWidth(0.5, type: .absoluteValueType, for: .border)
                block.setBorderColor(.gray)
                block.setWidth(4, type: .absoluteValueType, for: .padding)
                let style = NSMutableParagraphStyle()
                style.textBlocks = [block]
                let text = column < row.count ? row[column] : ""
                result.append(NSAttributedString(string: text + "\n", attributes: [.font: font, .paragraphStyle: style]))
            }
        }
        return result
    }

    // MARK: - 문서 → PDF 조판

    /// 이 Mac에 없는 글꼴을 대신할 한글 글꼴. 명조(바탕) 계열과 고딕 계열을 구분한다.
    private static let koreanSans = "AppleSDGothicNeo-Regular"
    private static let koreanSansBold = "AppleSDGothicNeo-Bold"
    private static let koreanSerif = "AppleMyungjo"

    /// 조판 전에 글꼴·줄바꿈·그림 크기를 정리한다
    private static func prepareForLayout(_ content: NSAttributedString, textSize: CGSize, fonts hints: FontHints) -> NSAttributedString {
        let text = NSMutableAttributedString(attributedString: content)
        let fullRange = NSRange(location: 0, length: text.length)
        let string = text.string as NSString

        // 1) 글꼴 정리: 한글이 들어 있는데 그 글꼴에 한글이 없으면(맑은 고딕 대신 들어간 영문 글꼴 등)
        //    글자마다 다른 대체 글꼴이 섞여 줄 높이가 들쭉날쭉해지므로, 비슷한 한글 글꼴 하나로 맞춘다.
        //    macOS 문서 엔진은 이 Mac에 없는 글꼴을 모두 Times로 바꿔 읽으므로, Times는 '원래 글꼴을 모름'으로 보고
        //    원본 파일에 적힌 글꼴 종류(고딕/명조)에 맞춰 바꾼다.
        text.enumerateAttribute(.font, in: fullRange) { value, range, _ in
            guard let font = value as? NSFont else { return }
            let isFallback = font.familyName == "Times"
            let hasHangul = string.substring(with: range).unicodeScalars.contains(where: isHangul)
            if hasHangul && !font.coveredCharacterSet.contains(UnicodeScalar(0xAC00)!) {
                let serif = isFallback ? hints.eastAsianSerif : isSerif(font)
                text.addAttribute(.font, value: koreanFont(like: font, serif: serif), range: range)
            } else if isFallback, let latinSerif = hints.latinSerif {
                text.addAttribute(.font, value: latinFont(like: font, serif: latinSerif), range: range)
            }
        }

        // 2) 문단 정리: 한국어는 어절(띄어쓰기) 단위로 줄을 바꾸고, 한 문단 안의 줄 간격을 고르게 한다
        string.enumerateSubstrings(in: fullRange, options: [.byParagraphs, .substringNotRequired]) { _, _, paragraphRange, _ in
            guard paragraphRange.length > 0 else { return }
            let current = (text.attribute(.paragraphStyle, at: paragraphRange.location, effectiveRange: nil) as? NSParagraphStyle)
                ?? .default
            guard let style = current.mutableCopy() as? NSMutableParagraphStyle else { return }
            style.lineBreakStrategy = [.standard, .hangulWordPriority, .pushOut]

            // 글꼴마다 줄 높이가 달라 한 문단에서 줄 간격이 들쭉날쭉한 것을 막는다.
            // 줄 높이를 직접 지정한 문단, 표, 그림이 있는 문단은 원본 설정을 그대로 둔다.
            var hasAttachment = false
            var tallestLine: CGFloat = 0
            text.enumerateAttributes(in: paragraphRange) { attributes, _, _ in
                if attributes[.attachment] != nil { hasAttachment = true }
                if let font = attributes[.font] as? NSFont {
                    tallestLine = max(tallestLine, ceil(font.ascender - font.descender + font.leading))
                }
            }
            if !hasAttachment && style.textBlocks.isEmpty && style.minimumLineHeight == 0 && style.maximumLineHeight == 0 {
                style.minimumLineHeight = tallestLine
            }
            text.addAttribute(.paragraphStyle, value: style, range: paragraphRange)
        }

        // 3) 그림이 본문보다 크면 잘리지 않게 본문 크기에 맞춰 줄인다
        text.enumerateAttribute(.attachment, in: fullRange) { value, _, _ in
            guard let attachment = value as? NSTextAttachment else { return }
            var size = attachment.bounds.size
            if size == .zero {
                size = attachment.image?.size ?? attachment.attachmentCell?.cellSize() ?? .zero
            }
            guard size.width > 0, size.height > 0 else { return }
            let scale = min(1, textSize.width / size.width, textSize.height * 0.95 / size.height)
            if scale < 1 {
                attachment.bounds = CGRect(origin: attachment.bounds.origin,
                                           size: CGSize(width: size.width * scale, height: size.height * scale))
            }
        }
        return text
    }

    private static func isHangul(_ scalar: Unicode.Scalar) -> Bool {
        (0xAC00...0xD7A3).contains(scalar.value) || (0x1100...0x11FF).contains(scalar.value) || (0x3130...0x318F).contains(scalar.value)
    }

    private static func isSerif(_ font: NSFont) -> Bool {
        let traits = font.fontDescriptor.symbolicTraits
        return traits.contains(.classModernSerifs) || traits.contains(.classOldStyleSerifs)
            || traits.contains(.classTransitionalSerifs) || traits.contains(.classClarendonSerifs)
            || FontHints.classify(font.familyName ?? font.fontName) == true
    }

    /// 원래 글꼴과 굵기·크기·명조/고딕 느낌이 비슷한 한글 글꼴.
    /// 애플 명조는 굵은 글꼴이 없어서, 굵은 명조는 굵은 고딕으로 대신한다 (가짜 굵게보다 읽기 좋다).
    private static func koreanFont(like font: NSFont, serif: Bool) -> NSFont {
        let bold = font.fontDescriptor.symbolicTraits.contains(.bold)
        let name = serif && !bold ? koreanSerif : (bold ? koreanSansBold : koreanSans)
        return NSFont(name: name, size: font.pointSize) ?? font
    }

    /// 없는 영문 글꼴의 대체: 고딕 계열(Calibri·Arial 등)은 Helvetica Neue, 명조 계열은 Word와 글자 폭이 같은 Times New Roman
    private static func latinFont(like font: NSFont, serif: Bool) -> NSFont {
        let traits = font.fontDescriptor.symbolicTraits.intersection([.bold, .italic])
        let family = serif ? "Times New Roman" : "Helvetica Neue"
        let descriptor = NSFontDescriptor(fontAttributes: [.family: family]).withSymbolicTraits(traits)
        return NSFont(descriptor: descriptor, size: font.pointSize) ?? font
    }

    /// 문서를 원본 용지 크기로 나눠 PDF로 그린다 (TextKit으로 페이지마다 텍스트 영역을 채워 나간다)
    private static func makePDF(from document: Document, title: String) throws -> Data {
        let layout = document.layout
        let data = NSMutableData()
        var mediaBox = CGRect(origin: .zero, size: layout.paperSize)
        let info: [CFString: Any] = [kCGPDFContextTitle: title, kCGPDFContextCreator: "파일패널"]
        guard let consumer = CGDataConsumer(data: data as CFMutableData),
              let context = CGContext(consumer: consumer, mediaBox: &mediaBox, info as CFDictionary) else {
            throw DocumentError.unwritable
        }

        let storage = NSTextStorage(attributedString: prepareForLayout(document.content, textSize: layout.textSize, fonts: document.fonts))
        let layoutManager = NSLayoutManager()
        layoutManager.typesetterBehavior = .latestBehavior
        layoutManager.allowsNonContiguousLayout = false
        layoutManager.usesFontLeading = true
        storage.addLayoutManager(layoutManager)

        // 글자가 다 들어갈 때까지 페이지(텍스트 영역)를 하나씩 추가한다.
        // 쪽 나눔 문자(\f)를 만나면 TextKit이 다음 텍스트 영역(다음 쪽)으로 넘긴다.
        var containers: [NSTextContainer] = []
        repeat {
            let container = NSTextContainer(size: layout.textSize)
            container.lineFragmentPadding = 0
            layoutManager.addTextContainer(container)
            containers.append(container)
        } while NSMaxRange(layoutManager.glyphRange(for: containers[containers.count - 1])) < layoutManager.numberOfGlyphs
            && containers.count < maxPages

        let origin = CGPoint(x: layout.margins.left, y: layout.margins.top)
        NSGraphicsContext.saveGraphicsState()
        // 텍스트는 위에서 아래로 그려지므로 뒤집힌 좌표계로 그린다
        NSGraphicsContext.current = NSGraphicsContext(cgContext: context, flipped: true)
        for container in containers {
            context.beginPDFPage(nil)
            context.saveGState()
            context.translateBy(x: 0, y: layout.paperSize.height)
            context.scaleBy(x: 1, y: -1)
            let glyphRange = layoutManager.glyphRange(for: container)
            layoutManager.drawBackground(forGlyphRange: glyphRange, at: origin)
            layoutManager.drawGlyphs(forGlyphRange: glyphRange, at: origin)
            context.restoreGState()
            context.endPDFPage()
        }
        NSGraphicsContext.restoreGraphicsState()
        context.closePDF()
        return data as Data
    }

    private static func write(_ data: Data, to url: URL) throws {
        do {
            try data.write(to: url, options: .atomic)
        } catch {
            throw DocumentError.unwritable
        }
    }
}

// MARK: - 원본 글꼴 정보

/// 원본 문서가 지정한 글꼴이 고딕(산세리프) 계열인지 명조(세리프) 계열인지.
/// DOCX·ODT는 압축(zip) 안의 XML에 글꼴 이름이 적혀 있어서, 이 Mac에 그 글꼴이 없어도 종류는 알 수 있다.
nonisolated struct FontHints {
    /// 한글 글꼴이 명조 계열인지. 알 수 없으면 요즘 한국어 문서 기본값(맑은 고딕)에 맞춰 고딕으로 본다.
    var eastAsianSerif = false
    /// 영문 글꼴이 명조 계열인지. 알 수 없으면 nil (그대로 둔다)
    var latinSerif: Bool?

    init() {}

    init(declaredIn url: URL) {
        guard let archive = ZipReader(url: url) else { return }
        let parts = ["word/document.xml", "word/styles.xml", "word/theme/theme1.xml", "content.xml", "styles.xml"]
        let xml = parts.compactMap { archive.file(named: $0) }.compactMap { String(data: $0, encoding: .utf8) }.joined()
        guard let regex = try? NSRegularExpression(
            pattern: #"(w:ascii|w:hAnsi|w:eastAsia|<a:latin typeface|<a:ea typeface|style:font-name|fo:font-family|svg:font-family|style:font-family-asian)="([^"]+)""#
        ) else { return }

        var eastAsian = (serif: 0, sans: 0)
        var latin = (serif: 0, sans: 0)
        for match in regex.matches(in: xml, range: NSRange(xml.startIndex..., in: xml)) {
            guard let keyRange = Range(match.range(at: 1), in: xml), let nameRange = Range(match.range(at: 2), in: xml),
                  let serif = Self.classify(String(xml[nameRange])) else { continue }
            let key = xml[keyRange]
            let isEastAsian = key.contains("eastAsia") || key.contains("a:ea") || key.contains("asian")
                || Self.isKoreanFontName(String(xml[nameRange]))
            if isEastAsian {
                if serif { eastAsian.serif += 1 } else { eastAsian.sans += 1 }
            } else {
                if serif { latin.serif += 1 } else { latin.sans += 1 }
            }
        }
        eastAsianSerif = eastAsian.serif > eastAsian.sans
        if latin.serif + latin.sans > 0 {
            latinSerif = latin.serif > latin.sans
        }
    }

    private static let serifNames = [
        "바탕", "batang", "궁서", "gungsuh", "명조", "myeongjo", "myungjo", "함초롬바탕", "hcr batang", "serif",
        "times", "cambria", "georgia", "garamond", "palatino", "book antiqua", "century", "minion", "mincho", "song", "ming",
    ]
    private static let sansNames = [
        "고딕", "gothic", "돋움", "dotum", "굴림", "gulim", "함초롬돋움", "hcr dotum", "pretendard", "spoqa", "sans",
        "calibri", "arial", "segoe", "helvetica", "verdana", "tahoma", "aptos", "candara", "corbel", "gill", "roboto", "malgun", "맑은",
    ]
    private static let koreanHints = ["고딕", "바탕", "돋움", "굴림", "궁서", "명조", "함초롬", "malgun", "batang", "dotum", "gulim", "gungsuh", "nanum", "나눔", " kr"]

    /// 글꼴 이름으로 명조(true)/고딕(false)을 판단한다. 모르면 nil. (테마 자리표시자 "+mn-ea" 등도 nil)
    static func classify(_ name: String) -> Bool? {
        let lower = name.lowercased()
        guard !lower.hasPrefix("+") else { return nil }
        // "Noto Sans Serif" 같은 이름은 없지만, "sans"가 먼저 걸리도록 고딕을 먼저 본다
        if sansNames.contains(where: lower.contains) { return false }
        if serifNames.contains(where: lower.contains) { return true }
        return nil
    }

    private static func isKoreanFontName(_ name: String) -> Bool {
        let lower = name.lowercased()
        return koreanHints.contains(where: lower.contains)
    }
}

/// DOCX·ODT 안의 XML 몇 개만 꺼내 보는 최소한의 zip 읽기 (압축 해제는 macOS Compression 프레임워크)
nonisolated struct ZipReader {
    private let data: Data
    private var entries: [String: (method: UInt16, compressedSize: Int, size: Int, offset: Int)] = [:]

    init?(url: URL) {
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe), data.count > 22 else { return nil }
        self.data = data
        // 파일 끝의 '중앙 디렉터리 끝' 레코드를 찾는다 (뒤에 주석이 붙을 수 있어 뒤에서부터 찾는다)
        guard let end = stride(from: data.count - 22, through: max(0, data.count - 65_557), by: -1)
            .first(where: { readUInt32(at: $0) == 0x0605_4B50 }) else { return nil }
        let count = Int(readUInt16(at: end + 10))
        var position = Int(readUInt32(at: end + 16))
        for _ in 0..<count {
            guard position + 46 <= data.count, readUInt32(at: position) == 0x0201_4B50 else { break }
            let method = readUInt16(at: position + 10)
            let compressedSize = Int(readUInt32(at: position + 20))
            let size = Int(readUInt32(at: position + 24))
            let nameLength = Int(readUInt16(at: position + 28))
            let extraLength = Int(readUInt16(at: position + 30))
            let commentLength = Int(readUInt16(at: position + 32))
            let offset = Int(readUInt32(at: position + 42))
            let nameStart = position + 46
            guard nameStart + nameLength <= data.count else { break }
            let name = String(decoding: data[data.startIndex + nameStart ..< data.startIndex + nameStart + nameLength], as: UTF8.self)
            entries[name] = (method, compressedSize, size, offset)
            position = nameStart + nameLength + extraLength + commentLength
        }
    }

    func file(named name: String) -> Data? {
        // 너무 큰 항목(수십 MB XML)은 글꼴 정보를 위해 풀 가치가 없다
        guard let entry = entries[name], entry.size > 0, entry.compressedSize > 0, entry.size < 50_000_000,
              readUInt32(at: entry.offset) == 0x0403_4B50 else { return nil }
        let start = entry.offset + 30 + Int(readUInt16(at: entry.offset + 26)) + Int(readUInt16(at: entry.offset + 28))
        guard start + entry.compressedSize <= data.count else { return nil }
        let compressed = data[data.startIndex + start ..< data.startIndex + start + entry.compressedSize]
        switch entry.method {
        case 0:
            return Data(compressed)
        case 8:
            // zip의 deflate는 헤더 없는 원시 deflate이고, Apple의 COMPRESSION_ZLIB가 바로 그 형식이다
            var output = Data(count: entry.size)
            let written = output.withUnsafeMutableBytes { destination in
                compressed.withUnsafeBytes { source in
                    compression_decode_buffer(
                        destination.bindMemory(to: UInt8.self).baseAddress!, entry.size,
                        source.bindMemory(to: UInt8.self).baseAddress!, entry.compressedSize,
                        nil, COMPRESSION_ZLIB
                    )
                }
            }
            return written == entry.size ? output : nil
        default:
            return nil
        }
    }

    private func readUInt16(at offset: Int) -> UInt16 {
        guard offset >= 0, offset + 2 <= data.count else { return 0 }
        let base = data.startIndex + offset
        return UInt16(data[base]) | UInt16(data[base + 1]) << 8
    }

    private func readUInt32(at offset: Int) -> UInt32 {
        guard offset >= 0, offset + 4 <= data.count else { return 0 }
        return UInt32(readUInt16(at: offset)) | UInt32(readUInt16(at: offset + 2)) << 16
    }
}

// MARK: - PDF 줄 → 문단 재구성

/// PDF는 글자를 '줄' 단위로만 저장한다. 그대로 옮기면 줄마다 강제 줄바꿈이 생겨
/// 워드에서 문장이 중간에 끊기고 간격이 엉망이 된다. 줄의 위치·크기로 문단을 다시 묶는다.
nonisolated enum PDFTextReflow {
    private struct Line {
        let text: NSAttributedString
        let bounds: CGRect
        var fontSize: CGFloat
    }

    static var bodyParagraphStyle: NSParagraphStyle {
        let style = NSMutableParagraphStyle()
        style.paragraphSpacing = 6
        style.lineBreakStrategy = [.standard, .hangulWordPriority, .pushOut]
        return style
    }

    static func paragraphs(in page: PDFPage) -> NSAttributedString {
        let lines = readLines(in: page)
        guard !lines.isEmpty else { return NSAttributedString() }

        // 본문 오른쪽 끝(대부분의 줄이 닿는 위치)과 왼쪽 시작
        let rightEdge = lines.map(\.bounds.maxX).max() ?? 0
        let leftEdge = lines.map(\.bounds.minX).min() ?? 0
        let pageCenter = page.bounds(for: .cropBox).midX

        let result = NSMutableAttributedString()
        var paragraph = NSMutableAttributedString()
        var paragraphLines: [Line] = []

        func flush() {
            guard paragraph.length > 0 else { return }
            let style = (bodyParagraphStyle.mutableCopy() as? NSMutableParagraphStyle) ?? NSMutableParagraphStyle()
            // 한 줄짜리이고 가운데에 놓인 문단(제목 등)은 가운데 정렬
            if paragraphLines.count == 1, let line = paragraphLines.first,
               abs(line.bounds.midX - pageCenter) < 12, line.bounds.minX > leftEdge + 24 {
                style.alignment = .center
            }
            // 첫 줄 들여쓰기 유지
            if paragraphLines.count > 1, let first = paragraphLines.first, first.bounds.minX - leftEdge > 6 {
                style.firstLineHeadIndent = min(first.bounds.minX - leftEdge, 72)
            }
            paragraph.append(NSAttributedString(string: "\n"))
            paragraph.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: paragraph.length))
            result.append(paragraph)
            paragraph = NSMutableAttributedString()
            paragraphLines = []
        }

        for line in lines {
            if let previous = paragraphLines.last, startsNewParagraph(line, after: previous, rightEdge: rightEdge) {
                flush()
            }
            if let previous = paragraphLines.last {
                appendJoined(line.text, to: paragraph, previousLine: previous.text.string)
            } else {
                paragraph.append(line.text)
            }
            paragraphLines.append(line)
        }
        flush()
        return result
    }

    private static func readLines(in page: PDFPage) -> [Line] {
        guard let selection = page.selection(for: page.bounds(for: .cropBox)) else { return [] }
        return selection.selectionsByLine().compactMap { lineSelection in
            guard let attributed = lineSelection.attributedString else { return nil }
            let text = NSMutableAttributedString(attributedString: attributed)
            // 줄 끝 공백·줄바꿈은 문단을 다시 묶을 때 정리한다
            while let last = text.string.unicodeScalars.last, CharacterSet.whitespacesAndNewlines.contains(last) {
                text.deleteCharacters(in: NSRange(location: text.length - 1, length: 1))
            }
            guard text.length > 0 else { return nil }
            var fontSize: CGFloat = 0
            text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, _, _ in
                fontSize = max(fontSize, (value as? NSFont)?.pointSize ?? 0)
            }
            let bounds = lineSelection.bounds(for: page)
            return Line(text: text, bounds: bounds, fontSize: fontSize > 0 ? fontSize : bounds.height)
        }
    }

    /// 앞 줄과 이어지는 문장인지, 새 문단인지 판단한다
    private static func startsNewParagraph(_ line: Line, after previous: Line, rightEdge: CGFloat) -> Bool {
        let height = max(line.bounds.height, previous.bounds.height, 1)
        let gap = previous.bounds.minY - line.bounds.maxY
        // 위로 올라갔으면 다음 단(칼럼)이나 다른 영역
        if line.bounds.minY > previous.bounds.maxY { return true }
        // 줄 사이가 평소보다 많이 벌어졌으면 문단 사이 간격
        if gap > height * 0.9 { return true }
        // 글자 크기가 다르면 제목과 본문
        if abs(line.fontSize - previous.fontSize) > 1.5 { return true }
        // 목록 기호로 시작
        if startsWithListMarker(line.text.string) { return true }
        // 앞 줄 끝에 남은 자리에 다음 줄 첫 단어가 들어갈 수 있었다면, 줄이 넘친 게 아니라 거기서 문단이 끝난 것
        // (단어 단위 줄바꿈이면 줄 끝이 한 단어 길이만큼 비는 게 정상이라, 고정 기준보다 정확하다)
        let remaining = rightEdge - previous.bounds.maxX
        if remaining > firstWordWidth(of: line) + height * 0.8 { return true }
        // 들여쓰기로 시작하는 줄
        if line.bounds.minX > previous.bounds.minX + height * 1.2 { return true }
        return false
    }

    /// 줄의 첫 단어 폭. 그 줄의 글꼴로 직접 재고, 글꼴 정보가 없으면 글자 수 비율로 어림한다.
    private static func firstWordWidth(of line: Line) -> CGFloat {
        let text = line.text.string
        guard !text.isEmpty else { return 0 }
        let length = (String(text.prefix { !$0.isWhitespace }) as NSString).length
        let measured = line.text.attributedSubstring(from: NSRange(location: 0, length: length)).size().width
        return measured > 0 ? measured : line.bounds.width * CGFloat(length) / CGFloat((text as NSString).length)
    }

    private static let listMarker = try? NSRegularExpression(
        pattern: #"^\s*([•●○◦▪■□◆◇▶►‣∙·\-–—*]|\(?[0-9]{1,3}[.)]|\(?[a-zA-Z가-힣][.)]|[①-⑳])\s"#
    )

    private static func startsWithListMarker(_ text: String) -> Bool {
        listMarker?.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// 앞 줄에 다음 줄을 이어 붙인다. 영어 하이픈 줄바꿈은 합치고, 중국어·일본어는 띄어쓰기 없이 붙인다.
    private static func appendJoined(_ next: NSAttributedString, to paragraph: NSMutableAttributedString, previousLine: String) {
        let joined = join(previousLine, next.string)
        let separatorLength = joined.count - previousLine.count - next.string.count
        if separatorLength < 0 {
            // 하이픈 제거
            paragraph.deleteCharacters(in: NSRange(location: paragraph.length - 1, length: 1))
        } else if separatorLength > 0 {
            let attributes = paragraph.length > 0 ? paragraph.attributes(at: paragraph.length - 1, effectiveRange: nil) : [:]
            paragraph.append(NSAttributedString(string: " ", attributes: attributes))
        }
        paragraph.append(next)
    }

    /// 두 줄을 한 문장으로 잇는 규칙 (OCR 결과에도 같이 쓴다)
    static func join(_ previous: String, _ next: String) -> String {
        guard let last = previous.unicodeScalars.last, let first = next.unicodeScalars.first else {
            return previous + next
        }
        // "inter-\nnational" → "international"
        if last == "-", previous.unicodeScalars.dropLast().last.map(CharacterSet.letters.contains) == true,
           CharacterSet.lowercaseLetters.contains(first) {
            return String(previous.dropLast()) + next
        }
        if isCJKWithoutSpaces(last) && isCJKWithoutSpaces(first) {
            return previous + next
        }
        // "성별·" + "종교", "(" + "참고" 처럼 문장부호 앞뒤에는 띄어쓰기를 넣지 않는다
        if "·/([{“‘<".unicodeScalars.contains(last) || ")]},.:;!?”’>%·".unicodeScalars.contains(first) {
            return previous + next
        }
        return previous + " " + next
    }

    /// 띄어쓰기를 쓰지 않는 문자 (한자·가나·전각 문장부호). 한글은 띄어쓰기를 하므로 제외.
    private static func isCJKWithoutSpaces(_ scalar: Unicode.Scalar) -> Bool {
        switch scalar.value {
        case 0x3000...0x303F, 0x3040...0x30FF, 0x4E00...0x9FFF, 0x3400...0x4DBF, 0xFF00...0xFFEF: true
        default: false
        }
    }
}

// MARK: - Markdown

/// Markdown을 서식 있는 문서로 바꾼다. 제목·목록·인용·코드 블록과 굵게/기울임/코드/링크를 지원한다.
nonisolated enum MarkdownReader {
    private static let bodySize: CGFloat = 11
    private static let headingSizes: [CGFloat] = [22, 18, 15, 13, 12, 11]

    static func attributedString(from markdown: String) -> NSAttributedString {
        let result = NSMutableAttributedString()
        var inCodeBlock = false

        for rawLine in markdown.components(separatedBy: .newlines) {
            let trimmed = rawLine.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("```") {
                inCodeBlock.toggle()
                continue
            }
            let style = NSMutableParagraphStyle()
            style.paragraphSpacing = 4
            style.lineBreakStrategy = [.standard, .hangulWordPriority, .pushOut]

            if inCodeBlock {
                result.append(NSAttributedString(string: rawLine + "\n", attributes: [
                    .font: NSFont.monospacedSystemFont(ofSize: bodySize - 1, weight: .regular),
                    .backgroundColor: NSColor(white: 0.95, alpha: 1),
                    .paragraphStyle: style,
                ]))
                continue
            }

            var content = trimmed
            var font = NSFont.systemFont(ofSize: bodySize)
            // 문서는 흰 종이에 인쇄되므로 다크 모드를 따라가는 시스템 색 대신 고정 색을 쓴다
            var color = NSColor.black

            if let level = headingLevel(of: trimmed) {
                content = String(trimmed.dropFirst(level)).trimmingCharacters(in: .whitespaces)
                font = NSFont.boldSystemFont(ofSize: headingSizes[level - 1])
                style.paragraphSpacingBefore = 8
            } else if trimmed.hasPrefix(">") {
                content = String(trimmed.dropFirst()).trimmingCharacters(in: .whitespaces)
                color = .darkGray
                style.headIndent = 16
                style.firstLineHeadIndent = 16
            } else if let marker = listMarker(of: trimmed) {
                let indent = CGFloat(rawLine.prefix { $0 == " " }.count / 2) * 16
                content = marker.bullet + "\t" + String(trimmed.dropFirst(marker.length))
                style.firstLineHeadIndent = indent
                style.headIndent = indent + 18
                style.tabStops = [NSTextTab(textAlignment: .left, location: indent + 18)]
            } else if trimmed == "---" || trimmed == "***" {
                content = "────────────────────"
                color = .lightGray
            }

            let line = inline(content, font: font)
            line.addAttribute(.foregroundColor, value: color, range: NSRange(location: 0, length: line.length))
            line.append(NSAttributedString(string: "\n"))
            line.addAttribute(.paragraphStyle, value: style, range: NSRange(location: 0, length: line.length))
            result.append(line)
        }
        return result
    }

    private static func headingLevel(of line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...6).contains(hashes), line.dropFirst(hashes).first == " " else { return nil }
        return hashes
    }

    private static func listMarker(of line: String) -> (bullet: String, length: Int)? {
        for marker in ["- ", "* ", "+ "] where line.hasPrefix(marker) {
            return ("•", marker.count)
        }
        let digits = line.prefix { $0.isNumber }
        if !digits.isEmpty, line.dropFirst(digits.count).hasPrefix(". ") {
            return (digits + ".", digits.count + 2)
        }
        return nil
    }

    /// 한 줄 안의 굵게·기울임·코드·링크를 글꼴로 바꾼다
    private static func inline(_ text: String, font: NSFont) -> NSMutableAttributedString {
        let options = AttributedString.MarkdownParsingOptions(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        guard let parsed = try? AttributedString(markdown: text, options: options) else {
            return NSMutableAttributedString(string: text, attributes: [.font: font])
        }
        let result = NSMutableAttributedString()
        for run in parsed.runs {
            let piece = String(parsed[run.range].characters)
            var runFont = font
            var attributes: [NSAttributedString.Key: Any] = [:]
            if let intent = run[AttributeScopes.FoundationAttributes.InlinePresentationIntentAttribute.self] {
                if intent.contains(.code) {
                    runFont = NSFont.monospacedSystemFont(ofSize: font.pointSize - 1, weight: .regular)
                    attributes[.backgroundColor] = NSColor(white: 0.94, alpha: 1)
                }
                var traits: NSFontDescriptor.SymbolicTraits = runFont.fontDescriptor.symbolicTraits
                if intent.contains(.stronglyEmphasized) { traits.insert(.bold) }
                if intent.contains(.emphasized) { traits.insert(.italic) }
                runFont = NSFont(descriptor: runFont.fontDescriptor.withSymbolicTraits(traits), size: runFont.pointSize) ?? runFont
                if intent.contains(.strikethrough) {
                    attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
                }
            }
            if let link = run[AttributeScopes.FoundationAttributes.LinkAttribute.self] {
                attributes[.link] = link
            }
            attributes[.font] = runFont
            result.append(NSAttributedString(string: piece, attributes: attributes))
        }
        return result
    }
}
#endif
