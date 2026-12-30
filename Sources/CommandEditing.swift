import AppKit

extension Syntax {
    var shortTitle: String {
        if Syntax.headings.contains(name) { return "제목" }
        if let edge = edge ?? (environment != nil ? boxEdge : nil) { return edge == .start ? "환경 시작" : "환경 끝" }
        if listItem {
            if name.hasSuffix("question") { return "문항" }
            if name.hasSuffix("part") { return "소문항" }
            return "항목"
        }
        switch flowAlias ?? name {
        case "newpage", "pagebreak": return "쪽 나눔"
        case "clearpage", "cleardoublepage": return "쪽 비움"
        case "vspace", "vskip", "addvspace", "smallskip", "medskip", "bigskip": return "세로 간격"
        case "vfill", "vfil": return "세로 채움"
        case "hspace", "hskip", "kern": return "가로 간격"
        case "hfill", "hfil": return "가로 채움"
        case "newline", "\\", "linebreak": return "줄 바꿈"
        case "par": return "문단"
        case "label": return "라벨"
        case "noindent": return "들여쓰기 끔"
        case "indent": return "들여쓰기"
        default: return environment != nil ? "환경" : "명령"
        }
    }
}
extension Token {
    var markerText: String {
        guard let syntax = latex else { return "" }
        if let name = syntax.environment, let edge = syntax.edge ?? syntax.boxEdge {
            return (edge == .start ? "환경 시작  " : "환경 끝  ") + name
        }
        if syntax.boxEdge == .start { return "\\" + syntax.name }
        if let name = syntax.environment { return "\\begin{" + name + "}" }
        if text.count <= 21 && !text.contains("\n") { return text }
        return "\\" + syntax.name + (text.dropFirst(syntax.name.count + 1).first == "*" ? "*" : "") + "…"
    }
}
extension Paper {
    var selectedCommand: Token? {
        let r = selectedRange()
        guard r.length > 0, editingMath == nil else { return nil }
        return tokens.first { $0.latex != nil && $0.range == r }
            ?? gutterMarks.first { $0.boundary?.range == r }?.boundary
    }
    func drawCommands(_ dirty: CGRect) {
        let selected = selectedRange()
        for (i, rect, mark) in commandBadges() where rect.intersects(dirty) {
            let part = mark.object?.part ?? -1
            let on = selected.length > 0 && NSIntersectionRange(selected, tokens[i].range).length > 0
                && (part < 0 || part == photoIndex || selected.length > 1)
            let isEnvironment = mark.boundary != nil || tokens[i].latex?.environment != nil
                || mark.object?.environment != nil
            let bg = NSBezierPath(roundedRect: rect, xRadius: 3, yRadius: 3)
            if on {
                accentInk.setFill()
                bg.fill()
            } else if isEnvironment {
                ink("F5F2FC").setFill()
                bg.fill()
            }
            let title = mark.text
            let para = NSMutableParagraphStyle()
            para.lineBreakMode = .byTruncatingTail
            para.alignment = rect.midX < bounds.midX ? .right : .left
            let attributes: [NSAttributedString.Key: Any] = [
                .foregroundColor: on ? NSColor.white : (isEnvironment ? accentInk : muted),
                .font: NSFont.monospacedSystemFont(ofSize: 10.5, weight: .medium),
                .paragraphStyle: para,
            ]
            (title as NSString).draw(in: rect.insetBy(dx: 5, dy: 2), withAttributes: attributes)
        }
    }
    func selectCommand(_ range: NSRange) {
        editingMath = nil
        anchor = range.location
        setSelectedRange(range)
        selection()
        showCaret()
    }
    func framePair(_ range: NSRange) -> EnvironmentPair? {
        var stack = [Token]()
        for token in tokens {
            if token.latex?.boxEdge == .start { stack.append(token) }
            if token.latex?.boxEdge == .end, let first = stack.popLast(),
                token.range == range || first.range == range
            {
                return EnvironmentPair(start: first, end: token, items: [])
            }
        }
        return nil
    }
    func changeCommand(_ range: NSRange, to source: String) {
        let ns = string as NSString
        guard range.location != NSNotFound, NSMaxRange(range) <= ns.length,
            !ns.substring(with: range).contains(marker), !source.contains(marker),
            !source.contains("\0")
        else {
            NSSound.beep()
            return
        }
        if let pair = environmentPair(range) ?? framePair(range) {
            changeEnvironment(pair, to: source)
            return
        }
        // A path can span independently styled node labels. Changing the
        // drawing options must not flatten text outside the edit.
        if !source.isEmpty, tokens.contains(where: { $0.latex?.drawing == range }) {
            let before = ns.substring(with: range)
            guard before != source else { return }
            let prefix = before.commonPrefix(with: source, options: .literal).count
            let old = before.dropFirst(prefix)
            let new = source.dropFirst(prefix)
            let suffix = zip(old.reversed(), new.reversed()).prefix(while: { $0 == $1 }).count
            let edited = NSRange(location: range.location + before.prefix(prefix).utf16.count,
                                 length: old.dropLast(suffix).utf16.count)
            let replacement = NSAttributedString(string: String(new.dropLast(suffix)), attributes: style(edited.location).attrs)
            replaceBoxText(edited, replacement, selection: NSRange(location: range.location + source.utf16.count, length: 0),
                           name: "그림 명령 수정")
            return
        }
        var r = range
        var value = source
        let end = NSMaxRange(r)
        if value.isEmpty {
            // Removing a standalone directive should not leave a blank line.
            if (r.location == 0 || ns.character(at: r.location - 1) == 10) && end < ns.length
                && ns.character(at: end) == 10
            {
                r.length += 1
            }
        } else if value.hasPrefix("\\"), let c = value.last, c.isLetter && c.isASCII, end < ns.length,
            let scalar = UnicodeScalar(ns.character(at: end)),
            scalar.isASCII && CharacterSet.letters.contains(scalar)
        {
            // Separate a control word from the first letter of the following text.
            let syntax = Syntax.scan(value as NSString, custom)[0]?.1
            value += syntax?.flow == true ? "{}" : " "
        }
        if ns.substring(with: r) == value { return }
        let original = r.length > 0 ? style(r.location) : active
        window?.makeFirstResponder(self)
        editingMath = nil
        breakUndoCoalescing()
        let beforeLength = ns.length
        insertText(NSAttributedString(string: value, attributes: original.attrs), replacementRange: r)
        breakUndoCoalescing()
        undoManager?.setActionName(value.isEmpty ? "명령 삭제" : range.length == 0 ? "명령 삽입" : "명령 수정")
        if string.utf16.count == beforeLength - r.length + value.utf16.count {
            moveTo(r.location + value.utf16.count)
        }
        showCaret()
    }
    func removeCommand(_ range: NSRange) { changeCommand(range, to: "") }
    func handleCommandKey(_ code: UInt16, _ r: NSRange) -> Bool {
        guard editingMath == nil else { return false }
        if let current = selectedCommand {
            if code == 36 || code == 76 {
                if let k = tokens.firstIndex(where: { $0.range == current.range }) { editPrintedCommand(k) }
                else { openCommand?(current.range) }
                return true
            }
            if code == 53 {
                moveTo(current.end)
                return true
            }
            if code == 51 || code == 117 {
                removeCommand(current.range)
                return true
            }
        }
        guard r.length == 0, code == 51 || code == 117 else { return false }
        if code == 51 && joinListItem(at:r) { return true }
        if deleteAcrossBoundary(r.location, backwards: code == 51) { return true }
        if let target = tokens.first(where: { $0.latex != nil && (code == 51 ? $0.end : $0.start) == r.location }) {
            if target.latex?.boxEdge != nil {
                moveTo(code == 51 ? target.start : target.end)
                return true
            }
            if target.latex?.drawing != nil { moveTo(code == 51 ? target.start : target.end); return true }
            removeCommand(target.range)
            return true
        }
        if code == 51, let i = tokens.firstIndex(where: { $0.newline && $0.end == r.location }), i > 0,
            let cmd = tokens[i - 1].latex, cmd.verticalFlow || Syntax.lineEnds.contains(cmd.name)
        {
            removeCommand(tokens[i - 1].range)
            return true
        }
        return false
    }
}

extension Editor {
    @objc func insertPageBreak() {
        paper.finishCell()
        paper.changeCommand(NSRange(location: NSMaxRange(paper.selectedRange()), length: 0), to: "\\newpage")
    }
    @objc func toggleCommands(_ sender: NSMenuItem) {
        paper.showCommands.toggle()
        paper.reframe()
        sender.state = paper.showCommands ? .on : .off
        paper.needsDisplay = true
        window.invalidateCursorRects(for: paper)
    }
    func commandDialog(_ selected: NSRange) {
        let pair = paper.environmentPair(selected)
        let r =
            pair?.start.range ?? paper.framePair(selected)?.range ?? selected
        let doc = paper.string as NSString
        guard NSMaxRange(r) <= doc.length else { return }
        let source = doc.substring(with: r)
        guard r.length > 0 else { return }
        let drawing = paper.tokens.contains { $0.latex?.drawing == r }
        let a = NSAlert()
        a.messageText = "LaTeX 명령 편집"
        a.informativeText = "명령과 인수를 함께 편집하세요. 쪽 나눔과 간격 표시는 PDF에 인쇄되지 않습니다."
        let host = Panel(.clear)
        host.frame = CGRect(x: 0, y: 0, width: 520, height: 195)
        let (scroll, editor) = codeEditor(source, width: 520, height: 146)
        host.put(scroll, 0, 40, 520, 146)
        if pair != nil {
            a.messageText = "환경 편집"
            a.informativeText = "시작 명령을 바꾸면 끝 명령이 함께 바뀝니다. 환경을 해제해도 안쪽 본문과 표는 남습니다."
        }
        let note = host.put(label("", 12, .medium, accentInk), 0, 6, 510, 18)
        editor.identifier = NSUserInterfaceItemIdentifier("MuXCommand")
        a.accessoryView = host
        a.addButton(withTitle: "적용")
        a.addButton(withTitle: "취소")
        a.addButton(withTitle: pair == nil ? "삭제" : "환경 해제")
        func status() {
            let s = editor.string as NSString
            if let pair {
                let ok = paper.replacementName(editor.string, for: pair) != nil
                note.stringValue = ok ? "환경 시작" : "환경 확인"
                a.buttons.first?.isEnabled = ok
                return
            }
            let syntax = Syntax.scan(
                s, paper.custom, splitEnvironments: paper.selectedCommand?.latex?.listItem == true)[0]
            let valid = drawing || (syntax?.0 == s.length && s.length > 0)
            note.stringValue = valid ? (syntax?.1.shortTitle ?? "명령") : "명령 입력 중"
            a.buttons.first?.isEnabled = valid || s.length == 0
        }
        let observer = NotificationCenter.default.addObserver(
            forName: NSText.didChangeNotification, object: editor, queue: .main
        ) { _ in status() }
        defer { NotificationCenter.default.removeObserver(observer) }
        a.window.initialFirstResponder = editor
        status()
        let response = a.runModal()
        window.makeFirstResponder(paper)
        if response == .alertThirdButtonReturn {
            paper.removeCommand(r)
        } else if response == .alertFirstButtonReturn {
            paper.changeCommand(r, to: editor.string)
        }
    }
}
