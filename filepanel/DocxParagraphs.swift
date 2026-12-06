#if os(macOS)
import AppKit

/// DOCX의 문단 서식(줄 간격·문단 간격·들여쓰기·정렬)을 원본 XML에서 직접 읽어 다시 입힌다.
///
/// macOS 내장 DOCX 읽기(NSAttributedString)는 글자는 잘 읽지만 문단 서식을 상당 부분 버린다.
/// - 줄 간격(예: 160%)과 문단 뒤 간격이 0이 되어 9쪽짜리 문서가 4쪽으로 빽빽하게 줄어든다.
/// - 'n글자' 단위 들여쓰기·내어쓰기를 잘못 읽어 첫 줄과 나머지 줄이 같이 깊게 들어간다.
/// Word가 실제로 쓰는 우선순위(문서 기본값 → 스타일(상속 포함) → 문단 직접 서식)대로 계산해서 문단마다 맞춘다.
nonisolated enum DocxParagraphs {
    /// 문단 서식 값. Word 단위(twip = 1/20pt, 글자 단위 = 1/100글자) 그대로 담고, 없으면 nil.
    struct Properties {
        var line: Double?
        var lineRule: String?
        var before: Double?
        var after: Double?
        var beforeLines: Double?
        var afterLines: Double?
        var left: Double?
        var right: Double?
        var leftChars: Double?
        var rightChars: Double?
        var firstLine: Double?
        var hanging: Double?
        var firstLineChars: Double?
        var hangingChars: Double?
        var justification: String?
        /// 문단의 한글(동아시아) 글꼴 이름. 줄 높이 계산에 쓴다.
        var fontName: String?
        /// 스타일에 지정된 글자 크기 (반 포인트 단위, 22 = 11pt)
        var fontSize: Double?

        /// 위에 덮어쓸 값이 있는 항목만 덮어쓴다 (Word의 서식 상속 방식)
        mutating func merge(_ other: Properties) {
            line = other.line ?? line
            lineRule = other.lineRule ?? lineRule
            before = other.before ?? before
            after = other.after ?? after
            beforeLines = other.beforeLines ?? beforeLines
            afterLines = other.afterLines ?? afterLines
            left = other.left ?? left
            right = other.right ?? right
            leftChars = other.leftChars ?? leftChars
            rightChars = other.rightChars ?? rightChars
            justification = other.justification ?? justification
            fontName = other.fontName ?? fontName
            fontSize = other.fontSize ?? fontSize
            // 첫 줄 들여쓰기와 내어쓰기는 둘 중 하나만 유효하다. 새로 지정된 쪽이 이전 것을 대신한다.
            if other.firstLine != nil || other.firstLineChars != nil || other.hanging != nil || other.hangingChars != nil {
                firstLine = other.firstLine
                firstLineChars = other.firstLineChars
                hanging = other.hanging
                hangingChars = other.hangingChars
            }
        }
    }

    private struct Paragraph {
        var styleID: String?
        var properties = Properties()
        var text = ""
        /// 글자 묶음(run)마다 직접 지정된 크기. nil이면 스타일·문서 기본값을 물려받는다.
        var runSizes: [Double?] = []
    }

    private struct Style {
        var basedOn: String?
        var properties = Properties()
    }

    /// 원본 DOCX를 읽어 문단 서식을 입힌 결과. 원본을 못 읽으면 그대로 돌려준다.
    static func apply(to content: NSAttributedString, docx url: URL) -> NSAttributedString {
        guard let archive = ZipReader(url: url),
              let documentXML = archive.file(named: "word/document.xml") else { return content }
        let paragraphs = DocumentParser.parse(documentXML)
        guard !paragraphs.isEmpty else { return content }
        let styles = archive.file(named: "word/styles.xml").map(StylesParser.parse) ?? StylesParser.Result()
        // 한국어판 Word 문서에 흔한 호환 옵션: '반자/전자 문자 너비 맞춤'
        let balancesWidths = archive.file(named: "word/settings.xml")
            .flatMap { String(data: $0, encoding: .utf8) }?
            .contains("balanceSingleByteDoubleByteWidth") ?? false

        let result = NSMutableAttributedString(attributedString: content)
        let string = result.string as NSString
        var cursor = 0

        string.enumerateSubstrings(in: NSRange(location: 0, length: string.length), options: .byParagraphs) { substring, range, enclosingRange, _ in
            // 읽은 문단과 원본 문단을 글자 내용으로 짝짓는다 (표·글상자 등으로 순서가 조금 어긋나도 따라간다)
            let key = normalized(substring ?? "")
            let window = cursor..<min(cursor + 8, paragraphs.count)
            guard let index = window.first(where: { normalized(paragraphs[$0].text) == key }) else { return }
            cursor = index + 1

            var properties = styles.defaults
            properties.fontSize = nil
            for style in styleChain(paragraphs[index].styleID ?? styles.defaultStyleID, in: styles.styles) {
                properties.merge(style.properties)
            }
            properties.merge(paragraphs[index].properties)

            let styleRange = enclosingRange.length > 0 ? enclosingRange : range
            guard styleRange.length > 0 else { return }

            // macOS 문서 엔진은 크기를 직접 지정하지 않은 글자를 문서 기본 크기 대신 12pt로 읽는다.
            // 물려받아야 할 크기(스타일 → 문서 기본값, 둘 다 없으면 Word 기본 10pt)로 바로잡는다.
            let runSizes = paragraphs[index].runSizes
            let inherited = CGFloat(properties.fontSize ?? styles.defaultSize ?? 20) / 2
            if runSizes.contains(where: { $0 == nil }), !runSizes.contains(where: { $0 == 24 }), inherited != 12 {
                result.enumerateAttribute(.font, in: styleRange) { value, fontRange, _ in
                    guard let font = value as? NSFont, font.pointSize == 12 else { return }
                    result.addAttribute(.font, value: font.withSize(inherited), range: fontRange)
                }
            }
            // Word는 한 줄에서 가장 큰 글자를 기준으로 줄 높이를 정한다
            var largestFont: NSFont?
            result.enumerateAttribute(.font, in: styleRange) { value, _, _ in
                if let font = value as? NSFont, font.pointSize > (largestFont?.pointSize ?? 0) { largestFont = font }
            }
            let font = largestFont ?? NSFont.systemFont(ofSize: 11)
            let current = (result.attribute(.paragraphStyle, at: styleRange.location, effectiveRange: nil) as? NSParagraphStyle) ?? .default
            guard let style = current.mutableCopy() as? NSMutableParagraphStyle else { return }
            apply(properties, to: style, font: font)
            result.addAttribute(.paragraphStyle, value: style, range: styleRange)
        }
        matchWindowsHangulWidths(in: result)
        if balancesWidths {
            balanceSingleByteWidths(in: result)
        }
        return result
    }

    /// Word의 '반자/전자 문자 너비 맞춤': 띄어쓰기를 전각 폭(1em)의 절반으로 넓힌다.
    /// 이 옵션이 켜진 문서는 Word에서 띄어쓰기가 넓게 보이고 한 줄에 들어가는 글자 수가 적다.
    /// 글자 사이 간격(kern)으로 넓히면 PDF에서 글자를 복사할 때 띄어쓰기가 여러 개로 붙여져서,
    /// 띄어쓰기 글자 자체의 폭을 늘린다(expansion).
    private static func balanceSingleByteWidths(in text: NSMutableAttributedString) {
        let string = text.string as NSString
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont, let width = advance(of: 0x20, in: font as CTFont), width > 0 else { return }
            let factor = font.pointSize / 2 / width
            guard factor > 1.01 else { return }
            for offset in 0..<range.length where string.character(at: range.location + offset) == 0x20 {
                text.addAttribute(.expansion, value: log(factor), range: NSRange(location: range.location + offset, length: 1))
            }
        }
    }

    /// Mac용과 Windows용 글꼴 파일의 한글 폭이 달라 Word와 줄바꿈 위치가 어긋나는 글꼴.
    /// 값은 Word로 변환한 PDF에서 잰 한글 한 글자 폭(em)이다. (나눔고딕: Windows 1.0em, Mac 0.94em)
    private static let windowsHangulAdvance: [String: CGFloat] = ["nanumgothic": 1.0]

    /// 한글 글자 폭을 Windows용 글꼴과 같게 맞춘다 (글자 모양은 그대로 두고 글자 사이만 조금 띄운다)
    private static func matchWindowsHangulWidths(in text: NSMutableAttributedString) {
        let string = text.string as NSString
        text.enumerateAttribute(.font, in: NSRange(location: 0, length: text.length)) { value, range, _ in
            guard let font = value as? NSFont,
                  let family = font.familyName?.lowercased().replacingOccurrences(of: " ", with: ""),
                  let target = windowsHangulAdvance.first(where: { family.hasPrefix($0.key) })?.value,
                  let width = advance(of: 0xAC00, in: font as CTFont) else { return }
            let extra = target * font.pointSize - width
            guard extra > 0.01 else { return }
            for offset in 0..<range.length {
                let location = range.location + offset
                guard (0xAC00...0xD7A3).contains(string.character(at: location)) else { continue }
                // 기존 자간(kern)이 있으면 더해서 원본의 자간 설정을 유지한다
                let current = (text.attribute(.kern, at: location, effectiveRange: nil) as? CGFloat) ?? 0
                text.addAttribute(.kern, value: current + extra, range: NSRange(location: location, length: 1))
            }
        }
    }

    private static func advance(of character: UniChar, in font: CTFont) -> CGFloat? {
        var character = character
        var glyph: CGGlyph = 0
        guard CTFontGetGlyphsForCharacters(font, &character, &glyph, 1), glyph != 0 else { return nil }
        var size = CGSize.zero
        CTFontGetAdvancesForGlyphs(font, .horizontal, &glyph, &size, 1)
        return size.width
    }

    /// Word 단위를 TextKit 문단 스타일로 옮긴다
    private static func apply(_ properties: Properties, to style: NSMutableParagraphStyle, font: NSFont) {
        let fontSize = font.pointSize
        func points(_ twips: Double?) -> CGFloat? { twips.map { CGFloat($0) / 20 } }
        // 'n글자' 단위(1/100글자)는 글자 크기를 한 글자 폭으로 본다 (한글은 정사각형 글자)
        func chars(_ hundredths: Double?) -> CGFloat? { hundredths.map { CGFloat($0) / 100 * fontSize } }

        // 줄 간격: auto는 'Word 기준 한 줄'의 몇 배(240 = 1배), exact는 고정, atLeast는 최소 높이.
        // Word의 한 줄 높이는 글꼴마다 다르고 macOS와도 다르다 (예: 나눔고딕은 Word에서 글자 크기의 약 1.7배).
        // 그래서 TextKit의 배수 대신 Word 기준 높이를 계산해 고정한다.
        let single = wordSingleLineHeight(font: font, declaredName: properties.fontName)
        let line = properties.line.flatMap { $0 > 0 ? CGFloat($0) : nil }
        switch properties.lineRule ?? "auto" {
        case "exact" where line != nil:
            style.minimumLineHeight = line! / 20
            style.maximumLineHeight = line! / 20
            style.lineSpacing = 0
        case "atLeast" where line != nil:
            style.minimumLineHeight = max(line! / 20, single)
            style.maximumLineHeight = 0
            style.lineSpacing = 0
        default:
            // Word는 늘어난 간격을 글자 아래에 둔다. TextKit은 줄 높이를 늘리면 글자 위에 두므로,
            // 줄 높이는 '한 줄'로 고정하고 늘어난 만큼은 줄 사이 간격(lineSpacing)으로 아래에 붙인다.
            let height = single * (line ?? 240) / 240
            let lineHeight = min(single, height)
            style.minimumLineHeight = lineHeight
            style.maximumLineHeight = lineHeight
            style.lineSpacing = max(height - single, 0)
        }
        style.lineHeightMultiple = 0

        // 문단 앞뒤 간격 ('줄 단위' 값이 있으면 그쪽이 우선)
        let lineHeight = fontSize * 1.2
        if let value = properties.beforeLines.map({ CGFloat($0) / 100 * lineHeight }) ?? points(properties.before) {
            style.paragraphSpacingBefore = value
        }
        if let value = properties.afterLines.map({ CGFloat($0) / 100 * lineHeight }) ?? points(properties.after) {
            style.paragraphSpacing = value
        }

        // 들여쓰기 ('글자 단위' 값이 있으면 Word는 그쪽을 쓴다)
        let left = chars(properties.leftChars) ?? points(properties.left) ?? 0
        let right = chars(properties.rightChars) ?? points(properties.right) ?? 0
        let firstLine = chars(properties.firstLineChars) ?? points(properties.firstLine) ?? 0
        let hanging = chars(properties.hangingChars) ?? points(properties.hanging) ?? 0
        style.headIndent = max(left, 0)
        style.firstLineHeadIndent = max(left + firstLine - hanging, 0)
        style.tailIndent = right > 0 ? -right : 0

        switch properties.justification {
        case "both", "distribute", "thaiDistribute": style.alignment = .justified
        case "center": style.alignment = .center
        case "right", "end": style.alignment = .right
        case "left", "start": style.alignment = .left
        default: break
        }
    }

    /// Word가 '한 줄(1배)'로 쓰는 높이.
    /// Windows 글꼴 정보(winAscent+winDescent)를 쓰는 Word 방식을 따르고, Mac 판과 Windows 판 글꼴의
    /// 정보가 달라 차이가 큰 한글 글꼴은 Word로 실제 변환한 결과에서 잰 값을 쓴다.
    private static func wordSingleLineHeight(font: NSFont, declaredName: String?) -> CGFloat {
        let size = font.pointSize
        let name = (declaredName ?? font.familyName ?? font.fontName).lowercased()
        if name.contains("나눔고딕") || name.contains("nanumgothic") || name.contains("nanum gothic") {
            return size * 1.705
        }
        if name.contains("맑은") || name.contains("malgun") {
            return size * 1.33
        }
        // 이 Mac에 없는 글꼴이라 Times로 대체됐으면 글꼴 정보가 의미 없으므로 일반적인 값을 쓴다
        if font.familyName == "Times" {
            return size * 1.2
        }
        let ctFont = font as CTFont
        if let table = CTFontCopyTable(ctFont, CTFontTableTag(kCTFontTableOS2), []) as Data?, table.count >= 78 {
            let bytes = [UInt8](table)
            let ascent = Int(bytes[74]) << 8 | Int(bytes[75])
            let descent = Int(bytes[76]) << 8 | Int(bytes[77])
            let unitsPerEm = CGFloat(CTFontGetUnitsPerEm(ctFont))
            if ascent + descent > 0, unitsPerEm > 0 {
                return CGFloat(ascent + descent) / unitsPerEm * size
            }
        }
        return ceil(font.ascender - font.descender + font.leading)
    }

    private static func styleChain(_ id: String?, in styles: [String: Style]) -> [Style] {
        var chain: [Style] = []
        var current = id
        var visited = Set<String>()
        while let id = current, let style = styles[id], visited.insert(id).inserted {
            chain.insert(style, at: 0) // 바탕 스타일이 먼저 적용되고 파생 스타일이 덮어쓴다
            current = style.basedOn
        }
        return chain
    }

    private static func normalized(_ text: String) -> String {
        String(text.unicodeScalars.filter { !CharacterSet.whitespacesAndNewlines.contains($0) && $0 != "\u{FFFC}" })
    }

    /// w:spacing, w:ind, w:jc 요소의 속성을 Properties에 담는다
    fileprivate static func read(_ element: String, _ attributes: [String: String], into properties: inout Properties) {
        func number(_ key: String) -> Double? { attributes[key].flatMap(Double.init) }
        switch element {
        case "w:spacing":
            properties.line = number("w:line") ?? properties.line
            properties.lineRule = attributes["w:lineRule"] ?? properties.lineRule
            properties.before = number("w:before") ?? properties.before
            properties.after = number("w:after") ?? properties.after
            properties.beforeLines = number("w:beforeLines") ?? properties.beforeLines
            properties.afterLines = number("w:afterLines") ?? properties.afterLines
        case "w:ind":
            properties.left = number("w:left") ?? number("w:start") ?? properties.left
            properties.right = number("w:right") ?? number("w:end") ?? properties.right
            properties.leftChars = number("w:leftChars") ?? number("w:startChars") ?? properties.leftChars
            properties.rightChars = number("w:rightChars") ?? number("w:endChars") ?? properties.rightChars
            properties.firstLine = number("w:firstLine")
            properties.hanging = number("w:hanging")
            properties.firstLineChars = number("w:firstLineChars")
            properties.hangingChars = number("w:hangingChars")
        case "w:jc":
            properties.justification = attributes["w:val"]
        default:
            break
        }
    }

    // MARK: - XML 읽기

    /// document.xml에서 문단마다 스타일·직접 서식·글자를 모은다
    private final class DocumentParser: NSObject, XMLParserDelegate {
        private var paragraphs: [Paragraph] = []
        private var stack: [Paragraph] = []
        private var inParagraphProperties = false
        private var inRunProperties = false
        private var inText = false

        static func parse(_ data: Data) -> [Paragraph] {
            let delegate = DocumentParser()
            let parser = XMLParser(data: data)
            parser.delegate = delegate
            parser.parse()
            return delegate.paragraphs
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "w:p":
                stack.append(Paragraph())
            case "w:pPr":
                inParagraphProperties = true
            case "w:rPr":
                inRunProperties = true
            case "w:r" where !inParagraphProperties:
                if !stack.isEmpty { stack[stack.count - 1].runSizes.append(nil) }
            case "w:sz" where inRunProperties && !inParagraphProperties:
                if !stack.isEmpty, !stack[stack.count - 1].runSizes.isEmpty {
                    stack[stack.count - 1].runSizes[stack[stack.count - 1].runSizes.count - 1] = attributes["w:val"].flatMap(Double.init)
                }
            case "w:t":
                inText = true
            case "w:tab":
                if !inParagraphProperties, !stack.isEmpty { stack[stack.count - 1].text += "\t" }
            case "w:pStyle" where inParagraphProperties && !inRunProperties:
                if !stack.isEmpty { stack[stack.count - 1].styleID = attributes["w:val"] }
            case "w:rFonts" where inRunProperties && !inParagraphProperties:
                // 문단에서 처음 나오는 글자의 한글 글꼴 (없으면 영문 글꼴)
                if !stack.isEmpty, stack[stack.count - 1].properties.fontName == nil {
                    stack[stack.count - 1].properties.fontName = attributes["w:eastAsia"] ?? attributes["w:ascii"]
                }
            case "w:spacing", "w:ind", "w:jc":
                // 문단 서식 안의 값만 (글자 서식 w:rPr 안의 spacing은 자간이라 다른 뜻)
                if inParagraphProperties && !inRunProperties && !stack.isEmpty {
                    DocxParagraphs.read(name, attributes, into: &stack[stack.count - 1].properties)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "w:p":
                if let paragraph = stack.popLast() { paragraphs.append(paragraph) }
            case "w:pPr":
                inParagraphProperties = false
            case "w:rPr":
                inRunProperties = false
            case "w:t":
                inText = false
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, foundCharacters string: String) {
            if inText, !stack.isEmpty { stack[stack.count - 1].text += string }
        }
    }

    /// styles.xml에서 문서 기본값과 문단 스타일을 모은다
    private final class StylesParser: NSObject, XMLParserDelegate {
        struct Result {
            var defaults = Properties()
            var styles: [String: Style] = [:]
            var defaultStyleID: String?
            /// 문서 기본 글자 크기 (반 포인트)
            var defaultSize: Double?
        }

        private var result = Result()
        private var currentID: String?
        private var currentStyle = Style()
        private var inDefaults = false
        private var inRunDefaults = false
        private var inParagraphProperties = false
        private var inRunProperties = false

        static func parse(_ data: Data) -> Result {
            let delegate = StylesParser()
            let parser = XMLParser(data: data)
            parser.delegate = delegate
            parser.parse()
            return delegate.result
        }

        func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?, attributes: [String: String] = [:]) {
            switch name {
            case "w:pPrDefault":
                inDefaults = true
            case "w:rPrDefault":
                inRunDefaults = true
            case "w:sz" where inRunProperties:
                let size = attributes["w:val"].flatMap(Double.init)
                if inRunDefaults {
                    result.defaultSize = size
                } else if currentID != nil {
                    currentStyle.properties.fontSize = size
                }
            case "w:style" where attributes["w:type"] == "paragraph":
                currentID = attributes["w:styleId"]
                currentStyle = Style()
                if attributes["w:default"] == "1" || attributes["w:default"] == "true" {
                    result.defaultStyleID = attributes["w:styleId"]
                }
            case "w:basedOn" where currentID != nil:
                currentStyle.basedOn = attributes["w:val"]
            case "w:rFonts" where currentID != nil && inRunProperties:
                currentStyle.properties.fontName = attributes["w:eastAsia"] ?? attributes["w:ascii"]
            case "w:pPr":
                inParagraphProperties = true
            case "w:rPr":
                inRunProperties = true
            case "w:spacing", "w:ind", "w:jc":
                guard inParagraphProperties && !inRunProperties else { return }
                if inDefaults {
                    DocxParagraphs.read(name, attributes, into: &result.defaults)
                } else if currentID != nil {
                    DocxParagraphs.read(name, attributes, into: &currentStyle.properties)
                }
            default:
                break
            }
        }

        func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
            switch name {
            case "w:pPrDefault":
                inDefaults = false
            case "w:rPrDefault":
                inRunDefaults = false
            case "w:style":
                if let currentID { result.styles[currentID] = currentStyle }
                currentID = nil
            case "w:pPr":
                inParagraphProperties = false
            case "w:rPr":
                inRunProperties = false
            default:
                break
            }
        }
    }
}
#endif
