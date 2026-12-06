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
            for style in styleChain(paragraphs[index].styleID ?? styles.defaultStyleID, in: styles.styles) {
                properties.merge(style.properties)
            }
            properties.merge(paragraphs[index].properties)

            let styleRange = enclosingRange.length > 0 ? enclosingRange : range
            guard styleRange.length > 0 else { return }
            let fontSize = (result.attribute(.font, at: styleRange.location, effectiveRange: nil) as? NSFont)?.pointSize ?? 11
            let current = (result.attribute(.paragraphStyle, at: styleRange.location, effectiveRange: nil) as? NSParagraphStyle) ?? .default
            guard let style = current.mutableCopy() as? NSMutableParagraphStyle else { return }
            apply(properties, to: style, fontSize: fontSize)
            result.addAttribute(.paragraphStyle, value: style, range: styleRange)
        }
        return result
    }

    /// Word 단위를 TextKit 문단 스타일로 옮긴다
    private static func apply(_ properties: Properties, to style: NSMutableParagraphStyle, fontSize: CGFloat) {
        func points(_ twips: Double?) -> CGFloat? { twips.map { CGFloat($0) / 20 } }
        // 'n글자' 단위(1/100글자)는 글자 크기를 한 글자 폭으로 본다 (한글은 정사각형 글자)
        func chars(_ hundredths: Double?) -> CGFloat? { hundredths.map { CGFloat($0) / 100 * fontSize } }

        // 줄 간격: auto는 '한 줄의 몇 배'(240 = 1배), exact는 고정, atLeast는 최소 높이
        if let line = properties.line, line > 0 {
            switch properties.lineRule ?? "auto" {
            case "exact":
                style.minimumLineHeight = CGFloat(line) / 20
                style.maximumLineHeight = CGFloat(line) / 20
                style.lineHeightMultiple = 0
            case "atLeast":
                style.minimumLineHeight = CGFloat(line) / 20
                style.lineHeightMultiple = 0
            default:
                style.lineHeightMultiple = CGFloat(line) / 240
            }
        }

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
            case "w:t":
                inText = true
            case "w:tab":
                if !inParagraphProperties, !stack.isEmpty { stack[stack.count - 1].text += "\t" }
            case "w:pStyle" where inParagraphProperties && !inRunProperties:
                if !stack.isEmpty { stack[stack.count - 1].styleID = attributes["w:val"] }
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
        }

        private var result = Result()
        private var currentID: String?
        private var currentStyle = Style()
        private var inDefaults = false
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
            case "w:style" where attributes["w:type"] == "paragraph":
                currentID = attributes["w:styleId"]
                currentStyle = Style()
                if attributes["w:default"] == "1" || attributes["w:default"] == "true" {
                    result.defaultStyleID = attributes["w:styleId"]
                }
            case "w:basedOn" where currentID != nil:
                currentStyle.basedOn = attributes["w:val"]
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
