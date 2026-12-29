import AppKit

// A source draft sits on top of the corresponding ink. It owns a separate
// undo stack and never feeds half-typed arguments into the typesetter.
final class CommandInput: NSTextView {
    weak var paper: Paper?
    var original = ""
    var apply: ((String) -> Bool)?
    var target = NSRange()
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            switch event.keyCode {
            case 53: finish(false); return
            case 36, 76:
                if event.modifierFlags.contains(.shift) { insertNewline(nil) }
                else { finish(true) }
                return
            default: break
            }
        }
        super.keyDown(with: event)
    }
    override func didChangeText() {
        super.didChangeText()
        enclosingScrollView?.layer?.borderColor = accentInk.cgColor
        sizeToText()
    }
    func sizeToText() {
        guard let scroll = enclosingScrollView, let layoutManager, let textContainer, let paper else { return }
        layoutManager.ensureLayout(for: textContainer)
        let height = ceil(layoutManager.usedRect(for: textContainer).height + 2 * textContainerInset.height + 2)
        scroll.frame.size.height = min(max(32, height), max(60, min(245, paper.visibleRect.height * 0.6)))
        scroll.scrollToVisible(scroll.bounds)
    }
    @discardableResult func finish(_ accept: Bool) -> Bool {
        guard let paper, paper.commandInput === self else { return true }
        if hasMarkedText() { unmarkText() }
        paper.commandInput = nil
        if accept && original != string {
            guard !string.contains(marker), !string.contains("\0"), apply?(string) == true else {
                paper.commandInput = self
                enclosingScrollView?.layer?.borderColor = NSColor.systemRed.cgColor
                toolTip = "명령과 인수를 확인하세요. Esc 키로 취소할 수 있습니다."
                window?.makeFirstResponder(self)
                NSSound.beep()
                return false
            }
        }
        apply = nil
        window?.makeFirstResponder(paper)
        enclosingScrollView?.removeFromSuperview()
        paper.selection()
        return true
    }
}

extension InlineCommand {
    var hasText: Bool { [.bold, .italic, .underline, .strike, .code, .color, .fill].contains(self) }
}

extension Paper {
    func showSource(_ source: String, over rect: CGRect, range: NSRange,
                    apply: @escaping (String) -> Bool) {
        guard commandInput == nil, let window, !rect.isEmpty else { return }
        editingMath = nil
        setSelectedRange(range)
        anchor = range.location
        let font = NSFont.monospacedSystemFont(ofSize: min(19, max(13, 11.5 * zoom)), weight: .regular)
        let textWidth = (source as NSString).size(withAttributes: [.font: font]).width
        let visible = visibleRect
        let width = min(max(176, ceil(textWidth + 51), rect.width + 12), max(176, visible.width - 18))
        let x = max(visible.minX + 6, min(rect.minX - 8, visible.maxX - width - 6))
        let y = max(2, min(rect.maxY - 30, rect.midY - 16))
        let scroll = NSScrollView(frame: CGRect(x: x, y: y, width: width, height: 32))
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.wantsLayer = true
        scroll.layer?.borderColor = accentInk.cgColor
        scroll.layer?.borderWidth = 1.25
        scroll.layer?.cornerRadius = 5
        scroll.backgroundColor = ink("F9F7FE")
        let field = CommandInput(frame: NSRect(origin: .zero, size: scroll.contentSize))
        field.paper = self
        field.target = range
        field.original = source
        field.apply = apply
        field.identifier = NSUserInterfaceItemIdentifier("InlineLaTeX")
        field.isRichText = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isAutomaticSpellingCorrectionEnabled = false
        field.isAutomaticTextCompletionEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.allowsUndo = true
        field.textContainerInset = NSSize(width: 3, height: 6)
        field.backgroundColor = scroll.backgroundColor
        field.textColor = dark
        field.font = font
        field.isVerticallyResizable = true
        field.autoresizingMask = [.width]
        field.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.containerSize = NSSize(width: scroll.contentSize.width, height: CGFloat.greatestFiniteMagnitude)
        field.textContainer?.widthTracksTextView = true
        field.string = source
        field.toolTip = "Return 적용   ·   Shift + Return 줄 바꿈   ·   Esc 취소"
        scroll.documentView = field
        commandInput = field
        selection()
        addSubview(scroll)
        field.sizeToText()
        window.makeFirstResponder(field)
        field.selectAll(nil)
    }

    func sourceRect(_ k: Int, at point: NSPoint?) -> CGRect {
        guard cells.indices.contains(k) else { return .zero }
        if let point, let rows = matchingLayout(k)?.displayRows[k],
           let line = rows.map(convertCell).first(where: { $0.contains(point) }) { return line }
        return convertCell(cells[k])
    }

    func editPrintedCommand(_ k: Int, at point: NSPoint? = nil) {
        guard tokens.indices.contains(k), let syntax = tokens[k].latex else { return }
        let t = tokens[k]
        let embedded = gutterMarks.first { $0.index == k && $0.embedded?.range == t.range }?.embedded
        let range = embedded?.body ?? syntax.drawing ?? t.range
        let rect = sourceRect(k, at: point)
        let name = syntax.flowAlias ?? syntax.name
        let invisible = syntax.listItem || syntax.edge != nil || syntax.boxEdge != nil
            || ["centering", "item", "label", "phantom", "hspace", "hfill", "hskip", "kern", "indent",
                "newline", "linebreak", "\\", "newpage", "vspace", "clearpage"].contains(name)
        if invisible || !cells.indices.contains(k) || cells[k].w < 0.5 {
            selectCommand(range)
            openCommand?(range)
            return
        }
        let source = (string as NSString).substring(with: range)
        showSource(source, over: rect, range: range) { [weak self] raw in
            guard let self, self.matchesSource(source, range) else { return false }
            self.changeCommand(range, to: raw)
            return true
        }
    }
    func matchesSource(_ original: String, _ range: NSRange) -> Bool {
        let text = string as NSString
        return NSMaxRange(range) <= text.length && text.substring(with: range) == original
    }

    func editFormattedText(_ command: InlineCommand, index k: Int) {
        let t = tokens[k]
        func sameRun(_ i: Int) -> Bool {
            guard tokens.indices.contains(i) else { return false }
            let a = tokens[i]
            return a.style == t.style && !a.isSource && !a.newline && a.block == nil && a.length > 0
        }
        var first = k, last = k
        while sameRun(first-1) { first -= 1 }
        while sameRun(last+1) { last += 1 }
        let range = NSUnionRange(tokens[first].range, tokens[last].range)
        let plain = (string as NSString).substring(with: range)
        var rect = convertCell(cells[k])
        for i in first...last where cells[i].page == cells[k].page && abs(cells[i].y - cells[k].y) < 1 {
            rect = rect.union(convertCell(cells[i]))
        }
        showSource(command.source(plain, style: t.style), over: rect, range: range) { [weak self] raw in
            guard let self, self.matchesSource(plain, range) else { return false }
            var base = t.style
            command.clear(&base)
            let value: NSAttributedString
            if let rich = RichCommand.read(raw, base: base, custom: self.custom) {
                value = rich
            } else if let (length, tag) = Syntax.scan(raw as NSString, self.custom)[0],
                      length == raw.utf16.count, ["textcolor", "colorbox"].contains(tag.name) {
                let reader = TeXImport(fragmentWith: self.custom)
                let parts = reader.inline(raw, base)
                guard reader.warnings.isEmpty else { return false }
                value = MuXDocument(runs: parts.map { Run($0.text, $0.style) }).attributed
            } else {
                value = NSAttributedString(string: raw, attributes: base.attrs)
            }
            self.replaceBoxText(range, value, selection: NSRange(location: range.location + value.length, length: 0),
                                name: "서식 명령 수정")
            return true
        }
    }

    func editObjectSource(_ action: ObjectCommand, at k: Int, rect: CGRect) {
        guard let block = tokens[k].block else { return }
        let range = tokens[k].range
        showSource(action.source(in: block), over: rect, range: range) { [weak self] raw in
            guard let self, self.tokens.indices.contains(k), self.tokens[k].block == block,
                  self.tokens[k].range == range else { return false }
            var updated = block
            if raw.isEmpty && action.kind == .caption {
                updated.setCaption([], action.part)
            } else if let changed = action.replacing(raw, in: block, project: self.projectFolder?()) {
                updated = changed
            } else { return false }
            if updated != block { self.replaceBlock(updated, at: range) }
            return true
        }
    }
}
