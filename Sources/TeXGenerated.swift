import Foundation

extension TeXImport {
    // Recover the indexed content of MuX's printable XeLaTeX files, including
    // boxes defined before the body, without typesetting the input file.
    func readGeneratedOutput() throws -> MuXDocument {
        let text = archive.source
        guard let start = text.range(of: "\\begin{document}") else { throw Problem("조판 소스에 본문이 없습니다.") }
        if let a = text.range(of: "% MuX | preamble\n"), a.upperBound <= start.lowerBound,
            let b = text.range(of: "\n% MuX | helpers\n", range: a.upperBound..<start.lowerBound)
        {
            let user = String(text[a.upperBound..<b.lowerBound]).texReplace(
                #"\n\\usepackage\{(?:amsmath,xcolor|amsmath|xcolor)\}% MuX \| auto\n"#, "")
            try preamble(user)
        } else {
            try preamble(
                text[..<start.lowerBound].split(separator: "\n").filter {
                    $0.hasPrefix("\\documentclass") || $0.hasPrefix("\\usepackage")
                        || $0.hasPrefix("\\providecommand")
                }.joined(separator: "\n"))
        }
        var r = TeXReader(String(text[start.upperBound...]))
        var indexed = [Int: (Style, String)]()
        var direct = Set<Int>()
        var flowBlocks = [Int: Block]()
        var style = Style()
        var fontFiles = [String: String]()
        var faces = [String: (Int, Int)]()
        while !r.done {
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let name = r.command()
            switch name {
            case "MuXDefine":
                if let index = Int(r.group() ?? ""), let family = Int(r.group() ?? ""),
                    let variant = Int(r.group() ?? "")
                {
                    faces["\\csname MuXFont\(index)\\endcsname"] = (family, variant)
                }
                _ = r.group()
                _ = r.group()
            case "font":
                let at = r.i
                while !r.done && r.here != "\n" { r.i += 1 }
                let line = r.slice(at).components(separatedBy: "=")
                if line.count > 1 { fontFiles[line[0]] = line[1].lowercased() }
            case "begin", "end":
                if let env = r.group(), ["enumerate", "itemize"].contains(env) {
                    style.list = name == "begin" ? env : nil
                }
            case "raggedright", "MuXEnvAlign": style.align = 0
            case "centering": style.align = 1
            case "raggedleft": style.align = 2
            case "emergencystretch": style.align = 3
            case "MuXEnvSize":
                style.inheritSize = true
                style.relativeSize = nil
            case let value where Style.relative.contains(value):
                style.inheritSize = true
                style.relativeSize = value == "normalsize" ? nil : value
            case "fontsize":
                if let size = Int(r.group() ?? ""), (6...96).contains(size) { style.fixSize(size) }
                _ = r.group()
            case "color":
                let model = r.group(true)
                let value = r.group() ?? ""
                if value == "MuXBodyColor" {
                    style.inheritColor = true
                } else if let c = color(value, model) {
                    style.fixColor(c)
                }
            case "bibliography", "bibliographystyle": bibliography(name, &r)
            case "MuXObject":
                guard let id = Int(r.group() ?? "") else { continue }
                guard let data = Data(base64Encoded: r.group() ?? ""),
                    var block = try? JSONDecoder().decode(Block.self, from: data), block.photos.count <= 6
                else {
                    throw Problem("조판 파일의 개체 정보를 읽을 수 없습니다.")
                }
                for i in block.photos.indices where block.photos[i].grid == nil {
                    let name = block.photos[i].file
                    guard let file = asset(name, extensions: ["png"]) else {
                        throw Problem("그림 파일을 확인하세요 · \(name)")
                    }
                    block.photos[i].png = try Data(contentsOf: file)
                }
                guard block.valid else { throw Problem("올바르지 않은 개체입니다.") }
                flowBlocks[id] = block
                indexed[id] = (style, "")
            case "MuXFrameStyle":
                if let id = Int(r.group() ?? ""), let data = Data(base64Encoded: r.group() ?? ""),
                    let edit = try? JSONDecoder().decode(FrameEdit.self, from: data), edit.valid
                {
                    indexed[id]?.0.frameEdit = edit
                }
            case "MuXBoundary":
                if let id = Int(r.group() ?? ""), let data = Data(base64Encoded: r.group() ?? ""),
                    let value = String(data: data, encoding: .utf8)
                {
                    indexed[id] = (style, value)
                    direct.insert(id)
                }
            case "MuXFlow", "MuXSeparator":
                if let id = Int(r.group() ?? ""), let item = r.group() {
                    let value = name == "MuXFlow" ? item : (item == "n" ? "\n" : item == "t" ? "\t" : " ")
                    indexed[id] = (style, value)
                    direct.insert(id)
                }
            case "FC":
                if let id = Int(r.group() ?? ""), let item = r.group() { indexed[id] = (style, item) }
            default: break
            }
        }
        guard !indexed.isEmpty else { throw Problem("MuX 조판 파일에서 편집할 내용을 찾지 못했습니다.") }
        let rule = "\\vrule height.97em depth.32em width0pt "
        for id in indexed.keys.sorted() {
            guard var (s, v) = indexed[id] else { continue }
            if let block = flowBlocks[id] {
                runs.append(Run(block: block))
                pending = ""
                continue
            }
            if direct.contains(id) {
                append(v, s)
                continue
            }
            if v.isEmpty || v.hasPrefix("\\fontsize") || v.hasPrefix("\\MuXEnvSize\\vrule")
                || (v.hasSuffix("width0pt")
                    && Style.relative.contains(where: { v.hasPrefix("\\" + $0 + "\\vrule") }))
            {
                append("\n", s)
                continue
            }
            if v.hasPrefix("\\begin{minipage}") {
                if v.contains("\\begin{tabular}") || v.contains("\\includegraphics") {
                    let cleaned = v.texReplace(
                        #"\\(?:begin|end)group |\\noalign\{\\MuXRow\{\d+\}\{\d+\}\}|\\allowbreak\{\}|\\csname MuXFont\d+\\endcsname |\\MuXFace[ABCD] |\\vrule height[\d.]+(?:em|pt) depth[\d.]+(?:em|pt) width0pt |\\(?:raggedright|raggedleft|centering)?\\arraybackslash\\baselineskip=[\d.]+pt\\relax |\\color\[HTML\]\{[A-Fa-f0-9]{6}\}"#,
                        ""
                    )
                    .texReplace(#"\\kern\.32em "#, " ").texReplace(#"\\strut\\newline\{\}"#, "\\\\newline ")
                    object(v.contains("\\begin{tabular}") ? "table" : "figure", cleaned, s)
                    pending = ""
                    note("조판 소스의 개체 위치와 세부 서식은 다시 확인해 주세요.")
                } else {
                    v = v.replacingOccurrences(
                        of: "\\begin{minipage}{\\linewidth}\\normalfont\\raggedright ", with: "")
                    if v.hasSuffix("\\end{minipage}") { v.removeLast("\\end{minipage}".count) }
                    append(v, s)
                }
                continue
            }
            if v.hasPrefix(rule) { v.removeFirst(rule.count) }
            if v.hasPrefix("\\colorbox[HTML]") {
                var part = TeXReader(v)
                part.command()
                _ = part.group(true)
                if let color = part.group(), let inner = part.group() {
                    if let hex = self.color(color, "HTML") { s.bg = hex }
                    v = inner.replacingOccurrences(of: "\\vrule height.87em depth.23em width0pt ", with: "")
                }
            }
            if v.hasPrefix("\\MuXStroke{") && v.hasSuffix("}") {
                s.strike = true
                v = String(v.dropFirst("\\MuXStroke{".count).dropLast())
            }
            if v.hasPrefix("\\underline{") && v.hasSuffix("}") {
                s.under = true
                v = String(v.dropFirst(11).dropLast())
            }
            if v.hasPrefix("\\MuXMathCmd{") {
                var arg = TeXReader(v)
                arg.command()
                if let code = arg.group() {
                    append(code, s)
                    continue
                }
            }
            if v.hasPrefix("\\refstepcounter{MuXAnchor}\\label{") {
                v = String(v.dropFirst("\\refstepcounter{MuXAnchor}".count))
            }
            if v.hasPrefix("\\MuXMaybe{") || v.hasPrefix("\\MuXLiteral{") {
                var arg = TeXReader(v)
                let cmd = arg.command()
                if cmd == "MuXMaybe" {
                    _ = arg.group()
                    _ = arg.group()
                    if let code = arg.group() {
                        v = code
                        let head = "\\begin{minipage}{\\linewidth}\\normalfont\\raggedright "
                        if v.hasPrefix(head) && v.hasSuffix("\\end{minipage}") {
                            v = String(v.dropFirst(head.count).dropLast("\\end{minipage}".count))
                        }
                    }
                } else if let encoded = arg.group(), let data = Data(base64Encoded: encoded),
                    let raw = String(data: data, encoding: .utf8)
                {
                    v = raw
                }
            }
            let facePrefix = "\\MuXFace"
            if v.hasPrefix(facePrefix), v.count > facePrefix.count + 1 {
                s.koreanFace = nil
                let which = v.dropFirst(facePrefix.count).first
                s.inheritFace = true
                s.bold = which == "B" || which == "D"
                s.italic = which == "C" || which == "D"
                v = String(v.dropFirst(facePrefix.count + 2))
                if v.hasPrefix("\\char"), let code = UInt32(v.dropFirst(5).prefix(while: { $0.isNumber })),
                    let scalar = UnicodeScalar(code)
                {
                    v = String(scalar)
                }
            } else if v.hasPrefix("\\csname MuXFont"), let sep = v.range(of: "\\endcsname ") {
                let key = String(v[..<sep.upperBound].dropLast())
                if let (family, variant) = faces[key] {
                    s.restoreFace(family, variant)
                } else {
                    let font = fontFiles[key] ?? ""
                    s.bold = font.contains("bold")
                    s.italic = font.contains("italic") || font.contains("slant") || font.contains("oblique")
                    let system = ["applesdgothicneo", "applemyungjo", "helveticaneue", "timesnewroman", "menlo"]
                    s.fixFace(
                        system.firstIndex(where: { font.contains($0) }).map { $0 + 8 } ?? latin.firstIndex(where: {
                            font.contains($0)
                        }) ?? hangul.firstIndex(where: { font.contains("un" + $0.lowercased()) }) ?? 0)
                }
                v = String(v[sep.upperBound...])
                if v.hasPrefix("\\char"), let code = UInt32(v.dropFirst(5).prefix(while: { $0.isNumber })),
                    let scalar = UnicodeScalar(code)
                {
                    v = String(scalar)
                }
            } else if v.hasPrefix("\\kern") {
                v = v.contains("1.36") ? "\t" : " "
            } else {
                if v.hasPrefix("\\boldmath") {
                    s.bold = true
                    v.removeFirst(9)
                }
                if v.hasPrefix("$\\displaystyle ") && v.last == "$" { v = "$$" + v.dropFirst(15).dropLast() + "$$" }
                v = v.texReplace(#"\\csname MuXFont\d+\\endcsname "#, "")
            }
            append(v, s)
        }
        return try finish()
    }
}
