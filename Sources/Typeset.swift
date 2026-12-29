import Foundation

extension Token {
    // Simple Korean text spans can use the same XeTeX font as adjacent body text.
    // Nested macros and mixed scripts still go through the full ko.TeX setup.
    var simpleHangul: String? {
        guard let name = latex?.name, ["textbf", "textit", "emph"].contains(name),
            text.hasPrefix("\\\(name){"), text.hasSuffix("}")
        else { return nil }
        let inner = text.dropFirst(name.count + 2).dropLast()
        guard !inner.isEmpty,
            inner.unicodeScalars.allSatisfy({ $0.value == 32 || (0xAC00...0xD7A3).contains($0.value) })
        else { return nil }
        return String(inner)
    }
}
extension TeX {
    var assets: [Photo] { tokens.flatMap { $0.block?.photos ?? [] }.filter { $0.grid == nil } }
    var needsRefs: Bool {
        settings.cls == "exam" || settings.cls == "acmart" || settings.packages.contains("lastpage")
            || tokens.contains { ["bibitem", "tableofcontents"].contains($0.latex?.name ?? "") }
            || tokens.contains { $0.latex?.listItem == true && $0.latex?.name != "item" }
            || tokens.contains { t in
                t.isSource && ["\\ref{", "\\eqref{", "\\pageref{"].contains(where: t.text.contains)
            }
    }
    func writeAssets(to folder: URL, source: String? = nil) throws {
        if let profile = settings.profile { try ProjectFiles.write(profile.resources, to: folder) }
        var fontSource = try source ?? self.source()
        if settings.cls == "curve" {
            var files = [String:Data]()
            for (i, end) in nativeRanges where tokens[i].latex?.environment == "rubric" {
                let content = try nativeText(i,end)
                files["mux-rubric-\(i).tex"] = Data(content.utf8)
                if content.contains("MuXFonts/") { fontSource += "\n" + content }
            }
            try ProjectFiles.write(files, to: folder)
        }
        try AppFonts.write(settings.classProfile, source: fontSource, to: folder)
        if settings.cls == "curve", let images = settings.imported?.headerImages {
            guard images.count <= 1, images.keys.allSatisfy({
                ["jpg","jpeg","png"].contains(($0 as NSString).pathExtension.lowercased())
            }) else { throw Problem("이력서 사진 파일을 확인하세요.") }
            try ProjectFiles.write(images, to: folder)
        }
        if settings.cls == "acmart", !MacTeX.installed("libertinusmath-regular.otf"),
            let path = MacTeX.lookup("LibertinusMath-Regular.otf"), path.hasPrefix("/")
        {
            // Some acmart releases request a lower-case name that kpathsea
            // does not match in the TeX Live file index.
            try ProjectFiles.write(["libertinusmath-regular.otf":Data(contentsOf: URL(fileURLWithPath:path))], to: folder)
        }
        if usesBib, let bib = settings.bibliography {
            let dest = folder.appendingPathComponent(curveDatabase ?? (bibliographyBase + ".bib"))
            let data = Data(bib.source.utf8)
            if fm.fileExists(atPath: dest.path) {
                guard try Data(contentsOf: dest) == data else {
                    throw Problem("같은 이름의 다른 .bib 파일이 있습니다. 다른 폴더를 선택하세요.")
                }
            } else {
                try data.write(to: dest, options: .withoutOverwriting)
            }
        }
        for p in assets {
            let url = folder.appendingPathComponent(p.file)
            if fm.fileExists(atPath: url.path) {
                if try Data(contentsOf: url) == p.png { continue }
                throw Problem("같은 이름의 다른 그림 파일이 있습니다. 다른 폴더를 선택하세요.")
            }
            try p.png.write(to: url, options: .withoutOverwriting)
        }
    }
    var usesSubcaption: Bool {
        tokens.contains { $0.block?.grouped == true }
            && !settings.packages.contains(where: { ["subfig", "subfigure"].contains($0) })
    }
    var extraPackages: String {
        let classKorean = tokens.contains { t in
            if t.style.koreanFace == nil && t.korean { return true }
            return (t.block?.grids ?? []).contains { grid in
                if grid.values.contains(where: {
                    $0.contains(where: { $0.unicodeScalars.contains { $0.value >= 0x2e80 } })
                }) {
                    return true
                }
                return grid.decorations?.values.contains(where: {
                    $0.style.koreanFace == nil || $0.runs?.contains(where: { $0.style.koreanFace == nil }) == true
                }) == true
            }
        }
        let objects = tokens.contains { $0.block != nil || $0.latex != nil }
        let captionsKorean = tokens.contains { token in
            guard let b = token.block else { return false }
            return ([b.caption] + b.photos.map(\.caption)).contains {
                $0.unicodeScalars.contains { $0.value >= 0x2e80 }
            }
        }
        let needsKorean =
            captionsKorean || classKorean
            || settings.classProfile.source.unicodeScalars.contains { $0.value >= 0x2e80 }
            || tokens.contains { $0.isSource && $0.text.unicodeScalars.contains { $0.value >= 0x2e80 } }
            || (usesBib
                && settings.bibliography?.source.unicodeScalars.contains(where: { $0.value >= 0x2e80 }) == true)
        var s = ""
        if objects {
            if usesSubcaption {
                s += "\\usepackage{subcaption}\n"
            } else if !settings.packages.contains("caption") && !settings.packages.contains("subcaption") {
                if tokens.contains(where: { $0.block?.captionAlign(-1) != nil }) {
                    s += "\\usepackage{caption}\n"
                } else {
                    s += "\\ifdefined\\captionof\\else\\usepackage{capt-of}\\fi\n"
                }
            }
            s += #"""
                \usepackage{graphicx,array,multirow,url,colortbl}
                \newcounter{MuXAnchor}
                \def\MuXGridRules#1{}
                \long\def\MuXSubtext#1{#1}
                \newsavebox{\MuXPhoto}
                """# + "\n"
        }
        if tokens.contains(where: { $0.latex?.name == "href" }) {
            s += "\\providecommand{\\href}[2]{#2}\n"
        }
        if needsKorean {
            if !settings.packages.contains("kotex") && !settings.packages.contains("xetexko") {
                s += "\\makeatletter\\@ifpackageloaded{xetexko}{}{\\usepackage{kotex}}\\makeatother\n"
            }
            if !settings.hasHangulFont {
                for family in ["main","sans"] {
                    s += "\\set\(family)hangulfont{Nanum Myeongjo}[\(AppFonts.nanum.fontOptions)]\n"
                }
            }
        }
        if tokens.contains(where: { $0.block?.inText == true && $0.block?.grid == nil }) {
            s += "\\usepackage{trimclip}\n"
        }
        if tokens.contains(where: { ["theorem", "lemma", "proof", "definition"].contains($0.latex?.name ?? "") }) {
            s += "\\usepackage{amsthm}\n"
            for n in ["theorem", "lemma", "definition"] {
                s += "\\ifcsname \(n)\\endcsname\\else\\newtheorem{\(n)}{\(n.capitalized)}\\fi\n"
            }
        }
        return s
    }
    var marks: String {
        if !mapping { return "\\def\\MuXRow#1#2{}\\def\\MuXImage#1#2#3{#3}\n" }
        return #"""
            \protected\def\MuXCap#1#2{\pdfsavepos\write\MuXStream{C #1 #2 \number\MuXPage\space\number\pdflastypos}}
            \def\MuXRow#1#2{\pdfsavepos\write\MuXStream{R #1 #2 \number\MuXPage\space\number\pdflastypos}}
            \def\MuXImage#1#2#3{\leavevmode\sbox{\MuXPhoto}{#3}\pdfsavepos\edef\MuXTemp{\noexpand\write\MuXStream{I #1 #2 \noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number\wd\MuXPhoto\space\number\ht\MuXPhoto\space\number\dp\MuXPhoto}}\MuXTemp\usebox{\MuXPhoto}}
            """# + "\n"
    }
    func plain(_ s: String) -> String {
        s.map { c -> String in
            if "\\{}%#$&^_~".contains(c) { return "\\char\(c.unicodeScalars.first!.value)\\relax " }
            return c.isNewline ? " " : String(c)
        }.joined()
    }
    func ratio(_ x: Double) -> String { String(format: "%.6f", locale: Locale(identifier: "en_US_POSIX"), x) }
    func gridSource(_ g: Grid, _ idx: Int, _ font: FontLookup, rows: Range<Int>? = nil, member: Int? = nil)
        -> String
    {
        let range = rows ?? g.values.indices
        let base = member.map { ($0 + 1) * 1000 } ?? 0
        let n = g.widths.count
        var body =
            #"\setlength{\tabcolsep}{4pt}\setlength{\arrayrulewidth}{.45pt}\renewcommand{\arraystretch}{1.65}"#
        func spec(_ column: Int, _ end: Int, left: Bool, right: Bool) -> String {
            let fraction = ratio(g.edge(end + 1) - g.edge(column))
            let rules = (left ? 1 : 0) + (right ? 1 : 0)
            return (left ? "|" : "")
                + ">{\\raggedright\\arraybackslash}p{\\dimexpr \(fraction)\\linewidth-2\\tabcolsep-\(rules)\\arrayrulewidth\\relax}"
                + (right ? "|" : "")
        }
        func lines(_ row: Int) -> String {
            let active = (0..<n).filter { g.horizontal(row, $0) }
            if active.count == n { return "\\hline" }
            return active.map { "\\cline{\($0+1)-\($0+1)}" }.joined()
        }
        body += "\\begin{tabular}{" + (0..<n).map { spec($0, $0, left: $0 == 0, right: true) }.joined() + "}\n"
        body +=
            "\\noalign{\\MuXRow{\(idx)}{\(base+range.lowerBound)}}" + (range.lowerBound == 0 ? lines(0) : "")
            + "\n"
        for r in range {
            var cells = [String]()
            var c = 0
            while c < n {
                let region = g.region(r, c)
                let cols = region.right - region.c + 1
                let rows = region.bottom - region.r + 1
                let d = g.decoration(region.r, region.c)
                var value = d.fill.isEmpty ? "" : "\\cellcolor[HTML]{\(d.fill)}"
                let parts = g.pieces(region)
                let size = parts.map { $0.style.size }.max() ?? 10
                let lines = max(1, g.contents(region).filter { $0.isNewline }.count + 1)
                let lead = Double(size) * 1.35
                let align = ["\\raggedright", "\\centering", "\\raggedleft", ""][d.style.align]
                let text = styledText(parts, font: font)
                let strut =
                    "\\vrule height\(ratio(Double(size)*0.96))pt depth\(ratio(Double(size)*0.32))pt width0pt "
                let content = "\(align)\\arraybackslash\\baselineskip=\(ratio(lead))pt\\relax \(strut)\(text)"
                if rows == 1 {
                    value += content
                } else {
                    let tall = max(12, Double(lines) * lead / Double(rows))
                    value += "\\rule{0pt}{\(ratio(tall))pt}"
                    if r == region.bottom { value += "\\multirow{-\(rows)}{=}{\(content)}" }
                }
                if cols > 1 || g.hiddenRules != nil {
                    let format = spec(
                        c, region.right, left: c == 0 && g.vertical(r, 0), right: g.vertical(r, region.right + 1))
                    value = "\\multicolumn{\(cols)}{\(format)}{\(value)}"
                }
                cells.append(value)
                c += cols
            }
            body += cells.joined(separator: " & ") + "\\\\\n"
            body += lines(r + 1)
            body += "\\noalign{\\MuXRow{\(idx)}{\(base+r+1)}}\n"
        }
        body += "\\end{tabular}"
        if !mapping, let hidden = g.hiddenRules, !hidden.isEmpty {
            let codes = hidden.sorted().joined(separator: ",")
            body += "\\MuXGridRules{\(Data(codes.utf8).base64EncodedString())}"
        }
        return body
    }
    func blockSource(_ b: Block, _ idx: Int, _ font: FontLookup, asFloat: Bool = false) throws -> String {
        func validate(_ style: Style) throws {
            for frame in style.frames ?? [] {
                guard frame.valid else { throw Problem("상자 옵션을 확인하세요.") }
                try validateSource(frame.prefix)
            }
        }
        for i in -1..<b.photos.count { for run in b.captionPieces(i) { try validate(run.style) } }
        for grid in b.grids {
            for value in grid.decorations?.values ?? [:].values {
                try validate(value.style)
                for run in value.runs ?? [] { try validate(run.style) }
            }
        }
        guard b.valid else { throw Problem("표 또는 그림 데이터가 올바르지 않습니다.") }
        let width = b.position.map { ratio($0.width) + "bp" } ?? "\\linewidth"
        var out = "\\begin{minipage}{\(width)}\\centering\\normalfont\\small\n"
        func captionText(_ sub: Int) -> String {
            let marker = mapping ? "\\MuXCap{\(idx)}{\(sub)}" : ""
            var text = ""
            var frames = FrameWriter()
            for run in b.captionPieces(sub) {
                text += frames.transition(run.style.frames)
                let s = run.style
                var content = ""
                var lastFace = ""
                for ch in run.text {
                    if ch.isNewline {
                        content += "\\strut\\newline{}"
                        continue
                    }
                    let token = Token(text: String(ch), start: 0, length: 1, style: s)
                    if s.familyCode != -1 {
                        let face = font(token)
                        if face != lastFace {
                            if !lastFace.isEmpty { content += "\\endgroup " }
                            content += "\\begingroup " + face + " "
                            lastFace = face
                        }
                    }
                    if token.korean { content += "\\allowbreak{}" }
                    var value = token.space ? "\\allowbreak{}\\kern.32em " : plain(token.text)
                    if s.under { value = "\\underline{\(value)}" }
                    if s.strike { value = "\\MuXStroke{\(value)}" }
                    if !s.bg.isEmpty {
                        value = "\\colorbox[HTML]{\(s.bg)}{\\vrule height.87em depth.23em width0pt \(value)}"
                    }
                    content += value
                }
                if !lastFace.isEmpty { content += "\\endgroup " }
                if s.familyCode == -1 {
                    if s.bold { content = "\\textbf{\(content)}" }
                    if s.italic { content = "\\textit{\(content)}" }
                }
                if !s.autoColor { content = "\\textcolor[HTML]{\(s.color)}{\(content)}" }
                if !s.autoSize {
                    content = "{\\fontsize{\(s.size)}{\(ratio(Double(s.size)*1.3))}\\selectfont{\(content)}}"
                } else if let size = s.relativeSize {
                    content = "{\\\(size) \(content)}"
                }
                text += s.scopedText(content)
            }
            return marker + text + frames.transition(nil) + marker
        }
        let type = b.grid == nil ? "figure" : "table"
        if b.inText {
            return try flowingObject(b, idx, font, captionText)
        }
        if let g = b.grid {
            out += gridSource(g, idx, font)
        } else {
            if asFloat && b.grouped && usesSubcaption {
                out += "\\captionsetup{type=figure}%\n"
            }
            for (k, p) in b.photos.enumerated() {
                if k > 0 { out += "\\hfill%\n" }
                let sub = asFloat && b.grouped && usesSubcaption
                let kind = sub ? "subfigure" : "minipage"
                let fraction = b.position != nil && b.photos.count == 1 ? 1 : p.width
                out += "\\begin{\(kind)}[\(p.subfigureAlignment ?? "t")]{\(ratio(fraction))\\linewidth}\\centering\\vspace{0pt}%\n"
                let scale = p.innerImageWidth.map(ratio) ?? ""
                let content =
                    p.grid.map { gridSource($0, idx, font, member: k) }
                    ?? "\\includegraphics[width=\(scale)\\linewidth,height=.62\\textheight,keepaspectratio]{\(p.file)}"
                out += "\\MuXImage{\(idx)}{\(k)}{\(content)}%\n"
                if sub {
                    if let a = b.captionAlign(k) {
                        out +=
                            "\\captionsetup{justification=\(PageFormat.capAlignments[a+1]),singlelinecheck=false}"
                    }
                    out += "\\caption[]{\(captionText(k))}"
                } else if b.grouped || !p.caption.isEmpty {
                    let align = ["\\raggedright", "\\centering", "\\raggedleft", ""][b.captionAlign(k) ?? 1]
                    out +=
                        "\\par\\smallskip\\footnotesize\(align)\\leavevmode "
                        + (b.grouped ? "(\(UnicodeScalar(97+k)!)) " : "")
                        + "\\MuXSubtext{\(captionText(k))}"
                    if p.label != nil { out += "\\refstepcounter{MuXAnchor}" }
                }
                if let label = p.label { out += "\\label{\(label)}" }
                for label in p.aliases ?? [] { out += "\\label{\(label)}" }
                out += "\\end{\(kind)}"
            }
        }
        if !b.caption.isEmpty {
            if let align = b.captionAlign(-1) {
                out += "\\captionsetup{justification=\(PageFormat.capAlignments[align+1]),singlelinecheck=false}"
            }
            let command = asFloat && b.grid == nil ? "\\caption" : "\\captionof{\(type)}"
            out += "\\par\(command)[]{\(captionText(-1))}"
        } else if !b.label.isEmpty {
            out += "\\refstepcounter{\(type)}"
        }
        if !b.label.isEmpty { out += "\\label{\(b.label)}" }
        for label in b.aliases ?? [] { out += "\\label{\(label)}" }
        return out + "\\end{minipage}"
    }
    func codeSource(_ s: Syntax, _ text: String) throws -> String {
        try validateSource(text)
        var code = text
        if s.math { code = "$\\displaystyle " + code + "$" }
        if ["table", "figure"].contains(s.name) {
            let pattern = #"^\\begin\{[a-zA-Z]+\*?\}(\[[^\]]*\])?|\\end\{[a-zA-Z]+\*?\}$"#
            code =
                "\\expandafter\\def\\csname @captype\\endcsname{\(s.name)}"
                + text.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        if s.name == "label" { code = "\\refstepcounter{MuXAnchor}" + code }
        if s.display {
            return "\\begin{minipage}{\\linewidth}\\normalfont\\raggedright " + code + "\\end{minipage}"
        }
        return code
    }
    func validateSource(_ text: String) throws {
        if text.range(of: #"\\begin\s*\{filecontents\*?\}"#, options:.regularExpression) != nil {
            throw Problem("본문에서 파일 생성 환경은 사용할 수 없습니다.")
        }
        if text.contains("\\MuXDiagram") || text.contains("\\MuXPGFBox") ||
            text.contains("\\MuXNodeBox") || text.contains("\\MuXPathMark") {
            throw Problem("편집기 내부의 위치 명령은 본문에 사용할 수 없습니다.")
        }
        if text.hasPrefix("\\includegraphics") {
            throw Problem("그림을 불러오지 못했습니다. 문서를 저장한 뒤 그림 파일의 상대 경로와 너비 옵션을 확인하세요. 왼쪽 명령을 두 번 클릭해 수정할 수 있습니다.")
        }
        if text.contains("^^")
            || text.range(
                of:
                    #"\\(?:input|endinput|include|includegraphics|openin|closein|openout|closeout|write|read|readline|special|catcode|csname|endcsname|immediate|directlua|shipout|usepackage|RequirePackage|documentclass|enddocument|loop|def|gdef|edef|xdef|let|futurelet|scantokens|everyjob|newcommand|renewcommand|providecommand|newenvironment|newread|newwrite|batchmode|scrollmode|nonstopmode|errorstopmode|endgroup|begingroup|aftergroup|afterassignment|expandafter|noexpand|global|externaldocument|InputIfFileExists|IfFileExists|verbatiminput|lstinputlisting|writeout|MuXStream|MuXBoundary|MuXFrameStyle|MuXBeginSplit|MuXFinishSplit|MuXOutputPiece|MuXFlowPicture|MuXObject|MuXBoxMark|MuXMinHeight|MuXHeading|MuXDefine|MuXSelect|MuXSpan|MuXTraceRow|MuXFlow|MuXMaybe|MuXLiteral|MuXMathCmd|MuXRow|MuXImage|MuXCap)(?![A-Za-z])|\\(?:begin|end)\s*\{document\}"#,
                options: .regularExpression) != nil
        {
            throw Problem("본문에서 실행할 수 없는 명령입니다. 명령을 두 번 클릭해 수정하거나 삭제하세요.")
        }
    }
}
