import Foundation

extension TeXImport {
    func append(_ s: String, _ style: Style) {
        guard !s.isEmpty else { return }
        if runs.last?.block == nil && runs.last?.style == style {
            runs[runs.count - 1].text += s
        } else {
            runs.append(Run(s, style))
        }
    }
    func flushSpace() {
        if atFrameStart {
            pending = ""
            atFrameStart = false
        }
        if !pending.isEmpty, let prior = runs.last, !prior.text.hasSuffix("\n"), prior.block == nil {
            append(pending, prior.style)
        }
        pending = ""
    }
    func emit(_ text: String, _ style: Style) {
        guard !text.isEmpty else { return }
        flushSpace()
        append(text, style)
    }
    func paragraph() { pending = "\n" }
    func put(_ block: Block) {
        paragraph()
        flushSpace()
        runs.append(Run(block: block))
        paragraph()
    }
    func color(_ value: String, _ model: String?) -> String? {
        let v = value.trimmedTeX
        if model == "HTML", v.range(of: "^[0-9a-fA-F]{6}$", options: .regularExpression) != nil {
            return v.uppercased()
        }
        if model == "RGB" || model == "rgb" {
            let parts = v.components(separatedBy: ",").compactMap { Double($0.trimmedTeX) }
            let factor = model == "rgb" ? 255.0 : 1.0
            if parts.count == 3 && parts.allSatisfy({ (0...255).contains($0 * factor) }) {
                return parts.map { String(format: "%02X", Int(($0 * factor).rounded())) }.joined()
            }
        }
        let palette = [
            "black": "000000", "white": "FFFFFF", "red": "FF0000", "blue": "0000FF", "green": "00FF00",
            "gray": "808080", "yellow": "FFFF00", "cyan": "00FFFF", "magenta": "FF00FF", "orange": "FF8000",
            "purple": "BF0040", "teal": "008080", "brown": "BF8040", "darkgray": "404040", "lightgray": "BFBFBF",
        ]
        let p = v.lowercased().components(separatedBy: "!")
        if p.count == 1 { return palette[p[0]] }
        if (2...3).contains(p.count), let value = Double(p[1]), (0...100).contains(value),
            let a = palette[p[0]].flatMap({ Int($0, radix: 16) }),
            let b = palette[p.count == 3 ? p[2] : "white"].flatMap({ Int($0, radix: 16) })
        {
            var result = ""
            for shift in [16, 8, 0] {
                let left = Double((a >> shift) & 255) * value
                let right = Double((b >> shift) & 255) * (100 - value)
                result += String(format: "%02X", Int(((left + right) / 100).rounded()))
            }
            return result
        }
        return nil
    }
    func apply(_ name: String, _ style: inout Style) -> Bool {
        switch name {
        case "textbf", "bfseries", "bf": style.bold = true
        case "textit", "itshape", "it", "textsl", "slshape": style.italic = true
        case "emph", "em": style.italic.toggle()
        case "underline", "uline": style.under = true
        case "sout": style.strike = true
        case "textsf", "sffamily", "sf": style.fixFace(1)
        case "texttt", "ttfamily", "tt": style.setCode(true)
        case "textrm", "rmfamily", "rm": style.fixFace(0)
        case "textnormal", "normalfont":
            style.fixFace(0)
            style.bold = false
            style.italic = false
        case "centering": style.align = 1
        case "raggedleft": style.align = 2
        case "raggedright": style.align = 0
        default:
            guard
                let size = [
                    "tiny": 6, "scriptsize": 8, "footnotesize": 9, "small": 10, "normalsize": 12, "large": 14,
                    "Large": 17, "LARGE": 20, "huge": 24, "Huge": 28,
                ][name]
            else { return false }
            style.size = size
            if style.autoSize { style.relativeSize = name }
        }
        return true
    }
    func parse(_ text: String, _ base: Style, depth: Int = 0) {
        guard depth <= 48 else {
            note("중첩이 깊은 부분은 소스로 남겼습니다.")
            emit(text, base)
            return
        }
        var r = TeXReader(text)
        var style = base
        while let ch = r.here {
            let start = r.i
            if ch.isWhitespace || ch == "~" {
                r.i += 1
                r.spaces()
                if r.slice(start).filter({ $0.isNewline }).count >= 2 {
                    paragraph()
                } else if pending.isEmpty {
                    pending = " "
                }
                continue
            }
            if ch == "$" {
                if let math = r.formula() {
                    emit(math.texReplace(#"\s*\n\s*"#, " "), style)
                } else {
                    emit("$", style)
                    note("닫히지 않은 수식 기호가 있습니다.")
                }
                continue
            }
            if ch == "{" {
                if let inner = r.group() {
                    parse(inner, style, depth: depth + 1)
                } else {
                    r.i += 1
                    emit("{", style)
                    note("닫히지 않은 중괄호가 있습니다.")
                }
                continue
            }
            if ch != "\\" {
                r.i += 1
                while let c = r.here, !c.isWhitespace && !"~\\{$".contains(c) { r.i += 1 }
                emit(r.slice(start), style)
                continue
            }
            let name = r.command()
            if let box = r.boxBody(name) {
                let prefix = String(r.chars[start..<(r.i - box.body.count - 1)])
                emit(prefix, style)
                atFrameStart = true
                frameDepth += 1
                parse(box.body, style, depth: depth + 1)
                frameDepth -= 1
                atFrameStart = false
                pending = ""
                append("}", style)
                continue
            }
            if frameDepth == 0 && EditableText.inlineCommands.contains(name) {
                if name == "textcolor" {
                    _ = r.group(true)
                    _ = r.group()
                }
                _ = r.group()
                emit(r.slice(start), style)
                continue
            }
            switch name {
            case let key where declarations.exam && Syntax.examItems.contains(key):
                if key.hasSuffix("titledquestion") { _ = r.group() }
                _ = r.group(true)
                paragraph()
                emit(r.slice(start), style)
                pending = " "
            case let key where Syntax.vertical.contains(key) && !["chapter", "part", "maketitle"].contains(key):
                r.take("*")
                _ = r.group(true)
                if key == "vskip" {
                    r.readLength()
                } else if Syntax.required[key] != nil {
                    if r.group() == nil && r.here == "\\" { _ = r.command() }
                }
                paragraph()
                emit(r.slice(start), style)
                paragraph()
            case let key
            where Syntax.horizontal.contains(key) && key != "color" && !Style.relative.contains(key)
                && !Syntax.faceSwitches.contains(key) && !Syntax.alignmentSwitches.contains(key):
                r.take("*")
                _ = r.group(true)
                if key == "hskip" || key == "kern" {
                    r.readLength()
                } else if Syntax.required[key] != nil {
                    if r.group() == nil && r.here == "\\" { _ = r.command() }
                }
                emit(r.slice(start), style)
                if Syntax.lineEnds.contains(key) { paragraph() }
            case "protect", "leavevmode", "selectfont": r.spaces()
            case "quad", "qquad", ",", ";", ":", "enspace":
                emit(r.slice(start), style)
            case " ", "and":
                if pending.isEmpty { pending = " " }
            case "verb":
                r.take("*")
                if let delimiter = r.here {
                    r.i += 1
                    while !r.done && r.here != delimiter && r.here?.isNewline != true { r.i += 1 }
                    r.take(delimiter)
                }
                emit(r.slice(start), style)
            case "%", "&", "#", "_", "{", "}": emit(name, style)
            case "$": emit("\\$", style)
            case "textbackslash", "textasciitilde", "textasciicircum":
                emit(name == "textbackslash" ? "\\" : name == "textasciitilde" ? "~" : "^", style)
            case "title", "author", "date": metadata[name] = r.group()
            case "maketitle":
                if settings.cls == "acmart" {
                    paragraph()
                    emit("\\maketitle", style)
                    paragraph()
                    continue
                }
                for key in ["title", "author", "date"] {
                    guard let value = metadata[key], !value.isEmpty else { continue }
                    var s = style
                    s.align = 1
                    s.bold = key == "title"
                    s.size = s.bold ? 23 : 12
                    if s.autoSize { s.relativeSize = s.bold ? "LARGE" : "normalsize" }
                    paragraph()
                    parse(value, s, depth: depth + 1)
                    paragraph()
                }
            case "chapter", "part":
                r.take("*")
                _ = r.group(true)
                _ = r.group()
                paragraph()
                emit(r.slice(start), style)
                paragraph()
            case "color", "textcolor", "colorbox":
                let model = r.group(true)
                let value = r.group() ?? ""
                var s = style
                if let hex = color(value, model) {
                    if name == "colorbox" { s.bg = hex } else { s.fixColor(hex) }
                } else {
                    note("인식하지 못한 색상 · \(value)")
                }
                if name == "color" {
                    style = s
                    r.spaces()
                } else if let inner = r.group() {
                    parse(inner, s, depth: depth + 1)
                }
            case "fontsize":
                if let n = Double((r.group() ?? "").replacingOccurrences(of: "pt", with: "")), (6...96).contains(n)
                {
                    style.fixSize(Int(n.rounded()))
                }
                _ = r.group()
            case "item":
                _ = r.group(true)
                paragraph()
                emit(r.slice(start), style)
                pending = " "
            case "begin":
                guard let env = r.group()?.trimmedTeX, let inner = r.environment(env) else {
                    note("닫히지 않은 환경이 있습니다.")
                    emit(r.slice(start), style)
                    continue
                }
                environment(env, inner, style, depth: depth + 1)
            case "includegraphics":
                if let photo = image(&r) { put(Block(photos: [photo])) } else { emit("〔그림 파일 없음〕", style) }
            case "bibliography", "bibliographystyle", "addbibresource": bibliography(name, &r)
            case "printbibliography":
                _ = r.group(true)
                if settings.cls == "curve" {
                    paragraph()
                    emit(r.slice(start), style)
                    paragraph()
                }
            case "renewcommand":
                let mark = r.i
                if r.group()?.trimmedTeX == "\\arraystretch", let arg = r.group()?.trimmedTeX,
                    let factor = Double(arg), (0.1...10).contains(factor)
                {
                    // MuX grids already use their own row spacing. Avoid
                    // executing arbitrary macro redefinitions in the body.
                    note("표의 행 간격은 편집기의 표 설정을 사용합니다.")
                } else {
                    r.i = mark
                    _ = r.group()
                    _ = r.group(true)
                    _ = r.group()
                    emit(r.slice(start), style)
                }
            case "href":
                _ = r.group(true)
                _ = r.group()
                _ = r.group()
                emit(r.slice(start), style)
            case "citep", "citet", "parencite", "textcite", "autocite":
                _ = r.group(true)
                _ = r.group(true)
                if let key = r.group() { emit("\\cite{\(key)}", style) }
                note("인용 형식은 기본 cite로 통일했습니다.")

            case "(", "[":
                let closing = name == "(" ? ")" : "]"
                let at = r.i
                var found = false
                while !r.done {
                    if r.here == "\\" {
                        let pos = r.i
                        if r.command() == closing {
                            let mark = name == "(" ? "$" : "$$"
                            emit(
                                mark + String(r.chars[at..<pos]).trimmedTeX.texReplace(#"\s*\n\s*"#, " ") + mark,
                                style)
                            found = true
                            break
                        }
                    } else {
                        r.i += 1
                    }
                }
                if !found {
                    note("닫히지 않은 수식이 있습니다.")
                    emit(r.slice(start), style)
                }
            default:
                var changed = style
                if apply(name, &changed) {
                    if name.hasPrefix("text") || ["emph", "underline", "uline", "sout"].contains(name) {
                        if let inner = r.group() {
                            parse(inner, changed, depth: depth + 1)
                        } else {
                            emit(r.slice(start), style)
                        }
                    } else {
                        style = changed
                        r.spaces()
                    }
                    continue
                }
                let heading = Syntax.headings.contains(name)
                if heading {
                    paragraph()
                    r.take("*")
                }
                let known =
                    heading || Syntax.text.contains(name) || Syntax.expressions.contains(name)
                    || Syntax.extraMath.contains(name)
                    || declarations.commands[name] != nil
                    || ["LaTeX", "TeX", "ldots", "dots", "today"].contains(name)
                if !known { note("본문에 소스로 남긴 명령 · \\" + name) }
                r.take("*")
                let limit = declarations.commands[name] ?? Syntax.required[name]
                var consumed = 0
                while limit.map({ consumed < $0 }) ?? true {
                    if r.group(true) != nil { continue }
                    guard r.group() != nil else { break }
                    consumed += 1
                }
                if heading {
                    let end = r.i
                    r.spaces()
                    if r.command() == "label", let key = r.group() {
                        emit(String(r.chars[start..<end]) + "\\label{\(key)}", style)
                        paragraph()
                        continue
                    }
                    r.i = end
                }
                emit(r.slice(start), style)
                if heading { paragraph() }
            }
        }
    }
    // When a complete object conversion is not lossless, retain the entire
    // environment and resolve just its image commands as embedded assets.
    func emitNative(_ source: String, _ style: Style) {
        guard source.contains("\\includegraphics") else { emit(source, style); return }
        let text = source as NSString
        var start = 0
        for token in MuXDocument(runs:[Run(source,style)]).tokens(custom:declarations)
            where token.latex?.name == "includegraphics" && token.latex?.drawing == nil {
            var reader = TeXReader(token.text)
            guard reader.command() == "includegraphics" else { continue }
            emit(text.substring(with:NSRange(location:start,length:token.start-start)),style)
            if let photo = image(&reader) {
                flushSpace()
                runs.append(Run(block:Block(photos:[photo])))
            } else { emit("〔그림 파일 없음〕",style) }
            start = token.end
        }
        emit(text.substring(from:start),style)
    }

    func environment(_ name: String, _ inner: String, _ style: Style, depth: Int) {
        let key = name.trimmingCharacters(in: CharacterSet(charactersIn: "*"))
        switch key {
        case "thebibliography":
            var reader = TeXReader(inner)
            guard reader.group() != nil else { emit("\\begin{\(name)}\(inner)\\end{\(name)}",style); return }
            paragraph()
            emit("\\begin{\(name)}" + reader.slice(0),style)
            parse(reader.rest, style, depth: depth)
            paragraph()
            emit("\\end{\(name)}",style)
            paragraph()
        case let box where EditableText.environments.contains(box):
            var contents = TeXReader(inner)
            if box.hasSuffix("minipage") && !contents.boxWidth() {
                emit("\\begin{\(name)}\(inner)\\end{\(name)}", style)
                return
            }
            if ["tcolorbox", "mdframed"].contains(box) { _ = contents.group(true) }
            if !box.hasSuffix("minipage") { paragraph() }
            emit("\\begin{\(name)}" + contents.slice(0), style)
            atFrameStart = true
            frameDepth += 1
            parse(contents.rest.trimmedTeX, style, depth: depth)
            frameDepth -= 1
            atFrameStart = false
            pending = ""
            append("\\end{\(name)}", style)
            if !box.hasSuffix("minipage") { paragraph() }
        case "table" where settings.cls == "acmart" || declarations.slides:
            paragraph()
            emitNative("\\begin{\(name)}\(inner)\\end{\(name)}", style)
            paragraph()
        case "figure", "table", "tabular", "tabularx", "subfigure", "subtable":
            let raw = "\\begin{\(name)}\(inner)\\end{\(name)}"
            let reader = TeXImport(fragmentWith: declarations, project: allowFiles ? root : nil)
            reader.paths = paths
            reader.remaining = remaining
            if let block = reader.editableObject(raw) {
                remaining = reader.remaining
                for warning in reader.archive.notes { note(warning) }
                put(block)
            } else if ["subfigure","subtable"].contains(key) {
                emitNative(raw, style)
            } else if inner.contains("\\begin") || inner.contains("\\includegraphics") {
                // A grid-only conversion would silently discard prose and
                // environments next to that grid in the same float.
                paragraph()
                emitNative(raw, style)
                paragraph()
            } else {
                object(key, inner, style)
            }
        case "rubric" where settings.cls == "curve":
            paragraph()
            emitNative("\\begin{\(name)}\(inner)\\end{\(name)}", style)
            paragraph()
        case "document":
            paragraph()
            parse(inner, style, depth: depth)
            paragraph()
        case "enumerate", "itemize":
            let items = TeXReader(inner).split("\\item")
            if recoveringLegacyFrames && frameDepth > 0 && items.count > 1 && !inner.contains("\\begin{") && !inner.contains("\\newpage")
                && !inner.contains("\\clearpage") && !inner.contains("\\pagebreak") && !inner.contains("\\vspace")
                && !inner.contains("\\item[") && !inner.trimmedTeX.hasPrefix("[")
            {
                var s = style
                s.list = key
                s.align = 0
                for item in items.dropFirst() {
                    paragraph()
                    parse(item, s, depth: depth)
                }
                paragraph()
                return
            }
            fallthrough
        default:
            let start = "\\begin{\(name)}"
            let end = "\\end{\(name)}"
            if !Syntax.environments.contains(key) && !declarations.environments.contains(name) {
                note("본문에 소스로 남긴 환경 · \(name)")
            }
            let source = start + inner + end
            guard !Syntax.native.contains(key),
                let (n, tag) = Syntax.scan(source as NSString, declarations, splitEnvironments: true)[0],
                tag.edge == .start
            else {
                emitNative(source, style)
                return
            }
            let first = (source as NSString).substring(to: n)
            paragraph()
            emit(first, style)
            paragraph()
            parse(String(inner.dropFirst(first.count - start.count)), style, depth: depth)
            paragraph()
            emit(end, style)
            paragraph()
        }
    }
}
