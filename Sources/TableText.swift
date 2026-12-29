import AppKit

// A cell's fill is independent from character highlighting. Older grids
// have no decorations dictionary and derive their header style as before.
struct CellRun: Codable, Equatable {
    var text: String
    var style: Style
}
struct Decoration: Codable, Equatable {
    var fill = ""
    var style: Style
    var runs: [CellRun]?
    var valid: Bool {
        (fill.isEmpty || fill.range(of: "^[A-Fa-f0-9]{6}$", options: .regularExpression) != nil) && style.valid
            && (runs?.allSatisfy { $0.style.valid } ?? true)
    }
}
extension NSEvent {
    var selectsDocument: Bool {
        keyCode == 0 && modifierFlags.intersection([.control, .command, .option, .shift]) == .control
    }
}
extension Grid {
    var entire: Span { Span(0, 0, values.count - 1, widths.count - 1) }
    func decoration(_ row: Int, _ col: Int) -> Decoration {
        decorations?["\(row):\(col)"] ?? Decoration(style: Style(size: 10, bold: row == 0))
    }
    func pieces(_ span: Span) -> [CellRun] {
        let d = decoration(span.r, span.c)
        let s = contents(span)
        if let runs = d.runs, runs.map(\.text).joined() == s { return runs }
        return [CellRun(text: s, style: d.style)]
    }
    mutating func update(_ span: Span, _ edit: (inout Decoration) -> Void) {
        if decorations == nil { decorations = [:] }
        for r in span.r...span.bottom {
            for c in span.c...span.right {
                var value = decoration(r, c)
                edit(&value)
                decorations?["\(r):\(c)"] = value
            }
        }
    }
    mutating func changeStyle(in span: Span, _ edit: (inout Style) -> Void) {
        update(span) { d in
            edit(&d.style)
            if var runs = d.runs {
                for i in runs.indices { edit(&runs[i].style) }
                d.runs = runs
            }
        }
    }
    mutating func setContent(_ runs: [CellRun], in span: Span) {
        let s = runs.map(\.text).joined()
        if s != contents(span) { set(s, in: span) }
        update(Span(span.r, span.c)) { d in
            d.runs = runs
            if let first = runs.first { d.style = first.style }
        }
    }
}

extension Paper {
    var cellInput: CellInput? { bandEditor?.active ?? subviews.compactMap { $0 as? CellInput }.first }
    func finishCell(_ accept: Bool = true) {
        guard commandInput?.finish(accept) != false else { return }
        guard let field = cellInput else { return }
        field.done(accept)
    }
    func startCell(_ initial: String? = nil) {
        finishCell()
        guard let k = selectedObject, let grid = activeGrid, let box = tableRect(k, grid, selectedSpan) else {
            return
        }
        let s = grid.region(selectedSpan.r, selectedSpan.c)
        guard s == selectedSpan else {
            NSSound.beep()
            return
        }
        let attributes = grid.decoration(s.r, s.c)
        let input = initial.map { [CellRun(text: $0, style: attributes.style)] } ?? grid.pieces(s)
        let field = inputField(box, fill: attributes.fill)
        let target = tokens[k].range
        field.onFinish = { [weak self] runs in
            guard let self, let runs, self.selectedRange() == target, runs != grid.pieces(s) else { return }
            self.changeGrid { $0.setContent(runs, in: s) }
        }
        mount(field, runs: input, fallback: attributes.style, selectAll: initial == nil)
    }
    func inputField(_ box: CGRect, fill: String = "") -> CellInput {
        let field = CellInput(
            frame: CGRect(x: box.minX, y: box.minY, width: max(85, box.width), height: max(42, box.height)))
        field.zoom = zoom
        field.isRichText = true
        field.drawsBackground = true
        field.backgroundColor = ink(fill.isEmpty ? "FFFFFF" : fill)
        field.textContainerInset = NSSize(width: 3, height: 6)
        field.isAutomaticDashSubstitutionEnabled = false
        field.isAutomaticQuoteSubstitutionEnabled = false
        field.isAutomaticTextReplacementEnabled = false
        field.isContinuousSpellCheckingEnabled = false
        field.isVerticallyResizable = true
        field.isHorizontallyResizable = false
        field.minSize = field.frame.size
        field.maxSize = NSSize(width: field.frame.width, height: 5000)
        field.textContainer?.widthTracksTextView = true
        field.allowsUndo = true
        field.wantsLayer = true
        field.layer?.borderWidth = 1.6
        field.layer?.borderColor = accentInk.cgColor
        return field
    }
    func mount(_ field: CellInput, runs input: [CellRun], fallback: Style, selectAll: Bool) {
        for run in input {
            field.textStorage?.append(NSAttributedString(string: run.text, attributes: field.attrs(run.style)))
        }
        addSubview(field)
        window?.makeFirstResponder(field)
        field.typingAttributes = field.attrs(input.first?.style ?? fallback)
        if selectAll {
            field.selectAll(nil)
        } else {
            field.setSelectedRange(NSRange(location: (field.string as NSString).length, length: 0))
        }
        field.refresh = { [weak self] in self?.selectionChanged?() }
        NotificationCenter.default.addObserver(
            field, selector: #selector(CellInput.changedSelection), name: NSTextView.didChangeSelectionNotification,
            object: field)
        selectionChanged?()
    }
}
class CellInput: NSTextView {
    override func rightMouseDown(with event: NSEvent) {
        if captionIndex == nil, let paper = superview as? Paper, paper.object?.grid != nil,
            let menu = menu(for: event)
        {
            NSMenu.popUpContextMenu(menu, with: event, for: paper)
        } else {
            super.rightMouseDown(with: event)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        if captionIndex == nil, let paper = superview as? Paper, paper.object?.grid != nil {
            paper.finishCell()
            return paper.objectMenu?()
        }
        return super.menu(for: event)
    }
    override func mouseDown(with event: NSEvent) {
        if event.clickCount == 2, let sub = captionIndex, let paper = superview as? Paper,
           let k = paper.selectedObject, let rect = paper.captionTargets(k).first(where: { $0.0 == sub })?.1 {
            done(true)
            paper.editObjectSource(ObjectCommand(kind: .caption, part: sub), at: k, rect: rect)
            return
        }
        super.mouseDown(with: event)
    }
    var captionIndex: Int?
    var captionDefaults: PageFormat?
    var zoom: CGFloat = 1
    var refresh: (() -> Void)?
    var onFinish: (([CellRun]?) -> Void)?
    private let localUndo = UndoManager()
    override var undoManager: UndoManager? { localUndo }
    func attrs(_ s: Style) -> [NSAttributedString.Key: Any] {
        var shown = s
        if let defaults = captionDefaults {
            if s.autoSize && s.relativeSize == nil {
                shown.size =
                    ["scriptsize": 8, "footnotesize": 9, "small": 10, "normalsize": 11, "large": 12, "Large": 14][
                        defaults.captionSize] ?? s.size
            }
            if s.autoFace {
                shown.fixFace(["rm": 0, "sf": 1, "tt": 7][defaults.captionFace] ?? 0)
                shown.bold = s.bold || defaults.captionBold
                shown.italic = s.italic || defaults.captionItalic
            }
            if s.captionAlignment != true,
                let alignment = PageFormat.capAlignments.firstIndex(of: defaults.captionAlign), alignment > 0
            {
                shown.align = alignment - 1
            }
        }
        var a = shown.attrs
        if s != shown { a[styleKey] = s.attrs[styleKey] }
        a[.font] = Typeface.preview(shown, size: CGFloat(shown.size) * zoom)
        let p = NSMutableParagraphStyle()
        p.alignment = [NSTextAlignment.left, .center, .right, .justified][shown.align]
        a[.paragraphStyle] = p
        return a
    }
    @objc func changedSelection() { refresh?() }
    override func insertText(_ input: Any, replacementRange supplied: NSRange) {
        let text = (input as? NSAttributedString)?.string ?? input as? String ?? ""
        let range = supplied.location == NSNotFound ? selectedRange() : supplied
        guard !hasMarkedText(), text.contains("}"), !text.contains(marker), NSMaxRange(range) <= string.utf16.count
        else {
            super.insertText(input, replacementRange: supplied)
            return
        }
        let old = string as NSString
        let value = old.replacingCharacters(in: range, with: text)
        let end = range.location + text.utf16.count
        let base = currentStyle
        let custom = (superview as? Paper)?.custom ?? Declarations()
        let parsed = MuXDocument(runs: [Run(value, base)]).tokens(custom: custom, splitBoxes: false)
        let changes = parsed.compactMap { token -> (NSRange, NSAttributedString)? in
            guard token.end > range.location, token.end <= end, let name = token.latex?.name,
                RichCommand.names.contains(name), !token.text.contains(marker),
                let replacement = RichCommand.read(token.text, base: base, custom: custom)
            else { return nil }
            return (token.range, replacement)
        }
        guard let first = changes.first else {
            super.insertText(input, replacementRange: supplied)
            return
        }
        let start = min(first.0.location, range.location)
        let next = NSMutableAttributedString(
            string: (value as NSString).substring(
                with: NSRange(location: start, length: end - start)), attributes: attrs(base))
        for (source, output) in changes.reversed() {
            let decorated = NSMutableAttributedString(attributedString: output)
            output.enumerateAttribute(styleKey, in: NSRange(location: 0, length: output.length)) { tag, span, _ in
                decorated.setAttributes(self.attrs(Style.read(tag)), range: span)
            }
            next.replaceCharacters(
                in: NSRange(location: source.location - start, length: source.length), with: decorated)
        }
        super.insertText(next, replacementRange: NSRange(location: start, length: NSMaxRange(range) - start))
        typingAttributes = attrs(base)
        refresh?()
    }
    var currentStyle: Style {
        let r = selectedRange()
        if r.length > 0, let store = textStorage, r.location < store.length {
            return Style.read(store.attribute(styleKey, at: r.location, effectiveRange: nil))
        }
        return Style.read(typingAttributes[styleKey])
    }
    func format(_ paragraph: Bool, _ f: (inout Style) -> Void) {
        guard let store = textStorage else { return }
        let original = selectedRange()
        let r = paragraph ? NSRange(location: 0, length: store.length) : original
        var s = currentStyle
        f(&s)
        if paragraph && captionIndex != nil { s.captionAlignment = true }
        if r.length > 0 && shouldChangeText(in: r, replacementString: nil) {
            var changes = [(NSRange, Style)]()
            store.enumerateAttribute(styleKey, in: r) { v, r, _ in
                var a = Style.read(v)
                f(&a)
                if paragraph && captionIndex != nil { a.captionAlignment = true }
                changes.append((r, a))
            }
            store.beginEditing()
            for (r, a) in changes {
                if self is BandField {
                    store.addAttributes(attrs(a), range: r)
                } else {
                    store.setAttributes(attrs(a), range: r)
                }
            }
            store.endEditing()
            didChangeText()
            setSelectedRange(original)
        }
        typingAttributes = attrs(s)
        refresh?()
    }
    override func paste(_ sender: Any?) {
        if let s = NSPasteboard.general.string(forType: .string) {
            insertText(s, replacementRange: selectedRange())
        }
    }
    override func keyDown(with event: NSEvent) {
        if !hasMarkedText() {
            if event.clipboardShortcut(in: self) { return }
            if event.selectsDocument, let p = superview as? Paper {
                p.selectAll(nil)
                return
            }
            if event.keyCode == 53 {
                done(false)
                return
            }
            if (event.keyCode == 36 || event.keyCode == 76) && event.modifierFlags.contains(.command) {
                done(true)
                return
            }
            if captionIndex == nil, event.keyCode == 48, let p = superview as? Paper, let g = p.activeGrid {
                let s = p.selectedSpan
                let all = g.values.indices.flatMap { r in g.widths.indices.map { c in g.region(r, c) } }.reduce(
                    into: [Span]()
                ) { if !$0.contains($1) { $0.append($1) } }
                let i = (all.firstIndex(of: s) ?? 0) + (event.modifierFlags.contains(.shift) ? -1 : 1)
                done(true)
                if all.indices.contains(i) {
                    p.selectedSpan = all[i]
                    p.startCell()
                }
                return
            }
        }
        super.keyDown(with: event)
    }
    func done(_ accept: Bool) {
        guard let finish = onFinish else { return }
        onFinish = nil
        refresh = nil
        let parent = superview as? Paper
        if hasMarkedText() { unmarkText() }
        let a = attributedString()
        let ns = a.string as NSString
        var runs = [CellRun]()
        a.enumerateAttribute(styleKey, in: NSRange(location: 0, length: a.length)) { v, r, _ in
            runs.append(CellRun(text: ns.substring(with: r), style: Style.read(v)))
        }
        if window?.firstResponder === self { window?.makeFirstResponder(parent) }
        removeFromSuperview()
        finish(accept ? runs : nil)
        parent?.selectionChanged?()
    }
}
