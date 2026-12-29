import AppKit

extension TeXImport {
    func image(_ r: inout TeXReader) -> Photo? {
        r.take("*")
        let options = (r.group(true) ?? "").texReplace(#"\s"#, "")
        guard let file = r.group()?.trimmedTeX else {
            note("그림 경로가 없습니다.")
            return nil
        }
        for path in paths {
            guard let url = asset(path + file, extensions: ["png", "jpg", "jpeg", "pdf", "tif", "tiff", "heic"]),
                let photo = try? Photo.read(url), photo.png.count <= remaining
            else { continue }
            if url.pathExtension.lowercased() == "pdf" {
                note("PDF 그림은 첫 페이지를 PNG로 변환합니다 · \(file)")
            }
            remaining -= photo.png.count
            var p = photo
            for opt in options.components(separatedBy: ",") where opt.hasPrefix("width=") {
                let value = String(opt.dropFirst(6))
                for unit in ["\\linewidth", "\\textwidth", "\\columnwidth"] where value.hasSuffix(unit) {
                    let number = value.dropLast(unit.count)
                    if let ratio = Double(number.isEmpty ? "1" : String(number)), ratio.isFinite {
                        p.width = max(0.08, min(1, ratio))
                    }
                }
            }
            return p
        }
        note("그림 파일을 읽지 못했습니다 · \(file)")
        return nil
    }
    func object(_ kind: String, _ inner: String, _ style: Style) {
        var r = TeXReader(inner)
        var spec: String?
        if ["figure", "table"].contains(kind), let placement = r.group(true) {
            let value = placement.filter { !$0.isWhitespace }
            if Block.validFloat(value) { spec = value } else { note("배치 옵션 [\(value)]은 기본 htbp로 변환했습니다.") }
        }
        var subWidth: Double?
        var photos = [Photo]()
        var caption = ""
        var captionRuns: [CellRun]?
        var label = ""
        var grid: Grid?
        var sub = false
        if kind.hasPrefix("tabular") {
            grid = table(kind, inner)
            r.i = r.chars.count
        }
        while !r.done {
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let cmd = r.command()
            switch cmd {
            case "begin":
                let name = r.group() ?? ""
                if name == "subfigure" || name == "subtable" {
                    sub = true
                    _ = r.group(true)
                    if let width = r.group()?.trimmedTeX {
                        for unit in ["\\linewidth", "\\textwidth", "\\columnwidth"] where width.hasSuffix(unit) {
                            let part = width.dropLast(unit.count)
                            if let d = Double(part.isEmpty ? "1" : String(part)), d.isFinite {
                                subWidth = min(1, max(0.08, d))
                            }
                        }
                    }
                }
                if name.hasPrefix("tabular"), let body = r.environment(name), let g = table(name, body) {
                    if sub { photos.append(Photo(png: Data(), width: subWidth ?? 0.46, grid: g)) } else { grid = g }
                }
            case "end":
                if let env = r.group(), ["subfigure", "subtable"].contains(env) {
                    sub = false
                    subWidth = nil
                }
            case "MuXGridRules":
                if let bytes = Data(base64Encoded: r.group() ?? ""), let raw = String(data: bytes, encoding: .utf8)
                {
                    let rules = raw.split(separator: ",").map(String.init)
                    if rules.count <= Grid.rowLimit * 22
                        && rules.allSatisfy({
                            $0.range(of: #"^[hv]\d{1,3}\.\d{1,3}$"#, options: .regularExpression) != nil
                        })
                    {
                        grid?.hiddenRules = Set(rules)
                    }
                }
            case "MuXSubtext":
                let pieces = inline(r.group() ?? "", .caption(true))
                if !photos.isEmpty {
                    photos[photos.count - 1].caption = pieces.map(\.text).joined()
                    photos[photos.count - 1].captionRuns = pieces
                }
            case "caption", "captionof":
                if cmd == "captionof" { _ = r.group() }
                _ = r.group(true)
                let pieces = inline(r.group() ?? "", .caption(sub))
                let value = pieces.map(\.text).joined()
                if sub && !photos.isEmpty {
                    photos[photos.count - 1].caption = value
                    photos[photos.count - 1].captionRuns = pieces
                } else {
                    caption = value
                    captionRuns = pieces
                }
            case "label":
                let value = r.group() ?? ""
                if sub && !photos.isEmpty && validLabel(value) {
                    photos[photos.count - 1].label = value
                } else if !sub && validLabel(value) {
                    label = value
                } else {
                    note("개별 그림 라벨 또는 지원하지 않는 라벨은 원본에 보관했습니다 · \(value)")
                }
            case "includegraphics":
                if var p = image(&r) {
                    if sub, let subWidth { p.width = subWidth }
                    photos.append(p)
                }
            default: break
            }
        }
        if let grid {
            put(
                Block(
                    grid: grid, caption: caption, captionRuns: captionRuns, label: label,
                    inlineWidth: grid.values.count > 24 ? 10000 : nil, floatSpec: spec))
        } else if !photos.isEmpty {
            if photos.count > 6 { note("한 그룹에 6장씩 나눠 배치했습니다.") }
            for offset in stride(from: 0, to: photos.count, by: 6) {
                var block = Block(
                    photos: Array(photos.dropFirst(offset).prefix(6)), caption: offset == 0 ? caption : "",
                    captionRuns: offset == 0 ? captionRuns : nil, label: offset == 0 ? label : "", floatSpec: spec)
                if block.photos.count == 1 && (block.photos[0].grid != nil || block.photos[0].label != nil) {
                    block.collapseLastPart()
                }
                if !block.valid { block.distribute() }
                put(block)
            }
        } else {
            paragraph()
            if !inner.contains("\\includegraphics"), !inner.contains("\\input"),
                Syntax.native.contains(kind), !inner.trimmedTeX.isEmpty {
                emit("\\begin{\(kind)}\(inner)\\end{\(kind)}", style)
                paragraph()
                return
            }
            let type = kind == "figure" ? "그림" : "표"
            emit("〔\(type) · \(caption.isEmpty ? "원본 확인" : caption)〕", style)
            if !label.isEmpty { emit("\\label{\(label)}", style) }
            paragraph()
            note("\(type) 개체를 변환하지 못했습니다. 입력 파일에서 내용을 확인하세요.")
        }
    }
    func table(_ name: String, _ source: String) -> Grid? {
        var r = TeXReader(source)
        if name == "tabularx" || name == "tabular*" { _ = r.group() }
        _ = r.group(true)
        guard let spec = r.group() else { return nil }
        let align = spec.texReplace(#"\{[^{}]*\}"#, "").filter { "lcrpX".contains($0) }.map {
            $0 == "c" ? 1 : $0 == "r" ? 2 : 0
        }
        let content = r.rest.texReplace(
            #"\\(?:hline|toprule|midrule|bottomrule|addlinespace)\b(?:\[[^\]]*\])?|\\(?:cline|cmidrule)\s*(?:\([^)]*\))?\{[^}]*\}"#,
            "")
        let rows = TeXReader(content).split("\\\\").filter { !$0.isEmpty }
        guard (1...Grid.rowLimit).contains(rows.count) else { return nil }
        var cells = [(Int, Int, String)]()
        var spans = [Span]()
        var cols = 0
        for (row, line) in rows.enumerated() {
            var col = 0
            for value in TeXReader(line).split("&") {
                var cr = TeXReader(value)
                var part = value
                var width = 1
                let cmd = cr.command()
                if cmd == "multicolumn" || cmd == "multirow" {
                    guard let count = Int(cr.group() ?? ""), (1...Grid.rowLimit).contains(count), cr.group() != nil,
                        let t = cr.group()
                    else { return nil }
                    if cmd == "multicolumn" { width = count }
                    let region = Span(row, col, row + (cmd == "multirow" ? count - 1 : 0), col + width - 1)
                    if !region.single { spans.append(region) }
                    part = t
                }
                cells.append((row, col, part))
                col += width
                if col > 10 { return nil }
            }
            cols = max(cols, col)
        }
        guard cols > 0 else { return nil }
        var grid = Grid(rows: rows.count, cols: cols)
        grid.merges = spans
        guard grid.valid else { return nil }
        for (row, col, value) in cells {
            var text = value
            var cr = TeXReader(value)
            var fill = ""
            if cr.command() == "cellcolor" {
                let model = cr.group(true)
                fill = color(cr.group() ?? "", model) ?? ""
                text = cr.rest.trimmedTeX
            }
            let s = Span(row, col)
            let style = Style(size: 10, align: align.indices.contains(col) ? align[col] : 0)
            grid.update(s) { $0 = Decoration(fill: fill, style: style) }
            grid.setContent(inline(text, style), in: s)
        }
        return grid
    }
    // Table cells and captions share the same rich-text conversion.
    func inline(_ text: String, _ style: Style, depth: Int = 0) -> [CellRun] {
        if depth > 32 { return [CellRun(text: text, style: style)] }
        var r = TeXReader(text)
        var result = [CellRun]()
        var plain = ""
        func flush() {
            if !plain.isEmpty {
                result.append(CellRun(text: plain, style: style))
                plain = ""
            }
        }
        while let ch = r.here {
            if ch == "$" {
                let mark = r.i
                if let formula = r.formula(), !formula.hasPrefix("$$") {
                    flush()
                    var math = style
                    math.inlineMath = true
                    result.append(CellRun(text: formula, style: math))
                    continue
                }
                r.i = mark
            }
            if ch == "{", let sub = r.group() {
                flush()
                result += inline(sub, style, depth: depth + 1)
                continue
            }
            if ch != "\\" {
                r.i += 1
                plain += ch.isNewline ? " " : String(ch)
                continue
            }
            let pos = r.i
            let cmd = r.command()
            var s = style
            if cmd == "MuXInlineFrame", let body = r.group() {
                flush()
                result += inline(body, style, depth: depth + 1)
                continue
            }
            if cmd != "colorbox", let box = r.boxBody(cmd) {
                flush()
                let prefix = String(r.chars[pos..<(r.i - box.body.count - 1)])
                s.frames = (s.frames ?? []) + [InlineFrame(prefix)]
                result += inline(box.body, s, depth: depth + 1)
                continue
            }
            if ["&", "%", "$", "#", "_", "{", "}"].contains(cmd) {
                plain += cmd
                continue
            }
            if ["\\", "newline", "par"].contains(cmd) {
                plain += "\n"
                continue
            }
            if cmd == "char" {
                let start = r.i
                while r.here?.isNumber == true { r.i += 1 }
                if let code = UInt32(r.slice(start)), let scalar = UnicodeScalar(code) {
                    if r.here == "\\" {
                        let before = r.i
                        if r.command() == "relax" { r.take(" ") } else { r.i = before }
                    }
                    plain += String(scalar)
                    continue
                }
                r.i = start
            }
            if cmd == "MuXSpan", let family = Int(r.group() ?? ""), let variant = Int(r.group() ?? ""),
                let inside = r.group()
            {
                flush()
                s.restoreFace(family, variant)
                result += inline(inside, s, depth: depth + 1)
                continue
            }
            if cmd == "fontsize", let size = Int(r.group() ?? ""), (6...96).contains(size), r.group() != nil {
                s.fixSize(size)
                r.spaces()
                if r.here == "\\" {
                    let before = r.i
                    if r.command() != "selectfont" { r.i = before }
                }
                if r.here != "{" {
                    flush()
                    result += inline(r.rest.trimmedTeX, s, depth: depth + 1)
                    return result
                }
            } else if cmd == "MuXStroke" {
                s.strike = true
            } else if cmd == "textcolor" || cmd == "colorbox" {
                let model = r.group(true)
                if let hex = color(r.group() ?? "", model) {
                    if cmd == "textcolor" { s.fixColor(hex) } else { s.bg = hex }
                }
            } else if !apply(cmd, &s) && cmd != "makecell" {
                plain += r.slice(pos)
                note("표나 캡션 안의 일부 명령은 텍스트로 변환했습니다.")
                continue
            }
            if let sub = r.group() {
                flush()
                result += inline(sub, s, depth: depth + 1)
            } else {
                plain += r.slice(pos)
            }
        }
        flush()
        return result
    }
}
