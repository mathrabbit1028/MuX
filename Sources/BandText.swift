import AppKit

// Each computed field is a single TextKit attachment. Its displayed value may
// change on the next page; editing the surrounding text never freezes it.
final class BandValue: NSTextAttachment {
    var tex = ""
}
final class BandField: CellInput {
    weak var strip: BandEditor?
    var column = 0
    var original = NSAttributedString(string: "")
    var base = Style.body
    var values = [String: String]()
    override func attrs(_ input: Style) -> [NSAttributedString.Key: Any] {
        var s = input
        s.align = column
        if s.autoSize { s.size = base.size }
        var a = super.attrs(s)
        if s.autoColor { a[.foregroundColor] = NSColor.black }
        return a
    }
    override func didChangeText() {
        super.didChangeText()
        strip?.arrange()
    }
    override func becomeFirstResponder() -> Bool {
        let ok = super.becomeFirstResponder()
        if ok { strip?.focus(self) }
        return ok
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() && event.keyCode == 48 {
            strip?.select((column + (event.modifierFlags.contains(.shift) ? 2 : 1)) % 3)
            return
        }
        super.keyDown(with: event)
    }
    override func done(_ accept: Bool) { strip?.finish(accept) }
    override func format(_ paragraph: Bool, _ edit: (inout Style) -> Void) {
        if paragraph {
            strip?.focus(self)
            return
        }
        super.format(false, edit)
    }
    func attachment(_ raw: String, _ display: String, _ style: Style) -> NSAttributedString {
        let value = BandValue()
        value.tex = raw
        let type = Typeface.preview(style, size: max(7, CGFloat(style.size) * zoom))
        let line = raw.hasPrefix("\\underline{\\hspace")
        let label = NSAttributedString(string: display, attributes: [.font: type, .foregroundColor: accentInk])
        var width = ceil(label.size().width) + 4
        if line {
            var r = TeXReader(raw)
            _ = r.command()
            var gap = TeXReader(r.group() ?? "")
            _ = gap.command()
            if let unit = gap.group(), let pt = PageFormat.dimension(unit, em: Double(style.size), points: true) {
                width = max(10, min(240, pt)) * zoom * 0.91
            }
        }
        let size = CGSize(width: width, height: ceil(type.pointSize * 1.05))
        let icon = NSImage(size: size, flipped: false) { rect in
            if line {
                NSColor.darkGray.setFill()
                NSRect(x: 0, y: 0, width: rect.width, height: 0.8).fill()
            } else {
                ink("EEE9F9").setFill()
                NSBezierPath(roundedRect: rect, xRadius: 2, yRadius: 2).fill()
                label.draw(at: NSPoint(x: 2, y: (rect.height - label.size().height) / 2))
            }
            return true
        }
        value.image = icon
        value.bounds = CGRect(origin: .zero, size: size)
        value.attachmentCell = NSTextAttachmentCell(imageCell: icon)
        var a = attrs(style)
        a[.attachment] = value
        return NSAttributedString(string: "\u{fffc}", attributes: a)
    }
    func insertField(_ name: String) {
        guard let value = values[name] else { return }
        let style = currentStyle
        insertText(attachment("\\" + name, value, style), replacementRange: selectedRange())
        typingAttributes = attrs(style)
    }
    func decode(_ input: String, _ style: Style, depth: Int = 0) -> NSAttributedString {
        let out = NSMutableAttributedString()
        var r = TeXReader(input)
        func put(_ text: String) { out.append(NSAttributedString(string: text, attributes: attrs(style))) }
        if depth > 30 { return attachment(input, "…", style) }
        while let ch = r.here {
            let start = r.i
            if ch == "{", let group = r.group() {
                var sub = TeXReader(group)
                var next = style
                if sub.command() == "fontsize", let size = Int(sub.group() ?? ""), (6...96).contains(size),
                    sub.group() != nil, sub.command() == "selectfont"
                {
                    next.fixSize(size)
                    sub.spaces()
                    out.append(decode(sub.rest, next, depth: depth + 1))
                } else {
                    out.append(attachment(r.slice(start), group.isEmpty ? "·" : group, style))
                }
                continue
            }
            if ch == "$", let formula = r.formula() {
                out.append(attachment(formula, formula, style))
                continue
            }
            if ch != "\\" {
                r.i += 1
                if ch.isNewline { put(" ") } else { put(String(ch)) }
                continue
            }
            let name = r.command()
            if name == "\\" || name == "newline" {
                r.spaces()
                put("\n")
                continue
            }
            if ["%", "&", "$", "#", "_", "{", "}", " "].contains(name) {
                put(name)
                continue
            }
            if ["textbackslash", "textasciitilde", "textasciicircum"].contains(name) {
                if r.here == "{" { _ = r.group() }
                put(name == "textbackslash" ? "\\" : (name == "textasciitilde" ? "~" : "^"))
                continue
            }
            if let value = values[name] {
                if r.i + 1 < r.chars.count, r.here == "{", r.chars[r.i + 1] == "}" { r.i += 2 }
                out.append(attachment(r.slice(start), value, style))
                continue
            }
            var next = style
            let afterName = r.i
            var known = true
            switch name {
            case "textbf": next.bold = true
            case "textit", "emph": next.italic = true
            case "underline": next.under = true
            case "MuXStroke": next.strike = true
            case "MuXBandFont":
                if let id = Int(r.group() ?? ""), Style.supportsFamily(id), let v = Int(r.group() ?? ""),
                    r.group() != nil
                {
                    next.restoreFace(id, v)
                } else {
                    known = false
                }
            case "textcolor", "colorbox":
                let model = r.group(true)
                if let color = r.group(), let hex = TeXImport(fragmentWith: Declarations()).color(color, model) {
                    if name == "textcolor" { next.fixColor(hex) } else { next.bg = hex }
                } else {
                    known = false
                }
            default: known = false
            }
            if known, let inner = r.group() {
                if name == "underline" && inner.hasPrefix("\\hspace") {
                    out.append(attachment(r.slice(start), "____________________", style))
                } else {
                    out.append(decode(inner, next, depth: depth + 1))
                }
                continue
            }
            r.i = afterName
            while r.here == "[" || r.here == "{" {
                if r.group(r.here == "[") == nil { break }
            }
            out.append(attachment(r.slice(start), name.isEmpty ? "\\" : name, style))
        }
        return out
    }
    func encode() -> String {
        let a = attributedString()
        let ns = a.string as NSString
        var result = ""
        func escape(_ c: Character) -> String {
            switch c {
            case "\\": return "\\textbackslash{}"
            case "~": return "\\textasciitilde{}"
            case "^": return "\\textasciicircum{}"
            case "\n", "\r", "\r\n": return "\\\\ "
            default: return ("%&$#_{}".contains(c) ? "\\" : "") + String(c)
            }
        }
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { attributes, range, _ in
            let style = Style.read(attributes[styleKey])
            var raw = ""
            let text = ns.substring(with: range)
            if let value = attributes[.attachment] as? BandValue, text == "\u{fffc}" {
                raw = value.tex
            } else if style.autoFace && style.koreanFace == nil {
                raw = text.map(escape).joined()
                if style.bold { raw = "\\textbf{" + raw + "}" }
                if style.italic { raw = "\\textit{" + raw + "}" }
            } else {
                var run = ""
                var hangul = false
                func flush() {
                    guard !run.isEmpty else { return }
                    let face = Typeface(style, korean: hangul)
                    raw += "\\MuXBandFont{\(style.familyCode)}{\(face.variant)}{\(hangul ? 1:0)}{" + run + "}"
                    run = ""
                }
                for c in text {
                    let ko = (c.unicodeScalars.first?.value ?? 0) >= 0x2e80
                    if ko != hangul {
                        flush()
                        hangul = ko
                    }
                    run += escape(c)
                }
                flush()
            }
            if !style.autoSize {
                raw = "{\\fontsize{\(style.size)}{\(Double(style.size)*1.25)}\\selectfont " + raw + "}"
            }
            if style.under { raw = "\\underline{" + raw + "}" }
            if style.strike { raw = "\\MuXStroke{" + raw + "}" }
            if !style.autoColor { raw = "\\textcolor[HTML]{\(style.color)}{" + raw + "}" }
            if !style.bg.isEmpty { raw = "\\colorbox[HTML]{\(style.bg)}{" + raw + "}" }
            if let c = raw.first, c.isWhitespace || (c.isLetter && c.isASCII),
                result.range(of: #"\\[A-Za-z]+$"#, options: .regularExpression) != nil
            {
                if c == " " { result += "\\" } else { result += "{}" }
            }
            result += raw
        }
        return result
    }
}

extension TeX {
    // Define only the face variants actually used in the preamble.
    func bandFonts(_ text: String) -> String {
        guard text.contains("\\MuXBandFont{") else { return "" }
        var r = TeXReader(text)
        var entries = Set<String>()
        while !r.done {
            if r.here != "\\" {
                r.i += 1
                continue
            }
            guard r.command() == "MuXBandFont", let id = Int(r.group() ?? ""), Style.supportsFamily(id),
                let variant = Int(r.group() ?? ""), (0...3).contains(variant), let lang = Int(r.group() ?? ""),
                (0...1).contains(lang)
            else { continue }
            var style = Style.body
            style.restoreFace(id, variant)
            let font = Typeface(style, korean: lang == 1)
            let key = "\(id):\(variant):\(lang)"
            if lang == 0 && style.autoFace || lang == 1 && style.koreanFace == nil {
                let weight = (style.bold ? "\\bfseries" : "") + (style.italic ? "\\itshape" : "")
                entries.insert("\\expandafter\\def\\csname MuXHF\(key)\\endcsname{\(weight)}")
                continue
            }
            entries.insert(
                "\\expandafter\\def\\csname MuXHF\(key)\\endcsname{\\MuXSelect{HF\(key)}{\(font.xeName)}{\\csname f@size\\endcsname}}"
            )
        }
        return "\\protected\\def\\MuXBandFont#1#2#3#4{{\\csname MuXHF#1:#2:#3\\endcsname #4}}\n"
            + entries.sorted().joined(separator: "\n") + "\n"
    }
}
