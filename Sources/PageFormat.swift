import Foundation

func pageNumber(_ number: Double) -> String {
    String(format: "%.3f", locale: Locale(identifier: "en_US_POSIX"), number)
        .texReplace(#"0+$"#, "").texReplace(#"\.$"#, "")
}

// Paper and margin values are millimetres. Paragraph lengths are TeX points.
struct PageFormat: Equatable {
    static let papers: [(String, String, Double, Double)] = [
        ("A4", "a4paper", 210, 297), ("A3", "a3paper", 297, 420), ("A5", "a5paper", 148, 210),
        ("B5 (ISO)", "b5paper", 176, 250), ("B5 (JIS)", "b5j", 182, 257),
        ("Letter", "letterpaper", 215.9, 279.4), ("Legal", "legalpaper", 215.9, 355.6),
        ("Executive", "executivepaper", 184.15, 266.7),
    ]
    static let capSizes = ["", "scriptsize", "footnotesize", "small", "normalsize", "large", "Large"]
    static let capSizeNames = ["클래스 기본", "매우 작게", "작게", "조금 작게", "본문 크기", "조금 크게", "크게"]
    static let capFaces = ["", "rm", "sf", "tt"]
    static let capAlignments = ["", "raggedright", "centering", "raggedleft", "justified"]
    static let mmPerPoint = 25.4 / 72.27
    var width = 210.0, height = 297.0
    var landscape = false
    var left = 26.0, right = 26.0, top = 26.0, bottom = 26.0
    var columns = 1, gap = 10 * mmPerPoint
    var spread = 1.0, indent = 0.0, paragraph = 0.0
    var captionSize = "", captionFace = "", captionAlign = ""
    var captionBold = false, captionItalic = false
    var paperWidth: Double { landscape ? height : width }
    var paperHeight: Double { landscape ? width : height }
    var paperIndex: Int? {
        Self.papers.firstIndex { abs($0.2 - width) < 0.005 && abs($0.3 - height) < 0.005 }
    }
    var paperName: String {
        paperIndex.map { Self.papers[$0].0 } ?? "\(pageNumber(width)) × \(pageNumber(height)) mm"
    }
    var columnWidth: Double { (paperWidth - left - right - (columns == 2 ? gap : 0)) / Double(columns) }
    var margins: [Double] { [left, right, top, bottom] }
    var capFont: [String] {
        [captionSize, captionFace, captionBold ? "bf" : "", captionItalic ? "it" : ""].filter { !$0.isEmpty }
    }
    func validate() throws {
        guard (50...1200).contains(width), (50...1200).contains(height), width <= height,
            margins.allSatisfy({ $0.isFinite && $0 >= 0 }), (1...2).contains(columns),
            gap.isFinite && gap >= 0, columnWidth >= 25, paperHeight - top - bottom >= 35
        else {
            throw Problem("용지와 여백을 확인하세요. 한 단의 너비는 25 mm 이상, 본문 높이는 35 mm 이상이어야 합니다.")
        }
        guard (0.8...4).contains(spread), indent.isFinite, indent >= 0, indent * Self.mmPerPoint < columnWidth,
            (0...200).contains(paragraph)
        else {
            throw Problem("줄간격은 0.8~4배, 문단 간격은 0~200 pt로 입력하세요. 첫 줄 들여쓰기는 단 너비보다 작아야 합니다.")
        }
    }
    static func dimension(_ source: String, em: Double, points: Bool = false) -> Double? {
        let v = source.trimmedTeX.lowercased().texReplace(#"\s*(plus|minus)\s*.*$"#, "").replacingOccurrences(
            of: " ", with: "")
        for (unit, factor) in [
            "mm": 1.0, "cm": 10, "in": 25.4, "pt": mmPerPoint, "bp": 25.4 / 72, "pc": 12 * mmPerPoint,
            "em": em * mmPerPoint, "ex": em * 0.43 * mmPerPoint,
        ] where v.hasSuffix(unit) {
            guard let number = Double(v.dropLast(unit.count)), number.isFinite, abs(number) < 1_000_000 else {
                return nil
            }
            return number * (points ? factor / mmPerPoint : factor)
        }
        return v == "0" ? 0 : nil
    }
    mutating func readOptions(_ source: String, caption: Bool = false, em: Double = 11) {
        for opt in LayoutCode.options(source) {
            let (key, value) = LayoutCode.pair(opt)
            if caption {
                if key == "font" || key == "font+" {
                    let names = LayoutCode.options(value)
                    if key == "font" {
                        captionSize = ""
                        captionFace = ""
                        captionBold = false
                        captionItalic = false
                    }
                    for f in names {
                        if Self.capSizes.contains(f) { captionSize = f }
                        if Self.capFaces.contains(f) { captionFace = f }
                        if f == "bf" { captionBold = true }
                        if f == "it" || f == "sl" { captionItalic = true }
                    }
                }
                if key == "justification" {
                    captionAlign = Self.capAlignments.first { $0.lowercased() == value.lowercased() } ?? ""
                }
                continue
            }
            let paper = ["paper", "papername"].contains(key) ? value : key
            if let found = Self.papers.first(where: { $0.1 == paper || $0.1 == paper + "paper" }) {
                width = found.2
                height = found.3
            }
            let parts = LayoutCode.options(value)
            let first = parts.first.flatMap { Self.dimension($0, em: em) }
            let second = parts.count > 1 ? Self.dimension(parts[1], em: em) : first
            switch key {
            case "landscape": landscape = value != "false"
            case "portrait": landscape = value == "false"
            case "twocolumn": columns = value == "false" ? 1 : 2
            case "onecolumn": columns = value == "false" ? 2 : 1
            case "paperwidth": if let first { width = first }
            case "paperheight": if let first { height = first }
            case "papersize":
                if let first, let second {
                    width = first
                    height = second
                }
            case "margin":
                if let first, let second {
                    left = first
                    right = first
                    top = second
                    bottom = second
                }
            case "hmargin":
                if let first, let second {
                    left = first
                    right = second
                }
            case "vmargin":
                if let first, let second {
                    top = first
                    bottom = second
                }
            case "left", "lmargin", "inner": if let first { left = first }
            case "right", "rmargin", "outer": if let first { right = first }
            case "top", "tmargin": if let first { top = first }
            case "bottom", "bmargin": if let first { bottom = first }
            case "columnsep": if let first { gap = first }
            default: break
            }
        }
    }
    init() {}
    init(_ p: Preamble, metrics: PageMetrics? = nil) {
        let classOptions = LayoutCode.options(p.header.options)
        let em = classOptions.compactMap { $0.hasSuffix("pt") ? Double($0.dropLast(2)) : nil }.first ?? 10
        if p.cls == "IEEEtran" { columns = 2 }
        if ["article", "book", "report", "IEEEtran"].contains(p.cls) {
            width = 215.9
            height = 279.4
        }
        readOptions(p.header.options, em: em)
        var options = p.packages.flatMap { line in line.names.map { (line.span.lowerBound, $0, line.options) } }
        options += LayoutCode.scan(p).map { ($0.span.lowerBound, $0.key, $0.value) }
        var explicitSpread = false
        for (_, key, value) in options.sorted(by: { $0.0 < $1.0 }) {
            if LayoutCode.lines.contains(key) || (key == "setspace" && value.contains("spacing")) {
                explicitSpread = true
            }
            switch key {
            case "geometry": readOptions(value, em: em)
            case "caption", "captionsetup": readOptions(value, caption: true)
            case "parindent": if let v = Self.dimension(value, em: em, points: true) { indent = v }
            case "parskip": if let v = Self.dimension(value, em: em, points: true) { paragraph = v }
            case "columnsep": if let v = Self.dimension(value, em: em) { gap = v }
            case "linespread", "setstretch", "baselinestretch": if let f = Double(value), f.isFinite { spread = f }
            case "singlespacing": spread = 1
            case "onehalfspacing": spread = 1.5
            case "doublespacing": spread = 2
            case "setspace":
                if value.contains("doublespacing") { spread = 2 }
                if value.contains("onehalfspacing") { spread = 1.5 }
            default: break
            }
        }
        if width > height {
            swap(&width, &height)
            landscape.toggle()
        }
        if let m = metrics {
            width = min(m.width, m.height)
            height = max(m.width, m.height)
            landscape = m.width > m.height
            columns = m.columns
            if !explicitSpread, let factor = m.leading { spread = factor }
            left = m.left
            right = m.right
            top = m.top
            bottom = m.bottom
            gap = m.gap
            indent = m.indent
            paragraph = m.paragraph
        }
    }
}

// Actual page dimensions are sampled once, after class and package hooks.
// This also handles templates that calculate lengths with TeX expressions.
struct PageMetrics: Equatable {
    var width, height, left, right, top, bottom, gap, indent, paragraph: Double
    var columns: Int
    var leading: Double?
    init?(_ values: [Int]) {
        guard values.count == 10 else { return nil }
        func pt(_ i: Int) -> Double { Double(values[i]) / 65536 }
        func mm(_ i: Int) -> Double { pt(i) * PageFormat.mmPerPoint }
        func clean(_ x: Double) -> Double { (x * 100).rounded() / 100 }
        width = clean(mm(0))
        height = clean(mm(1))
        left = clean(mm(2))
        right = clean(mm(0) - mm(2) - mm(4))
        top = clean(mm(3))
        bottom = clean(mm(1) - mm(3) - mm(5))
        gap = clean(mm(6))
        indent = clean(pt(7))
        paragraph = clean(pt(8))
        columns = values[9]
    }
}
