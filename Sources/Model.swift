import AppKit

let accentInk = ink("644C96")
func ink(_ hex: String, _ alpha: CGFloat = 1) -> NSColor {
    let v = Int(hex, radix: 16) ?? 0
    return NSColor(
        srgbRed: CGFloat((v >> 16) & 255) / 255, green: CGFloat((v >> 8) & 255) / 255, blue: CGFloat(v & 255) / 255,
        alpha: alpha)
}
extension NSColor {
    var hex: String {
        let c = usingColorSpace(.sRGB) ?? .black
        return String(
            format: "%02X%02X%02X", Int(round(c.redComponent * 255)), Int(round(c.greenComponent * 255)),
            Int(round(c.blueComponent * 255)))
    }
}
let styleKey = NSAttributedString.Key("MuX.TextStyle")
let fonts = [
    "Latin Modern Roman", "Latin Modern Sans", "TeX Gyre Heros", "TeX Gyre Adventor", "TeX Gyre Pagella",
    "TeX Gyre Bonum",
    "TeX Gyre Termes", "TeX Gyre Cursor", "Avenir Next", "Georgia", "Helvetica Neue", "Times New Roman", "Menlo",
    "Intel One Mono", "Fira Code", "Noto Sans KR", "서울알림", "Arial", "Ioskeley Mono Term Nerd Font Mono",
    "Liberation Serif",
]
let koreanFonts: [(id: Int, name: String)] = [
    (13, "나눔명조"), (14, "나눔고딕"), (8, "Apple SD 산돌고딕"), (9, "Apple 명조"),
    (0, "은 바탕"), (1, "은 돋움"), (2, "은 그래픽"), (3, "은 디나루"), (4, "은 궁서"), (5, "은 필기"),
    (15, "나눔손글씨 붓"), (16, "나눔손글씨 펜"),
    (17, "Noto Sans KR"), (18, "서울알림"), (19, "Noto Serif CJK KR"),
    (20, "Noto Sans CJK KR"), (21, "Noto Sans Mono CJK KR"),
]
let hangul = ["Batang", "Dotum", "Graphic", "Dinaru", "Gungseo", "Pilgi", "Batang", "Dotum"]
let latin = [
    "lmroman10", "lmsans10", "texgyreheros", "texgyreadventor", "texgyrepagella", "texgyrebonum", "texgyretermes",
    "texgyrecursor",
]
let aligns = ["왼쪽 정렬", "가운데 정렬", "오른쪽 정렬", "양쪽 정렬"]

struct Style: Hashable, Codable {
    var face = 0
    var faceBeforeCode: Int?
    var isCode: Bool { !autoFace && face == 7 }
    mutating func setCode(_ enabled: Bool) {
        if enabled && !isCode {
            let previous = autoFace ? -face - 1 : face
            fixFace(7)
            faceBeforeCode = previous
        } else if !enabled && isCode {
            if let previous = faceBeforeCode, fonts.indices.contains(previous) {
                fixFace(previous)
            } else {
                inheritFace = true
                if let previous = faceBeforeCode, (-fonts.count ... -1).contains(previous) {
                    face = -previous - 1
                }
            }
            faceBeforeCode = nil
        }
    }
    var koreanFace: Int?
    var size = 12
    var bold = false
    var italic = false
    var under = false
    var strike = false
    var color = "22262D"
    var bg = ""
    var align = 0
    var list: String?
    // nil preserves the explicit formatting stored by earlier MuX releases.
    var inheritFace: Bool?
    var inheritSize: Bool?
    var inheritColor: Bool?
    var relativeSize: String?
    var captionAlignment: Bool?
    var inlineMath: Bool?
    var frames: [InlineFrame]?
    var frameEdit: FrameEdit?
    static let body = Style(inheritFace: true, inheritSize: true, inheritColor: true)
    static let relative = [
        "tiny", "scriptsize", "footnotesize", "small", "normalsize", "large", "Large", "LARGE", "huge", "Huge",
    ]
    var autoFace: Bool { inheritFace == true }
    var autoSize: Bool { inheritSize == true }
    var autoColor: Bool { inheritColor == true }
    mutating func fixSize(_ value: Int) {
        size = value
        inheritSize = nil
        relativeSize = nil
    }
    mutating func fixFace(_ value: Int) {
        faceBeforeCode = nil
        face = value
        inheritFace = nil
    }
    mutating func fixColor(_ value: String) {
        color = value
        inheritColor = nil
    }
    var attrs: [NSAttributedString.Key: Any] {
        var a: [NSAttributedString.Key: Any] = [
            .font: Typeface.preview(self, size: CGFloat(size)), .foregroundColor: ink(color),
            styleKey: try! JSONEncoder().encode(self),
        ]
        if !bg.isEmpty { a[.backgroundColor] = ink(bg) }
        if under { a[.underlineStyle] = 1 }
        if strike { a[.strikethroughStyle] = 1 }
        return a
    }
    static func read(_ value: Any?) -> Style {
        guard let data = value as? Data, let s = try? JSONDecoder().decode(Style.self, from: data) else {
            return Style()
        }
        return s
    }
    var valid: Bool {
        (frameEdit?.valid ?? true) && (frames.map { $0.count <= 32 && $0.allSatisfy(\.valid) } ?? true)
            && (relativeSize == nil || Style.relative.contains(relativeSize!))
            && (list == nil || list == "itemize" || list == "enumerate") && fonts.indices.contains(face)
            && (koreanFace == nil || koreanFonts.contains { $0.id == koreanFace })
            && (6...96).contains(size) && aligns.indices.contains(align)
            && color.range(of: "^[A-Fa-f0-9]{6}$", options: .regularExpression) != nil
            && (bg.isEmpty || bg.range(of: "^[A-Fa-f0-9]{6}$", options: .regularExpression) != nil)
    }
}
struct Run: Codable, Equatable {
    var text: String
    var style: Style
    var block: Block?
    init(_ text: String, _ style: Style = Style()) {
        self.text = text
        self.style = style
    }
}
struct Resource: Codable, Equatable {
    var name: String
    var desc: String
    var cls: Bool
    var custom = false
    var file: String { name + (cls ? ".cls" : ".sty") }
    var valid: Bool { name.range(of: "^[A-Za-z0-9][A-Za-z0-9_+-]{0,90}$", options: .regularExpression) != nil }
}
let builtins: [Resource] = [
    .init(name: "article", desc: "짧은 논문과 일반 문서에 적합한 단일 단 구성입니다. 기본 글자 크기는 10pt입니다.", cls: true),
    .init(name: "exam", desc: "문항, 소문항, 배점과 채점표를 지원하는 시험지 양식입니다.", cls: true),
    .init(name: "report", desc: "장과 절이 있는 보고서용입니다. 장마다 새 페이지를 시작할 수 있습니다.", cls: true),
    .init(name: "book", desc: "책과 학위논문용입니다. 기본 양면 인쇄를 위해 안팎 여백이 서로 다릅니다.", cls: true),
    .init(name: "amsart", desc: "미국수학회 논문 스타일입니다. 좁은 본문 폭과 수학 문서용 머리말을 사용합니다.", cls: true),
    .init(name: "scrartcl", desc: "KOMA-Script의 논문 양식입니다. 용지 비율에 맞춰 본문 영역을 설정합니다.", cls: true),
    .init(name: "IEEEtran", desc: "IEEE 학술 논문용 양식입니다. 기본 두 단에 맞춰 긴 수식의 폭을 확인하세요.", cls: true),
    .init(name: "caption", desc: "표·그림 캡션의 글꼴과 정렬 설정", cls: false),
    .init(name: "setspace", desc: "본문 줄간격 설정", cls: false),
    .init(name: "geometry", desc: "용지와 여백 설정 · 기본 여백 26mm", cls: false),
    .init(name: "amssymb", desc: "수학 기호와 칠판체 문자 추가", cls: false),
    .init(name: "mathtools", desc: "확장 수식, 정렬, 괄호 도구", cls: false),
    .init(name: "bm", desc: "수학 기호를 굵게 표시하는 \\bm", cls: false),
    .init(name: "parskip", desc: "문단 사이의 세로 간격 추가", cls: false),
    .init(name: "newtxmath", desc: "Times 계열 수식 글꼴", cls: false),
]
struct Settings: Codable, Equatable {
    var profile: ClassProfile?
    var imported: TeXArchive?
    var bibliography: Bibliography?
    var cls = "article"
    var packages = ["geometry", "amssymb"]
    var options = [
        "article.cls": "a4paper,11pt", "report.cls": "a4paper,11pt", "book.cls": "a4paper,11pt",
        "geometry.sty": "margin=26mm", "exam.cls": "11pt,letterpaper,addpoints",
    ]
    var files: [String] { [cls + ".cls"] + packages.map { $0 + ".sty" } }
}
struct MuXDocument: Codable, Equatable {
    var settings = Settings()
    var runs = [Run]()
    var string: String { runs.map(\.text).joined() }
    var attributed: NSAttributedString {
        let result = NSMutableAttributedString()
        for r in runs {
            result.append(r.block?.string ?? NSAttributedString(string: r.text, attributes: r.style.attrs))
        }
        return result
    }
    static func capture(_ a: NSAttributedString, _ settings: Settings) -> MuXDocument {
        var f = MuXDocument(settings: settings)
        let text = a.string as NSString
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { val, range, _ in
            let style = Style.read(val[styleKey])
            let part = text.substring(with: range)
            if let b = val[objectKey] as? BlockBox, part == marker {
                f.runs.append(Run(block: b.value))
            } else if f.runs.last?.block == nil && f.runs.last?.style == style {
                f.runs[f.runs.count - 1].text += part
            } else {
                f.runs.append(Run(part, style))
            }
        }
        return f
    }
    static let sample = MuXDocument(runs: [
        Run(
            "MuX     /     Manage your TeX\n",
            Style(face: 1, size: 10, bold: true, color: "675099")),
        Run("\n", Style(size: 8)),
        Run("파동의 언어\n", Style(size: 30, bold: true, color: "30253E")),
        Run("The language of waves\n", Style(face: 4, size: 17, italic: true, color: "776E87")),
        Run("\n"),
        Run("01   주기와 진동\n", Style(face: 1, size: 15, bold: true, color: "634891")),
        Run("잔잔한 물 위에 돌을 던지면 작은 파동이 퍼져 나간다. 하나의 파동을 수식으로 나타내면 "),
        Run("$y = A \\sin(kx - \\omega t)$", Style(size: 13, color: "533D7A")),
        Run(" 이다. 여기서 "),
        Run("진폭", Style(bold: true, bg: "FAE6A9")),
        Run(" $A$는 평형 위치에서 가장 멀리 벗어난 거리다.\n\n"),
        Run("02   파동의 중첩\n", Style(face: 1, size: 15, bold: true, color: "634891")),
        Run("복잡해 보이는 진동도 서로 다른 주파수를 가진 단순한 파동의 합으로 나타낼 수 있다. 푸리에 급수는 이 관계를 다음과 같이 표현한다.\n"),
        Run(
            "$$f(x)=\\frac{a_0}{2}+\\sum_{n=1}^{\\infty}\\left(a_n\\cos nx+b_n\\sin nx\\right)$$",
            Style(size: 14, color: "483461")),
        Run("\n"),
        Run("같은 음높이의 피아노와 바이올린이 다르게 들리는 이유도 각 파동의 세기와 분포가 다르기 때문이다.\n\n"),
        Run("직접 편집해 보세요\n", Style(face: 1, size: 11, bold: true, color: "634891")),
        Run(
            "글자를 드래그해 서식을 바꾸거나 수식을 두 번 클릭해 보세요.\n새 문서는 Command + N으로 시작합니다.",
            Style(face: 1, size: 10, color: "71677C")),
    ])
}
struct Token: Equatable {
    var text: String
    var start: Int
    var length: Int
    var style: Style
    var math = 0
    var block: Block?
    var latex: Syntax?
    var end: Int { start + length }
    var space: Bool { text == " " || text == "\t" }
    var newline: Bool { text == "\n" || text == "\r\n" }
    var korean: Bool { (text.unicodeScalars.first?.value ?? 0) >= 0x2e80 }
    var expression: String { String(text.dropFirst(math).dropLast(math)) }
}

extension MuXDocument {
    func tokens(editing: Int? = nil, custom: Declarations = Declarations(), splitBoxes: Bool = true) -> [Token] {
        let full = string as NSString
        var ranges = [Int: (Int, Int)]()
        var definitions = custom
        if settings.cls == "exam" && !definitions.exam { definitions.enableExam() }
        let commands = Syntax.scan(
            full, definitions, splitEnvironments: true, splitBoxes: splitBoxes)
        // Escaped dollars stay literal. A display pair takes precedence over an inline pair.
        var i = 0
        func dollar(_ k: Int) -> Bool {
            guard k < full.length && full.character(at: k) == 36 else { return false }
            var p = k
            while p > 0 && full.character(at: p - 1) == 92 { p -= 1 }
            return (k - p) % 2 == 0
        }
        let hasMath = full.range(of: "$").location != NSNotFound
        var listing = false
        while i < full.length && (hasMath || !commands.isEmpty) {
            if let (len, syntax) = commands[i] {
                if syntax.literalListing { listing = syntax.edge == .start }
                if i != editing { ranges[i] = (len, 0) }
                i += len
                continue
            }
            if listing || !dollar(i) {
                i += 1
                continue
            }
            let n = dollar(i + 1) ? 2 : 1
            var j = i + n
            while j < full.length {
                if full.character(at: j) == 0xfffc || n == 1 && full.character(at: j) == 10 { break }
                if dollar(j) {
                    if n == 1 || dollar(j + 1) { break }
                }
                j += 1
            }
            if j > i + n && dollar(j) && (n == 1 || dollar(j + 1)) {
                if i != editing { ranges[i] = (j + n - i, n) }
                i = j + n
            } else {
                i += n
            }
        }
        var result = [Token]()
        var pos = 0
        var skip = 0
        for run in runs {
            for ch in run.text {
                let s = String(ch)
                let count = s.utf16.count
                defer { pos += count }
                if pos < skip { continue }
                if let (len, n) = ranges[pos] {
                    result.append(
                        Token(
                            text: full.substring(with: NSRange(location: pos, length: len)), start: pos,
                            length: len, style: run.style, math: n, latex: commands[pos]?.1))
                    skip = pos + len
                } else {
                    result.append(Token(text: s, start: pos, length: count, style: run.style, block: run.block))
                }
            }
        }
        let endsInDirective = result.last(where: { !$0.space })?.latex?.flow == true
        if result.isEmpty || result.last?.newline == true || endsInDirective {
            var last = result.last?.style ?? Style()
            last.list = nil
            result.append(Token(text: "", start: pos, length: 0, style: last))
        }
        return result
    }
}
