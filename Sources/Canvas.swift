import AppKit

// NSTextView owns UTF-16 text, marked text (IME), selection and undo. Its
// TextKit geometry is deliberately not used for displaying or hit-testing.
final class Paper: NSTextView {
    var openBand: ((Int, Bool, NSPoint) -> Void)?
    private let documentUndo = UndoManager()
    override var undoManager: UndoManager? { documentUndo }
    var openDocuments: (([URL]) -> Void)?
    var projectFolder: (() -> URL?)?
    func droppedDocuments(_ board: NSPasteboard) -> [URL] {
        let urls = (board.pasteboardItems ?? []).compactMap { item -> URL? in
            guard let raw = item.string(forType:.fileURL), let url = URL(string:raw),
                url.isFileURL, ["tex","mux"].contains(url.pathExtension.lowercased()) else { return nil }
            return url
        }
        return urls.count == board.pasteboardItems?.count ? urls : []
    }
    override func draggingEntered(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedDocuments(sender.draggingPasteboard).isEmpty ? super.draggingEntered(sender) : .copy
    }
    override func draggingUpdated(_ sender: NSDraggingInfo) -> NSDragOperation {
        droppedDocuments(sender.draggingPasteboard).isEmpty ? super.draggingUpdated(sender) : .copy
    }
    override func prepareForDragOperation(_ sender: NSDraggingInfo) -> Bool {
        !droppedDocuments(sender.draggingPasteboard).isEmpty || super.prepareForDragOperation(sender)
    }
    override func performDragOperation(_ sender: NSDraggingInfo) -> Bool {
        let urls = droppedDocuments(sender.draggingPasteboard)
        if urls.isEmpty { return super.performDragOperation(sender) }
        DispatchQueue.main.async { [weak self] in self?.openDocuments?(urls) }
        return true
    }
    var custom = Declarations()
    var picks = [NSRange]()
    var objectBoard = NSPasteboard.general
    var pastedChange = -1
    var pasteStep = 0
    var picking = false
    var selectionDrag: SelectionDrag?
    var dragAction: DragAction?
    var dragPreview: Block?
    var boxResize: BoxResize?
    var boxMove: MovingBox?
    var objectMenu: (() -> NSMenu?)?
    var selectedSpan = Span(0, 0)
    private var wholeSelection = false
    var photoIndex = 0
    var editCaption: (() -> Void)?
    var changed: (() -> Void)?
    var selectionChanged: (() -> Void)?
    var twoColumns = false
    var captionDefaults = PageFormat()
    var zoom: CGFloat = 1.2
    var layoutPDF: Layout?
    var hoverBlock: Int?
    var objectAreas = [NSTrackingArea]()
    var rasters = [Int: CGImage]()
    var pages = [CGRect]()
    var showCommands = true
    var openCommand: ((NSRange) -> Void)?
    var openObjectCommand: ((ObjectCommand,NSRange) -> Void)?
    var openInlineCommand: ((InlineCommand,NSRange) -> Void)?
    var openBoxCommand: ((EnvironmentPair) -> Void)?
    var gutterMarks = [GutterMark]()
    var commandIndices = [Int]()
    var listScopes = [ListScope]()
    var boxGroups = [BoxGroup]()
    var tokens = [Token]() {
        didSet {
            gutterMarks = GutterMark.collect(tokens, custom: custom)
            commandIndices = tokens.indices.filter { tokens[$0].latex != nil }
            listScopes = ListScope.collect(tokens, commandIndices)
            boxGroups = BoxGroup.collect(tokens, commandIndices)
        }
    }
    var cells = [Cell]()
    weak var commandInput: CommandInput?
    var editingMath: Int?
    var anchor = 0
    var blink = true
    var masks = [Cell]()
    var shiftedLine: (clip: Cell, offset: CGFloat)?
    var draft = [Int]()
    var reflowing = false
    var waitingForCaret = false
    var normal = Style()
    private var draftCache = [Style: [NSAttributedString.Key: Any]]()
    func attributes(_ style: Style) -> [NSAttributedString.Key: Any] {
        if let a = draftCache[style] { return a }
        if draftCache.count > 200 { draftCache.removeAll() }
        let a = style.attrs
        draftCache[style] = a
        return a
    }
    var cursorTimer: Timer?

    override var isOpaque: Bool { true }
    func setup() {
        isRichText = true
        drawsBackground = false
        insertionPointColor = .clear
        allowsUndo = true
        usesFontPanel = false
        usesRuler = false
        usesFindBar = false
        isAutomaticQuoteSubstitutionEnabled = false
        isAutomaticDashSubstitutionEnabled = false
        isAutomaticTextReplacementEnabled = false
        isAutomaticSpellingCorrectionEnabled = false
        isContinuousSpellCheckingEnabled = false
        isHorizontallyResizable = false
        isVerticallyResizable = false
        minSize = .zero
        maxSize = CGSize(width: 1e7, height: 1e7)
        textContainer?.widthTracksTextView = true
        typingAttributes = normal.attrs
        NotificationCenter.default.addObserver(
            self, selector: #selector(selection), name: NSTextView.didChangeSelectionNotification, object: self)
        cursorTimer = Timer.scheduledTimer(withTimeInterval: 0.54, repeats: true) { [weak self] _ in
            guard let self, self.selectedRange().length == 0, self.window?.firstResponder === self else { return }
            self.blink.toggle()
            self.setNeedsDisplay(self.caret(self.selectedRange().location).insetBy(dx: -3, dy: -3))
        }
    }
    var active: Style {
        if let field = cellInput { return field.currentStyle }
        if let g = activeGrid { return g.decoration(selectedSpan.r, selectedSpan.c).style }
        let r = selectedRange()
        if r.length == 0 { return Style.read(typingAttributes[styleKey]) }
        if let storage = textStorage, storage.attribute(objectKey, at: r.location, effectiveRange: nil) != nil {
            var first = r.location
            storage.enumerateAttribute(objectKey, in: r) { value, part, stop in
                if value == nil {
                    first = part.location
                    stop.pointee = true
                }
            }
            return style(first)
        }
        return style(r.location)
    }
    func style(_ index: Int) -> Style {
        guard let storage = textStorage, storage.length > 0 else { return normal }
        return Style.read(
            storage.attribute(styleKey, at: max(0, min(index, storage.length - 1)), effectiveRange: nil))
    }
    override func selectAll(_ sender: Any?) {
        finishCell()
        window?.makeFirstResponder(self)
        picks = []
        super.selectAll(sender)
        wholeSelection = true
        if let grid = object?.grid { selectedSpan = grid.entire }
        selection()
    }
    @objc func selection() {
        if let focus = picks.last, selectedRange() != focus && activeTextBox?.range != focus { picks = [] }
        if selectedRange() != NSRange(location: 0, length: textStorage?.length ?? 0) { wholeSelection = false }
        blink = true
        needsDisplay = true
        selectionChanged?()
    }
    override func unmarkText() {
        let wasMarked = hasMarkedText()
        super.unmarkText()
        if wasMarked { changed?() }
    }
    override func didChangeText() {
        picks = []
        super.didChangeText()
        waitingForCaret = true
        changed?()
    }
    override func scrollRangeToVisible(_ range: NSRange) {}
    override func drawInsertionPoint(in rect: NSRect, color: NSColor, turnedOn flag: Bool) {}
    func rebuildTracking() {
        for area in objectAreas { removeTrackingArea(area) }
        objectAreas.removeAll()
        for k in tokens.indices where tokens[k].block != nil && matchingLayout(k) != nil {
            for rect in blockAreas(k) {
                let area = NSTrackingArea(
                    rect: rect.union(grip(rect)), options: [.mouseEnteredAndExited, .activeInKeyWindow],
                    owner: self,
                    userInfo: ["block": k])
                addTrackingArea(area)
                objectAreas.append(area)
            }
        }
    }
    override func mouseEntered(with event: NSEvent) {
        if let k = event.trackingArea?.userInfo?["block"] as? Int {
            hoverBlock = k
            needsDisplay = true
        } else {
            super.mouseEntered(with: event)
        }
    }
    override func mouseExited(with event: NSEvent) {
        if let k = event.trackingArea?.userInfo?["block"] as? Int {
            if hoverBlock == k {
                hoverBlock = nil
                needsDisplay = true
            }
        } else {
            super.mouseExited(with: event)
        }
    }
    override func resetCursorRects() {
        addCursorRect(visibleRect, cursor: .iBeam)
        objectCursors()
        for (_, rect) in measuredBoxes() {
            addCursorRect(grip(rect), cursor: .openHand)
            for edge in boxMoveEdges(rect) { addCursorRect(edge, cursor: .openHand) }
            addCursorRect(handle(rect), cursor: .crosshair)
        }
        for (_, rect, _) in commandBadges() { addCursorRect(rect, cursor: .pointingHand) }
    }
    override func insertText(_ insertString: Any, replacementRange: NSRange) {
        if insertEditableText(insertString, replacing: replacementRange) { return }
        super.insertText(insertString, replacementRange: replacementRange)
    }
    override func validateMenuItem(_ item: NSMenuItem) -> Bool {
        if item.action == #selector(NSText.copy(_:)) || item.action == #selector(NSText.cut(_:)) {
            if !picked.isEmpty { return true }
        }
        return super.validateMenuItem(item)
    }
    override func copy(_ sender: Any?) {
        if !copyObjects(cut: false) { super.copy(sender) }
    }
    override func cut(_ sender: Any?) {
        if !copyObjects(cut: true) { super.cut(sender) }
    }
    override func paste(_ sender: Any?) {
        if pasteObjects() { return }
        if let s = NSPasteboard.general.string(forType: .string) {
            insertText(s.replacingOccurrences(of: "\r\n", with: "\n"), replacementRange: selectedRange())
        }
    }
    func reframe() {
        guard !reflowing, let scroll = enclosingScrollView else { return }
        reflowing = true
        defer { reflowing = false }
        let viewport = scroll.contentSize
        let oldPages = pages
        let sizes = layoutPDF?.sizes ?? [CGSize(width: 595.28, height: 841.89)]
        var y: CGFloat = 24
        let margin = CGFloat(layoutPDF?.metrics?.left ?? 24) * 72 / 25.4 * zoom
        let gutter: CGFloat = showCommands && !gutterMarks.isEmpty ? max(22, 196 - margin) : 22
        let width = max(viewport.width, ceil((sizes.map(\.width).max() ?? 595) * zoom) + 2 * gutter)
        pages = sizes.map { size in
            let w = size.width * zoom
            let h = size.height * zoom
            defer { y += h + 24 }
            return CGRect(x: floor((width - w) / 2), y: y, width: w, height: h)
        }
        let target = CGSize(width: width, height: max(ceil(y), viewport.height))
        if frame.size != target { setFrameSize(target) }
        if oldPages != pages {
            rebuildTracking()
            if let band = bandEditor, pages.indices.contains(band.model.page),
                oldPages.indices.contains(band.model.page)
            {
                let p = band.model.page
                band.frame.origin.x += pages[p].minX - oldPages[p].minX
                band.frame.origin.y += pages[p].minY - oldPages[p].minY
            }
        }
        needsDisplay = true
    }
    func commit(_ result: Layout) {
        rasters.removeAll()
        layoutPDF = result
        if let m = result.metrics { twoColumns = m.columns == 2 }
        tokens = result.tokens
        cells = result.cells
        masks = []
        draft = []
        shiftedLine = nil
        reframe()
        hoverBlock = nil
        rebuildTracking()
        window?.invalidateCursorRects(for: self)
        if waitingForCaret {
            showCaret()
            waitingForCaret = false
        }
    }
    // Keep unmodified PDF content visible while XeTeX runs. Only the modified
    // span and the remainder of its line get a temporary local drawing.
    func provisional(_ next: [Token]) {
        tokens = next
        let old = layoutPDF?.tokens ?? []
        let positions = layoutPDF?.cells ?? []
        // Object edits need a new PDF. Keep the last image/table on the page
        // until the new positions are available, instead of flashing text.
        if old.count == next.count
            && zip(old, next).allSatisfy({ a, b in
                (a.block != nil && b.block != nil) || a == b
            })
        {
            cells = positions
            masks = []
            draft = []
            shiftedLine = nil
            needsDisplay = true
            return
        }
        // A font change may span many pages. Keep the measured page, line,
        // formula and object positions until the new PDF is available.
        if old.count == next.count
            && zip(old, next).allSatisfy({ a, b in
                a.text == b.text && a.latex == b.latex && a.math == b.math && (a.block == nil) == (b.block == nil)
            })
        {
            cells = positions
            shiftedLine = nil
            draft = next.indices.filter { i in
                let t = next[i]
                return t.style != old[i].style && t.block == nil && !t.isSource && !t.newline && !t.space
                    && t.length > 0
            }
            masks = draft.map { positions[$0] }
            needsDisplay = true
            return
        }
        var p = 0
        var a = old.count
        var b = next.count
        // Editing one label changes all subsequent absolute path offsets.
        // Keep those unchanged paths in the PDF while drawing the draft.
        func sameInk(_ lhs: Token, _ rhs: Token) -> Bool {
            lhs.text == rhs.text && lhs.style == rhs.style && lhs.math == rhs.math && lhs.block == rhs.block
                && (lhs.latex == rhs.latex || (lhs.latex?.drawing != nil && rhs.latex?.drawing != nil))
        }
        while p < min(a, b) && sameInk(old[p], next[p]) { p += 1 }
        while a > p && b > p && sameInk(old[a - 1], next[b - 1])
        {
            a -= 1
            b -= 1
        }
        shiftedLine = nil
        masks = Array(positions[p..<a])
        cells = Array(positions.prefix(p))
        draft = []
        var pos =
            p < positions.count ? positions[p] : (positions.last ?? Cell(page: 0, x: 74, y: 85, w: 0, h: 12, d: 3))
        if p == positions.count && p > 0 { pos.x += pos.w }
        let margin = positions.first?.x ?? 74
        if p > 0 && next[p - 1].newline && p == positions.count {
            pos.x = margin
            pos.y += 19
        }
        for j in p..<b {
            let t = next[j]
            let size = CGFloat(t.style.size)
            if t.latex?.listItem == true && t.latex?.name == "item" {
                pos.x = max(pos.x, margin + 19)
            }
            let w = t.newline ? 0 : (t.draftText as NSString).size(withAttributes: attributes(t.style)).width
            if pos.x + w > (layoutPDF?.sizes[pos.page].width ?? 595) - 30 && pos.x > margin {
                pos.x = margin
                pos.y += 1.55 * size
            }
            pos.w = w
            pos.h = size * 0.94
            pos.d = size * 0.29
            cells.append(pos)
            draft.append(j)
            pos.x += w
            if t.newline {
                pos.x = margin
                pos.y += size * 1.55
            }
        }
        // Move the still-valid PDF strip following the insertion. This keeps
        // complex equations in that line typeset during ordinary text edits.
        if a < positions.count && positions[a].page == pos.page && abs(positions[a].y - pos.y) < 0.2 {
            let line = positions[a]
            let delta = pos.x - line.x
            var clip = line
            while a < positions.count && line.page == positions[a].page && abs(positions[a].y - line.y) < 0.2
                && old[a].latex?.drawing == nil {
                var c = positions[a]
                masks.append(c)
                clip.w = max(clip.w, c.x + c.w - line.x)
                clip.h = max(clip.h, c.h)
                clip.d = max(clip.d, c.d)
                c.x += delta
                cells.append(c)
                a += 1
            }
            if cells.count > b {
                clip.x += delta
                shiftedLine = (clip, delta)
            }
        }
        cells += positions.dropFirst(a)
        needsDisplay = true
        blink = true
        if waitingForCaret { showCaret() }
    }
    func convertCell(_ c: Cell) -> CGRect {
        guard pages.indices.contains(c.page) else { return .zero }
        let r = c.rect
        let origin = pages[c.page].origin
        return CGRect(
            x: origin.x + r.minX * zoom, y: origin.y + r.minY * zoom, width: r.width * zoom, height: r.height * zoom
        )
    }
    func caret(_ index: Int) -> CGRect {
        guard !cells.isEmpty else { return .zero }
        let k = tokens.firstIndex { $0.start >= index || $0.end > index } ?? (cells.count - 1)
        var r = convertCell(cells[k])
        if tokens[k].block != nil { r.size.height = 18 * zoom }
        if index > tokens[k].start { r.origin.x = r.maxX }
        r.size.width = 1.6
        if r.height > 34 * zoom && tokens[k].math > 0 {
            r.origin.y += (r.height - 18 * zoom) / 2
            r.size.height = 18 * zoom
        }
        return r
    }
    func showCaret() {
        if let k = selectedObject, object?.inText == true, cells.indices.contains(k) {
            if let g = object?.grid, let cell = tableRect(k, g, selectedSpan) {
                if !visibleRect.intersects(cell) { scrollToVisible(cell.insetBy(dx: -12, dy: -12)) }
                return
            }
            if blockAreas(k).contains(where: { visibleRect.intersects($0) }) { return }
        }
        let rect = caret(selectedRange().location).insetBy(dx: -12, dy: -22)
        if !visibleRect.contains(rect) { scrollToVisible(rect) }
    }
    override func draw(_ dirtyRect: NSRect) {
        ink("EAE7F2").setFill()
        dirtyRect.fill()
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        for (j, page) in pages.enumerated() where page.insetBy(dx: -12, dy: -12).intersects(dirtyRect) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: -2), blur: 8, color: ink("271D3C", 0.14).cgColor)
            ctx.setFillColor(NSColor.white.cgColor)
            ctx.fill(page)
            ctx.restoreGState()
            paintPage(j, ctx)
        }
        NSColor.white.setFill()
        for c in masks where convertCell(c).intersects(dirtyRect) { convertCell(c).insetBy(dx: -0.2, dy: 0).fill() }
        if let (clip, delta) = shiftedLine {
            ctx.saveGState()
            ctx.clip(to: pages[clip.page].intersection(convertCell(clip)))
            ctx.translateBy(x: delta * zoom, y: 0)
            paintPage(clip.page, ctx)
            ctx.restoreGState()
        }
        for i in draft {
            let t = tokens[i]
            let r = convertCell(cells[i])
            if t.latex?.listItem == true && t.latex?.name == "item",
                let list = listScopes.first(where: { $0.items.contains(i) }),
                let order = list.items.firstIndex(of:i) {
                let tag = tokens[list.start].latex?.name == "itemize" ? "•" : "\(order+1)."
                (tag as NSString).draw(at:CGPoint(x:r.minX-17*zoom,y:r.minY),
                    withAttributes:[.foregroundColor:ink(t.style.color),.font:NSFont.systemFont(ofSize:CGFloat(t.style.size)*zoom)])
                continue
            }
            guard !t.newline, !t.text.isEmpty, dirtyRect.intersects(r) else { continue }
            ctx.saveGState()
            ctx.translateBy(x: r.minX, y: r.minY)
            ctx.scaleBy(x: zoom, y: zoom)
            var attrs = attributes(t.style)
            if t.isSource { attrs[.foregroundColor] = accentInk }
            (t.draftText as NSString).draw(at: .zero, withAttributes: attrs)
            ctx.restoreGState()
        }
        drawCommands(dirtyRect)
        if commandInput != nil { return }
        if picks.count > 1 {
            drawPicked()
            return
        }
        drawTextBox()
        let sel = selectedRange()
        let marked = markedRange()
        if let k = hoverBlock, k != selectedObject, cells.indices.contains(k), tokens[k].block != nil,
            matchingLayout(k) != nil
        {
            for frame in blockAreas(k) { drawGrip(frame) }
        }
        if selectedObject != nil {
            drawObject()
            return
        }
        if sel.length > 0 || marked.length > 0 {
            for (i, t) in tokens.enumerated() {
                let r = convertCell(cells[i])
                if sel.length > 0 && t.end > sel.location && t.start < NSMaxRange(sel) {
                    ink("8865C7", 0.24).setFill()
                    r.fill()
                    if t.latex != nil, let rows = matchingLayout(i)?.displayRows[i] {
                        for row in rows.dropFirst() where pages.indices.contains(row.page) {
                            convertCell(row).fill()
                        }
                    }
                }
                if marked.length > 0 && t.end > marked.location && t.start < NSMaxRange(marked) {
                    accentInk.setFill()
                    CGRect(x: r.minX, y: r.maxY, width: r.width, height: 1.5).fill()
                }
            }
        } else if blink && window?.firstResponder === self && window?.isKeyWindow == true {
            accentInk.setFill()
            caret(sel.location).fill()
        }
    }
    func hit(_ point: NSPoint) -> (Int, Int) {
        if let layoutPDF {
            for (i, rows) in layoutPDF.displayRows
            where tokens.indices.contains(i) && tokens[i] == layoutPDF.tokens[i] {
                for c in rows where pages.indices.contains(c.page) {
                    let r = convertCell(c)
                    if r.contains(point) { return (point.x < r.midX ? tokens[i].start : tokens[i].end, i) }
                }
            }
        }
        let insideBox = measuredBoxes().first { $0.1.contains(point) }?.0
        var best: CGFloat = .greatestFiniteMagnitude
        var idx = 0
        var token = 0
        for (i, c) in cells.enumerated() {
            if let insideBox, tokens[i].start < insideBox.start.end || tokens[i].start >= insideBox.end.start {
                continue
            }
            if tokens[i].latex != nil && c.w == 0 { continue }
            let r = convertCell(c)
            let dx = max(0, r.minX - point.x, point.x - r.maxX)
            let dy = max(0, r.minY - point.y, point.y - r.maxY)
            let outside = twoColumns && dx > 22 * zoom ? dx * dx * 100 : 0
            let pathPenalty: CGFloat = tokens[i].latex?.drawing != nil ? 2 : 0
            let score = dx * dx + 10000 * dy * dy + abs(r.midY - point.y) * 0.01 + outside + pathPenalty
            if score < best {
                best = score
                token = i
                idx = point.x < r.midX || tokens[i].newline ? tokens[i].start : tokens[i].end
            }
        }
        return (idx, token)
    }
    override func firstRect(forCharacterRange range: NSRange, actualRange: NSRangePointer?) -> NSRect {
        actualRange?.pointee = range
        return window?.convertToScreen(convert(caret(range.location), to: nil)) ?? .zero
    }
    override func characterIndex(for point: NSPoint) -> Int {
        guard let window else { return 0 }
        return hit(convert(window.convertPoint(fromScreen: point), from: nil)).0
    }
    func moveTo(_ p: Int, extend: Bool = false) {
        picks = []
        let m = min(max(0, p), textStorage?.length ?? 0)
        if !extend { anchor = m }
        anchor = min(anchor, textStorage?.length ?? 0)
        setSelectedRange(NSRange(location: min(anchor, m), length: abs(anchor - m)))
        if m == anchor {
            let before = (string as NSString)
            let useNext =
                m == 0 || tokens.contains { $0.end == m && $0.latex?.boxEdge == .start }
                || (m <= before.length && before.character(at: m - 1) == 10 && m < before.length)
            typingAttributes = style(useNext ? m : m - 1).attrs
        }
        selection()
    }
    override func rightMouseDown(with event: NSEvent) {
        if let menu = contextMenu(at: convert(event.locationInWindow, from: nil)) {
            NSMenu.popUpContextMenu(menu, with: event, for: self)
        } else {
            super.rightMouseDown(with: event)
        }
    }
    override func menu(for event: NSEvent) -> NSMenu? {
        contextMenu(at: convert(event.locationInWindow, from: nil)) ?? super.menu(for: event)
    }
    override func mouseDown(with event: NSEvent) {
        wholeSelection = false
        guard commandInput?.finish(true) != false else { return }
        finishCell()
        window?.makeFirstResponder(self)
        if hasMarkedText() { unmarkText() }
        let point = convert(event.locationInWindow, from: nil)
        picking = false
        if !event.modifierFlags.intersection([.shift, .command]).isEmpty,
            let item = itemAt(point), event.modifierFlags.contains(.command) || picked != [item] || picks.count > 1
        {
            dragAction = nil
            dragPreview = nil
            picking = true
            togglePick(item)
            return
        }
        if startSelectionDrag(point) { return }
        picks = []
        if let pair = activeTextBox,
            let rect = measuredBoxes().first(where: { $0.0.range == pair.range && grip($0.1).contains(point) })?.1
        {
            startBoxMove(point, pair, rect)
            return
        }
        if let (_, _, mark) = commandBadges().first(where: { $0.1.contains(point) }) {
            selectMark(mark, edit:event.clickCount >= 2)
            return
        }
        if objectMouse(point, event) || textBoxMouse(point, event) { return }
        if clickedBand(point, event.clickCount) { return }
        let (i, k) = hit(point)
        guard tokens.indices.contains(k) else { return }
        let token = tokens[k]
        if event.clickCount == 2 && token.latex != nil {
            editPrintedCommand(k, at: point)
            return
        }
        if event.clickCount == 2 && token.isSource {
            editingMath = token.start
            setSelectedRange(NSRange(location: token.start + token.math, length: token.length - 2 * token.math))
            anchor = token.start + token.math
            changed?()
            return
        }
        if event.clickCount >= 2 {
            if event.clickCount == 2 && !token.newline && !token.space,
                let command = InlineCommand.commands(for: token.style).first(where: \.hasText) {
                editFormattedText(command, index: k)
                return
            }
            let text = string as NSString
            let r = NSRange(location: min(token.start, text.length), length: 0)
            let selected =
                event.clickCount >= 3
                ? text.paragraphRange(for: r) : selectionRange(forProposedRange: r, granularity: .selectByWord)
            setSelectedRange(selected)
            anchor = selected.location
        } else {
            moveTo(i, extend: event.modifierFlags.contains(.shift))
        }
        if editingMath != nil { finishMathIfOutside() }
    }
    func finishMathIfOutside() {
        guard let start = editingMath, let storage = textStorage else { return }
        let i = selectedRange().location
        if let t = MuXDocument.capture(storage, Settings()).tokens(custom: custom).first(where: {
            $0.start == start && $0.isSource
        }),
            i > start && i < t.end
        {
            return
        }
        editingMath = nil
        changed?()
    }
    override func mouseDragged(with event: NSEvent) {
        if picking { return }
        if selectionDrag != nil {
            autoscroll(with: event)
            dragSelection(to: convert(event.locationInWindow, from: nil))
            return
        }
        if boxMove != nil {
            autoscroll(with: event)
            moveBox(to: convert(event.locationInWindow, from: nil))
            return
        }
        if boxResize != nil {
            resizeBox(to: convert(event.locationInWindow, from: nil))
            return
        }
        if case .place = dragAction { autoscroll(with: event) }
        if objectDrag(convert(event.locationInWindow, from: nil)) { return }
        autoscroll(with: event)
        moveTo(hit(convert(event.locationInWindow, from: nil)).0, extend: true)
    }
    override func mouseUp(with event: NSEvent) {
        if picking {
            picking = false
            return
        }
        if selectionDrag != nil {
            finishSelectionDrag()
            return
        }
        if boxMove != nil {
            finishBoxMove()
            return
        }
        if let drag = boxResize {
            boxResize = nil
            updateBox(drag.pair, drag.proposed)
            needsDisplay = true
            return
        }
        objectUp()
    }
    override func performKeyEquivalent(with event: NSEvent) -> Bool {
        if window?.firstResponder === self, event.clipboardShortcut(in: self) { return true }
        return super.performKeyEquivalent(with: event)
    }
    override func keyDown(with event: NSEvent) {
        if hasMarkedText() {
            super.keyDown(with: event)
            return
        }
        if event.clipboardShortcut(in: self) { return }
        if picks.count == 1, let pair = activeTextBox, picks[0] == pair.range {
            if event.keyCode == 51 || event.keyCode == 117 {
                deletePicked()
                return
            }
            if event.keyCode == 53 {
                moveTo(pair.end.end)
                return
            }
            picks = []
        }
        if picks.count > 1 {
            selectionDrag = nil
            if event.keyCode == 51 || event.keyCode == 117 {
                deletePicked()
                return
            }
            if event.keyCode == 53 {
                moveTo(NSMaxRange(selectedRange()))
                return
            }
            if !event.selectsDocument { return }
        }
        if event.selectsDocument {
            selectAll(nil)
            return
        }
        let r = selectedRange()
        let code = event.keyCode
        let shift = event.modifierFlags.contains(.shift)
        let modified = !event.modifierFlags.intersection([.command, .option, .control]).isEmpty
        if !modified && !shift && handleCommandKey(code, r) { return }
        if object == nil && editingMath == nil && code == 36 && !modified && !shift && r.length == 0
            && listKind != nil
        {
            listReturn()
            return
        }
        if object != nil && !modified {
            if (123...126).contains(code) {
                nudge(code, shift ? 10 : 1)
                return
            }
            if code == 53 {
                moveTo(NSMaxRange(r))
                return
            }
            if code == 36 {
                if activeGrid != nil { startCell() } else { editCaption?() }
                return
            }
            if code != 51 && code != 117 && !(123...126).contains(code) {
                if activeGrid != nil {
                    startCell()
                    (window?.firstResponder as? NSTextView).flatMap { if $0 !== self { $0.keyDown(with: event) } }
                } else {
                    moveTo(NSMaxRange(r))
                    super.keyDown(with: event)
                }
                return
            }
        }
        if editingMath != nil && (code == 53 || (code == 36 && !shift)) {
            if let t = MuXDocument.capture(attributedString(), Settings()).tokens(custom: custom).first(where: {
                $0.start == editingMath && $0.isSource
            }) {
                moveTo(t.end)
            }
            editingMath = nil
            changed?()
            return
        }
        if !modified && (123...126).contains(code) && !tokens.isEmpty {
            if r.length == 0 { anchor = r.location }
            let cursor = r.location == anchor ? NSMaxRange(r) : r.location
            var target = cursor
            if code == 123 || code == 124 {
                if r.length > 0 && !shift {
                    target = code == 123 ? r.location : NSMaxRange(r)
                } else if code == 123 {
                    target = tokens.last(where: { $0.start < cursor })?.start ?? 0
                } else {
                    target = tokens.first(where: { $0.end > cursor })?.end ?? cursor
                }
            } else {
                let rect = caret(cursor)
                let dir: CGFloat = code == 125 ? 1 : -1
                let choices = cells.map(convertCell).filter { ($0.midY - rect.midY) * dir > rect.height * 0.55 }
                if let next = choices.min(by: { abs($0.midY - rect.midY) < abs($1.midY - rect.midY) }) {
                    target = hit(NSPoint(x: rect.minX, y: next.midY)).0
                }
            }
            moveTo(target, extend: shift)
            finishMathIfOutside()
            showCaret()
            return
        }
        if !modified && r.length == 0 && (code == 51 || code == 117),
            let t = tokens.first(where: { $0.isSource && (code == 51 ? $0.end : $0.start) == r.location })
        {
            setSelectedRange(NSRange(location: t.start, length: t.length))
        }
        super.keyDown(with: event)
        if editingMath != nil && !hasMarkedText() && selectedRange().location <= (editingMath ?? -1) {
            finishMathIfOutside()
        }
    }
    func format(paragraph: Bool = false, _ edit: (inout Style) -> Void) {
        if let field = cellInput {
            field.format(paragraph, edit)
            return
        }
        if activeGrid != nil && (!wholeSelection || paragraph) {
            let span = selectedSpan
            changeGrid { $0.changeStyle(in: span, edit) }
            return
        }
        guard let storage = textStorage else { return }
        let selection = selectedRange()
        var s = active
        edit(&s)
        var range = selection
        if paragraph { range = (string as NSString).paragraphRange(for: range) }
        if range.length > 0 {
            breakUndoCoalescing()
            guard shouldChangeText(in: range, replacementString: nil) else { return }
            var changes = [(NSRange, [NSAttributedString.Key: Any])]()
            storage.enumerateAttributes(in: range) { attrs, part, _ in
                if let box = attrs[objectKey] as? BlockBox {
                    guard !paragraph else { return }
                    var block = box.value
                    if var grid = block.grid {
                        grid.changeStyle(in: grid.entire, edit)
                        block.grid = grid
                    }
                    for i in block.photos.indices {
                        if var g = block.photos[i].grid {
                            g.changeStyle(in: g.entire, edit)
                            block.photos[i].grid = g
                        }
                    }
                    for index in -1..<block.photos.count {
                        var pieces = block.captionPieces(index)
                        guard pieces.contains(where: { !$0.text.isEmpty }) else { continue }
                        for i in pieces.indices { edit(&pieces[i].style) }
                        block.setCaption(pieces, index)
                    }
                    var updated = attrs
                    updated[objectKey] = BlockBox(block)
                    changes.append((part, updated))
                } else {
                    var old = Style.read(attrs[styleKey])
                    edit(&old)
                    changes.append((part, old.attrs))
                }
            }
            storage.beginEditing()
            for (r, attributes) in changes { storage.setAttributes(attributes, range: r) }
            storage.endEditing()
            didChangeText()
            setSelectedRange(selection)
        }
        typingAttributes = s.attrs
        selectionChanged?()
    }
}
