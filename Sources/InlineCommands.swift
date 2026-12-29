import AppKit

extension Paper {
    // A raw command keeps its double-click editor. Selecting it must also
    // reflect its own style in the toolbar, even if its outer run is plain.
    var selectedEmphasis: (Int, Token, NSRange)? {
        guard let t = selectedCommand, let name = t.latex?.name,
            let index = ["textbf": 0, "textit": 1, "emph": 1, "underline": 2, "uline": 2, "sout": 3, "texttt": 4][name]
        else { return nil }
        var reader = TeXReader(t.text)
        guard reader.command() == name, let value = reader.group(), reader.done else { return nil }
        let body = NSRange(location: t.end - 1 - value.utf16.count, length: value.utf16.count)
        return (index, t, body)
    }

    var alignmentEnvironment: Token? {
        guard cellInput == nil, object == nil, editingMath == nil else { return nil }
        let r = selectedRange()
        var closed = 0
        for index in commandIndices.reversed() {
            let t = tokens[index]
            guard t.start <= r.location, let s = t.latex, ["center", "flushright", "flushleft"].contains(s.name) else {
                continue
            }
            if s.edge == .end && t.end <= r.location { closed += 1 }
            if s.edge == .start {
                if closed == 0 { return t }
                closed -= 1
            }
        }
        return nil
    }
}

extension Editor {
    func alignParagraph(_ alignment: Int) {
        if let t = paper.alignmentEnvironment, let pair = paper.environmentPair(t.range),
            NSMaxRange(paper.selectedRange()) <= pair.end.end
        {
            let selection = paper.selectedRange()
            let source = alignment == 3 ? "" : "\\begin{" + ["flushleft", "center", "flushright"][alignment] + "}"
            if source == t.text { return }
            paper.changeEnvironment(pair, to: source)
            if !source.isEmpty, selection.location >= t.end && NSMaxRange(selection) <= pair.end.start {
                paper.selectCommand(
                    NSRange(location: selection.location + source.utf16.count - t.length, length: selection.length))
            }
            syncTools()
            return
        }
        apply(true) { $0.align = alignment }
    }
}

// Keep attributed text editable even when a formatting command was applied
// before the user started typing. Never put a second copy of its text on disk.
enum InlineCommand: String {
    case bold = "textbf"
    case italic = "textit"
    case underline
    case strike = "sout"
    case code = "texttt"
    case color = "textcolor"
    case fill = "colorbox"
    case size = "fontsize"
    case center = "centering"
    case right = "raggedleft"
    case font = "fontspec"
    case hangul = "hangulfontspec"
    var name: String { rawValue }
    static func commands(for s: Style) -> [Self] {
        var commands = [Self]()
        if s.bold { commands.append(.bold) }
        if s.italic { commands.append(.italic) }
        if s.under { commands.append(.underline) }
        if s.strike { commands.append(.strike) }
        if !s.autoColor, s.color != Style().color { commands.append(.color) }
        if !s.bg.isEmpty { commands.append(.fill) }
        if !s.autoSize, s.size != Style().size { commands.append(.size) }
        if s.isCode { commands.append(.code) } else if !s.autoFace, s.face != Style().face { commands.append(.font) }
        if s.koreanFace != nil { commands.append(.hangul) }
        if s.align == 1 { commands.append(.center) }
        if s.align == 2 { commands.append(.right) }
        return commands
    }
    func clear(_ s: inout Style) {
        switch self {
        case .bold: s.bold = false
        case .italic: s.italic = false
        case .underline: s.under = false
        case .strike: s.strike = false
        case .code: s.setCode(false)
        case .fill: s.bg = ""
        case .color:
            s.inheritColor = true
            s.color = Style.body.color
        case .size:
            s.inheritSize = true
            s.size = Style.body.size
        case .font: s.inheritFace = true
        case .hangul: s.koreanFace = nil
        case .center, .right: s.align = 0
        }
    }
    func source(_ text: String, style: Style) -> String {
        var result = "\\" + name
        switch self {
        case .center, .right: return result
        case .font: return result + "{" + fonts[style.face] + "}"
        case .hangul:
            let name = koreanFonts.first { $0.id == style.koreanFace }?.name ?? koreanFonts[0].name
            return result + "{" + name + "}"
        case .size: return result + "{\(style.size)}{\(Double(style.size)*1.58)}\\selectfont"
        case .color, .fill: result += "[HTML]{\(self == .color ? style.color : style.bg)}"
        default: break
        }
        return result + "{" + text.map { "&%$#_{}".contains($0) ? "\\" + String($0) : String($0) }.joined() + "}"
    }
}

extension Editor {
    func editInlineCommand(_ command: InlineCommand, at range: NSRange) {
        let style = paper.style(range.location)
        let plain = (paper.string as NSString).substring(with: range)
        let original = command.source(plain, style: style)
        let alert = NSAlert()
        alert.messageText = "LaTeX 명령 편집"
        alert.informativeText = "이 구간의 서식을 편집합니다. 서식 해제는 본문을 유지합니다."
        let (scroll, field) = codeEditor(original, width: 520, height: 112)
        field.identifier = NSUserInterfaceItemIdentifier("MuXCommand")
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "적용")
        alert.addButton(withTitle: "취소")
        alert.addButton(withTitle: "서식 해제")
        defer { window.makeFirstResponder(paper) }
        while true {
            let choice = alert.runModal()
            guard paper.selectedRange() == range else { return }
            if choice == .alertThirdButtonReturn {
                paper.format { command.clear(&$0) }
                return
            }
            let raw = field.string.trimmedTeX
            guard choice == .alertFirstButtonReturn, original != raw else { return }
            var newStyle = style
            command.clear(&newStyle)
            var reader = TeXReader(raw)
            let name = reader.command()
            if [.bold, .italic, .underline, .strike, .code].contains(command),
                let value = RichCommand.read(raw, base: newStyle, custom: paper.custom)
            {
                paper.replaceBoxText(
                    range, value, selection: NSRange(location: range.location, length: value.length), name: "서식 명령 수정")
                return
            }
            if command == .center || command == .right {
                if let align = ["centering": 1, "raggedleft": 2, "raggedright": 0][name], reader.done {
                    paper.format(paragraph: true) { $0.align = align }
                    return
                }
            } else if command == .font || command == .hangul {
                if name == command.name, let family = reader.group()?.trimmedTeX, reader.done {
                    if command == .font, let index = fonts.firstIndex(of: family) {
                        paper.format { $0.fixFace(index) }
                        return
                    }
                    if command == .hangul, let face = koreanFonts.first(where: { $0.name == family }) {
                        paper.format { $0.koreanFace = face.id }
                        return
                    }
                }
            } else if command == .size {
                if name == "fontsize", let pt = Int(reader.group() ?? ""), (6...96).contains(pt),
                    reader.group() != nil, reader.command() == "selectfont", reader.done
                {
                    paper.format { $0.fixSize(pt) }
                    return
                }
            } else if ["textbf", "textit", "emph", "underline", "uline", "sout", "texttt", "textcolor", "colorbox"]
                .contains(name)
            {
                let importer = TeXImport(fragmentWith: paper.custom)
                let parts = importer.inline(raw, newStyle)
                if importer.warnings.isEmpty, Syntax.scan(raw as NSString, paper.custom)[0]?.0 == raw.utf16.count {
                    let value = MuXDocument(runs: parts.map { Run($0.text, $0.style) }).attributed
                    paper.replaceBoxText(
                        range, value, selection: NSRange(location: range.location, length: value.length), name: "명령 수정")
                    return
                }
            }
            alert.informativeText = "명령의 이름과 인수를 확인하세요. 원래 문장은 그대로 유지됩니다."
        }
    }

    func editBoxCommand(_ pair: EnvironmentPair) {
        let source = pair.start.text + "}"
        let alert = NSAlert()
        alert.messageText = "글상자 명령 편집"
        alert.informativeText = "마지막 빈 중괄호 안에 기존 본문과 서식이 유지됩니다."
        let (scroll, field) = codeEditor(source, width: 520, height: 100)
        field.identifier = NSUserInterfaceItemIdentifier("MuXCommand")
        alert.accessoryView = scroll
        alert.window.initialFirstResponder = field
        alert.addButton(withTitle: "적용")
        alert.addButton(withTitle: "취소")
        defer { window.makeFirstResponder(paper) }
        while alert.runModal() == .alertFirstButtonReturn {
            let updated = field.string.trimmedTeX
            if updated == source { break }
            var r = TeXReader(updated)
            let name = r.command()
            guard EditableText.frames.contains(name), r.boxBody(name)?.body == "", r.done,
                name != "MuXTextBox" || BoxSpec(updated) != nil
            else {
                alert.informativeText = "글상자 명령과 마지막 빈 중괄호를 확인하세요."
                continue
            }
            let value = NSAttributedString(string: String(updated.dropLast()), attributes: pair.start.style.attrs)
            paper.replaceBoxText(
                pair.start.range, value, selection: NSRange(location: pair.start.start + value.length, length: 0),
                name: "글상자 명령 수정")
            break
        }
    }
}
