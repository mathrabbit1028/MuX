import AppKit

final class BandEditor: NSView {
    override var isFlipped: Bool { true }
    let model: PageBand
    var fields = [BandField]()
    weak var active: BandField?
    var apply: (([String]) -> Void)?
    var closed: (() -> Void)?
    var row: CGRect
    let z: CGFloat
    let fontSize: CGFloat
    let bar = Panel(accentInk)
    var finishing = false
    init(model: PageBand, rect: CGRect, row: CGRect, zoom: CGFloat, size: CGFloat, values: [String: String]) {
        self.model = model
        self.row = row
        z = zoom
        fontSize = size
        super.init(frame: rect)
        wantsLayer = true
        layer?.backgroundColor = NSColor.white.cgColor
        put(bar, 0, model.footer ? 0 : rect.height - 1, rect.width, 1)
        for (i, slot) in model.slots.enumerated() {
            let field = BandField(frame: NSRect(x: 0, y: 0, width: 100, height: 30))
            field.strip = self
            field.column = i
            field.values = values
            field.base.size = Int(size.rounded())
            field.base.align = i
            field.zoom = zoom
            field.isRichText = true
            field.importsGraphics = true
            field.allowsUndo = true
            field.usesFontPanel = false
            field.isAutomaticQuoteSubstitutionEnabled = false
            field.isAutomaticDashSubstitutionEnabled = false
            field.isAutomaticTextReplacementEnabled = false
            field.isContinuousSpellCheckingEnabled = false
            field.isVerticallyResizable = false
            field.isHorizontallyResizable = false
            field.textContainerInset = NSSize(width: 3, height: 2)
            field.textContainer?.lineFragmentPadding = 0
            field.textContainer?.widthTracksTextView = true
            field.minSize = .zero
            field.maxSize = NSSize(width: 5000, height: 5000)
            field.insertionPointColor = accentInk
            field.backgroundColor = .white
            field.wantsLayer = true
            field.layer?.cornerRadius = 3
            field.layer?.borderWidth = 0.7
            field.layer?.borderColor = edge.cgColor
            field.setAccessibilityLabel(model.title + " " + ["왼쪽", "가운데", "오른쪽"][i])
            field.toolTip = ["왼쪽", "가운데", "오른쪽"][i] + "  ·  Tab으로 이동  ·  Esc로 취소"
            let content = field.decode(slot.tex, field.base)
            field.textStorage?.setAttributedString(content)
            field.original = field.attributedString().copy() as! NSAttributedString
            field.typingAttributes = field.attrs(field.base)
            fields.append(field)
            addSubview(field)
            field.refresh = { [weak self] in (self?.superview as? Paper)?.selectionChanged?() }
            NotificationCenter.default.addObserver(
                field, selector: #selector(CellInput.changedSelection),
                name: NSTextView.didChangeSelectionNotification, object: field)
        }
        arrange()
    }
    required init?(coder: NSCoder) { fatalError() }
    func arrange() {
        let w = row.width
        let ideal = fields.map { min(w * 0.78, ceil($0.attributedString().size().width) + 12) }
        // Let a long left/right field occupy the blank space it actually
        // uses in the PDF. Keep a reachable target even in an empty slot.
        let middle =
            fields[1].string.isEmpty
            ? max(16, min(42, w - ideal[0] - ideal[2] - 4)) : max(min(w * 0.12, 42), ideal[1])
        let room = max(0, w - middle)
        var left = max(min(w / 3, room / 2), ideal[0])
        var right = max(min(w / 3, room / 2), ideal[2])
        if ideal[1] > w / 3 {
            left = max(20, (w - middle) / 2)
            right = left
        } else if left + right > room {
            if ideal[0] + ideal[2] <= room {
                left = min(left, room - ideal[2])
                right = room - left
            } else {
                left = room * left / (left + right)
                right = room - left
            }
        }
        let widths = [left, w - left - right, right]
        var x = row.minX
        let contentStart: CGFloat = 2
        let contentEnd = bounds.height - 2
        for (i, field) in fields.enumerated() {
            let width = max(12, widths[i] - 3)
            let desired = field.attributedString().boundingRect(
                with: NSSize(width: max(1, width - 6), height: 9999),
                options: [.usesLineFragmentOrigin, .usesFontLeading]
            ).height
            let h = min(
                max(16, contentEnd - contentStart), max(19, ceil(fontSize * z * 1.35 + 5), ceil(desired + 6)))
            let y = model.footer ? row.minY : row.maxY - h
            field.frame = CGRect(x: x + 1, y: max(contentStart, min(contentEnd - h, y)), width: width, height: h)
            x += widths[i]
        }
    }
    func focus(_ field: BandField) {
        active = field
        for f in fields {
            f.layer?.borderWidth = f === field ? 1.4 : 0.7
            f.layer?.borderColor = (f === field ? accentInk : edge).cgColor
        }
        (superview as? Paper)?.selectionChanged?()
    }
    func select(_ index: Int) {
        let f = fields[index]
        window?.makeFirstResponder(f)
        focus(f)
        f.setSelectedRange(NSRange(location: f.string.utf16.count, length: 0))
    }
    func placeCaret(_ point: NSPoint) {
        let p = convert(point, from: superview)
        let i = fields.firstIndex(where: { $0.frame.maxX >= p.x }) ?? 2
        select(i)
        let field = fields[i]
        let at = field.characterIndexForInsertion(at: field.convert(p, from: self))
        field.setSelectedRange(NSRange(location: min(at, field.string.utf16.count), length: 0))
        if field.string.isEmpty { field.typingAttributes = field.attrs(field.base) }
    }
    func addField(_ name: String) {
        guard let active else { return }
        window?.makeFirstResponder(active)
        active.insertField(name)
    }
    func finish(_ accept: Bool) {
        guard !finishing else { return }
        finishing = true
        if active?.hasMarkedText() == true { active?.unmarkText() }
        let values = fields.enumerated().map { i, field in
            field.attributedString().isEqual(to: field.original) ? model.slots[i].tex : field.encode()
        }
        let parent = superview as? Paper
        window?.makeFirstResponder(parent)
        removeFromSuperview()
        closed?()
        if accept && values != model.slots.map(\.tex) { apply?(values) }
        parent?.selectionChanged?()
    }
    override func mouseDown(with event: NSEvent) {
        if let paper = superview as? Paper { placeCaret(paper.convert(event.locationInWindow, from: nil)) }
    }
}

extension Paper {
    var bandEditor: BandEditor? { subviews.compactMap { $0 as? BandEditor }.first }
    func bandRect(_ page: Int, footer: Bool) -> CGRect? {
        guard let layout = layoutPDF, let m = layout.metrics, pages.indices.contains(page) else { return nil }
        let rect = pages[page]
        let h = min(rect.height * 0.4, (footer ? m.bottom : m.top) * 72 / 25.4 * zoom)
        guard h > 0 else { return nil }
        return CGRect(x: rect.minX, y: footer ? rect.maxY - h : rect.minY, width: rect.width, height: h)
    }
    func clickedBand(_ point: NSPoint, _ count: Int) -> Bool {
        guard let page = pages.firstIndex(where: { $0.contains(point) }) else { return false }
        let footer = point.y > pages[page].midY
        guard let area = bandRect(page, footer: footer), area.contains(point) else { return false }
        if count >= 2 {
            if editingMath != nil {
                editingMath = nil
                changed?()
            }
            openBand?(page, footer, point)
        }
        return true
    }
}

extension Editor {
    func editBand(page: Int, footer: Bool, at point: CGPoint) {
        guard settleDraft(), let layout = paper.layoutPDF, let m = layout.metrics,
            var area = paper.bandRect(page, footer: footer)
        else { return }
        let b = layout.bands
        let z = paper.zoom
        let model = PageBand(settings, page: page, footer: footer, twoSided: b.twoSided)
        let left = (b.twoSided && page % 2 == 1 ? b.evenLeft : m.left * 72 / 25.4) * z
        let width = (m.width - m.left - m.right) * 72 / 25.4 * z
        let minHeight = max(31, 5 + b.fontSize * z * 1.5)
        if area.height < minHeight {
            if footer { area.origin.y -= minHeight - area.height }
            area.size.height = minHeight
        }
        let h = b.fontSize * z
        let y = footer ? b.footSkip * z - (model.exam ? 0 : h) : area.height - b.headSep * z - h * 1.18
        let row = CGRect(x: left - 4, y: y, width: width + 8, height: h * 1.4)
        let date = DateFormatter()
        date.locale = Locale(identifier: "en_US")
        date.dateFormat = "MMMM d, yyyy"
        var values = [
            "thepage": String(page + 1), "today": date.string(from: Date()), "numpages": String(layout.sizes.count),
            "pagenumber": String(page + 1),
        ]
        let aux = String(decoding: compileCache.aux ?? Data(), as: UTF8.self)
        for name in ["numpoints", "numquestions", "numparts"] {
            let prefix = "\\exam@" + name + "{"
            if let start = aux.range(of: prefix, options: .backwards) {
                values[name] = String(aux[start.upperBound...].prefix(while: { $0 != "}" }).prefix(15))
            } else {
                values[name] = "?"
            }
        }
        let strip = BandEditor(model: model, rect: area, row: row, zoom: z, size: b.fontSize, values: values)
        strip.apply = { [weak self] fields in
            guard let self else { return }
            do {
                var profile = self.settings.classProfile
                profile.source = try model.updating(fields)
                guard profile.source != self.settings.classProfile.source else { return }
                _ = try profile.parsed()
                self.commitProfile(profile)
                self.paper.undoManager?.setActionName(footer ? "꼬리말 편집" : "머리말 편집")
            } catch { self.showError(error) }
        }
        preEditor?.isEditable = false
        strip.closed = { [weak self] in self?.preEditor?.isEditable = true }
        paper.addSubview(strip)
        strip.placeCaret(point)
        paper.scrollToVisible(area.insetBy(dx: 5, dy: -3))
    }
}
