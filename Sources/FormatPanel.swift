import AppKit

// Scaled schematic only. The actual document is always validated by XeLaTeX.
final class PageSketch: NSView {
    var spec = PageFormat() { didSet { needsDisplay = true } }
    override var isFlipped: Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        let d = spec
        let scale = min((bounds.width - 38) / d.paperWidth, (bounds.height - 38) / d.paperHeight)
        guard scale.isFinite && scale > 0 && d.columnWidth > 0 else { return }
        ink("F0EEF6").setFill()
        NSBezierPath(roundedRect: bounds, xRadius: 10, yRadius: 10).fill()
        let w = d.paperWidth * scale
        let h = d.paperHeight * scale
        let paper = NSRect(x: (bounds.width - w) / 2, y: (bounds.height - h) / 2, width: w, height: h)
        ink("DED9E8").setFill()
        paper.offsetBy(dx: 1, dy: 2).fill()
        NSColor.white.setFill()
        paper.fill()
        let frame = CGRect(
            x: paper.minX + d.left * scale, y: paper.minY + d.top * scale,
            width: (d.paperWidth - d.left - d.right) * scale, height: (d.paperHeight - d.top - d.bottom) * scale)
        ink("B7A8D8").setStroke()
        let border = NSBezierPath(rect: frame)
        border.setLineDash([3, 2], count: 2, phase: 0)
        border.lineWidth = 0.8
        border.stroke()
        NSGraphicsContext.saveGraphicsState()
        NSBezierPath(rect: frame).addClip()
        let width = d.columnWidth * scale
        for col in 0..<d.columns {
            let x = frame.minX + Double(col) * (width + d.gap * scale)
            var y = frame.minY + 4
            for k in 0..<160 {
                if y > frame.maxY { break }
                if col == 0 && k == 0 {
                    accentInk.setFill()
                    NSRect(x: x + 2, y: y, width: width * 0.63, height: 4).fill()
                    y += 10
                }
                if col == 0 && k == 5 {
                    ink("EEE8FA").setFill()
                    NSRect(x: x + 2, y: y, width: max(1, width - 4), height: 25).fill()
                    accentInk.setFill()
                    for i in 0..<5 {
                        let value = Double([9, 13, 11, 18, 15][i])
                        NSRect(
                            x: x + width * (0.23 + Double(i) * 0.12), y: y + 22 - value, width: width * 0.075,
                            height: value
                        ).fill()
                    }
                    let capX = ["raggedright": 0.04, "raggedleft": 0.4][d.captionAlign] ?? 0.22
                    ink("746098").setFill()
                    NSRect(x: x + width * capX, y: y + 29, width: width * 0.56, height: d.captionBold ? 3 : 2)
                        .fill()
                    y += 39
                }
                let indent = k % 5 == 0 ? d.indent * PageFormat.mmPerPoint * scale : 0
                ink("BBB3CD").setFill()
                let len = max(1, (width - 4 - indent) * (k % 5 == 4 ? 0.69 : 1))
                NSRect(x: x + 2 + indent, y: y, width: len, height: 1.8).fill()
                y += 4.8 * d.spread + (k % 5 == 4 ? (2 + d.paragraph * scale * PageFormat.mmPerPoint) : 0)
            }
        }
        NSGraphicsContext.restoreGraphicsState()
    }
}

final class FormatPanel: NSObject, NSTextFieldDelegate {
    let original: PageFormat
    let alert = NSAlert()
    let host = Panel(.clear), panes = [Panel(.clear), Panel(.clear), Panel(.clear)]
    let tabs = NSSegmentedControl(
        labels: ["용지와 여백", "단과 문단", "캡션 기본값"], trackingMode: .selectOne, target: nil, action: nil)
    let paper = NSPopUpButton(), presets = NSPopUpButton(), leading = NSPopUpButton()
    let direction = NSSegmentedControl(labels: ["세로", "가로"], trackingMode: .selectOne, target: nil, action: nil)
    let columns = NSSegmentedControl(labels: ["1단", "2단"], trackingMode: .selectOne, target: nil, action: nil)
    let width = NSTextField(), height = NSTextField(), left = NSTextField(), right = NSTextField(),
        top = NSTextField(), bottom = NSTextField()
    let gap = NSTextField(), spread = NSTextField(), indent = NSTextField(), paragraph = NSTextField()
    let capSize = NSPopUpButton(), capFace = NSPopUpButton(), capAlign = NSPopUpButton()
    let capBold = NSButton(checkboxWithTitle: "굵게", target: nil, action: nil)
    let capItalic = NSButton(checkboxWithTitle: "기울임", target: nil, action: nil)
    let sketch = PageSketch(), summary = label("", 12, .medium, muted), hint = label("", 12, .regular, muted)
    let warning = label("", 12, .medium, ink("AE3A27"))
    let factors = [1.0, 1.15, 1.25, 1.5, 1.6, 2, 2.5, 3]
    let examples = [[25.4, 25.4, 25.4, 25.4], [12.7, 12.7, 12.7, 12.7], [32.0, 32, 25, 25], [20.0, 20, 20, 20]]
    init(_ original: PageFormat, tab: Int) {
        self.original = original
        super.init()
        alert.messageText = "용지와 문단 설정"
        alert.informativeText = "문서 전체에 적용됩니다. 문서 설정에서 Preamble 수정을 누르면 해당 코드를 볼 수 있습니다."
        host.frame = NSRect(x: 0, y: 0, width: 608, height: 367)
        tabs.target = self
        tabs.action = #selector(changeTab)
        for i in 0...2 { tabs.setWidth(110, forSegment: i) }
        host.put(tabs, 0, 0, 350, 30)
        for pane in panes { host.put(pane, 0, 42, 350, 290) }
        host.put(sketch, 371, 2, 236, 273)
        summary.alignment = .center
        hint.alignment = .center
        host.put(summary, 371, 282, 236, 19)
        host.put(hint, 371, 304, 236, 19)
        host.put(warning, 0, 339, 605, 20)
        func field(
            _ pane: Panel, _ f: NSTextField, _ name: String, _ value: Double, _ x: CGFloat, _ y: CGFloat,
            _ unit: String
        ) {
            pane.put(label(name, 12, .medium, muted), x, y + 4, 61, 20)
            f.stringValue = pageNumber(value)
            f.alignment = .right
            f.delegate = self
            f.setAccessibilityLabel(name + " " + unit)
            pane.put(f, x + 60, y, 74, 25)
            pane.put(label(unit, 11.5, .regular, muted), x + 139, y + 4, 29, 19)
        }
        func choose(_ pane: Panel, _ control: NSControl, _ name: String, _ y: CGFloat) {
            pane.put(label(name, 12.5, .medium), 0, y + 5, 95, 20)
            pane.put(control, 100, y, 246, 28)
            control.target = self
            control.action = #selector(changed(_:))
            control.setAccessibilityLabel(name)
        }
        func title(_ pane: Panel, _ name: String, _ y: CGFloat) {
            pane.put(label(name, 13, .semibold, accentInk), 0, y, 340, 20)
        }
        let a = panes[0]
        paper.addItems(
            withTitles: PageFormat.papers.map { "\($0.0)   \(pageNumber($0.2)) × \(pageNumber($0.3)) mm" } + [
                "사용자 지정"
            ])
        paper.selectItem(at: original.paperIndex ?? PageFormat.papers.count)
        choose(a, paper, "용지 크기", 2)
        field(a, width, "짧은 변", original.width, 0, 42, "mm")
        field(a, height, "긴 변", original.height, 178, 42, "mm")
        direction.selectedSegment = original.landscape ? 1 : 0
        choose(a, direction, "방향", 80)
        a.put(Panel(edge), 0, 125, 342, 1)
        presets.addItems(withTitles: ["보통 · 25.4 mm", "좁게 · 12.7 mm", "넓게 · 좌우 32 mm", "균일 · 20 mm", "사용자 지정"])
        presets.selectItem(at: examples.firstIndex(of: original.margins) ?? examples.count)
        choose(a, presets, "여백", 144)
        field(a, top, "위쪽", original.top, 0, 187, "mm")
        field(a, bottom, "아래쪽", original.bottom, 178, 187, "mm")
        field(a, left, "왼쪽", original.left, 0, 225, "mm")
        field(a, right, "오른쪽", original.right, 178, 225, "mm")
        a.put(label("양면 인쇄 시 왼쪽·오른쪽은 홀수 쪽 기준입니다.", 11.5, .regular, muted), 0, 263, 345, 20)
        let b = panes[1]
        columns.selectedSegment = original.columns - 1
        choose(b, columns, "단 수", 2)
        field(b, gap, "단 간격", original.gap, 0, 43, "mm")
        b.put(Panel(edge), 0, 87, 342, 1)
        title(b, "본문 문단", 105)
        leading.addItems(withTitles: factors.map { pageNumber($0) + "배" } + ["사용자 지정"])
        leading.selectItem(at: factors.firstIndex(of: original.spread) ?? factors.count)
        choose(b, leading, "줄간격", 137)
        field(b, spread, "배수", original.spread, 0, 179, "배")
        field(b, indent, "첫 줄", original.indent, 0, 222, "pt")
        field(b, paragraph, "문단 간격", original.paragraph, 178, 222, "pt")
        b.put(label("첫 줄은 문단 시작 부분의 들여쓰기입니다.", 11.5, .regular, muted), 0, 262, 345, 20)
        let c = panes[2]
        title(c, "표와 그림의 전체 캡션", 5)
        capFace.addItems(withTitles: ["클래스 기본", "세리프", "산세리프", "고정폭"])
        capSize.addItems(withTitles: PageFormat.capSizeNames)
        capAlign.addItems(withTitles: ["클래스 기본", "왼쪽", "가운데", "오른쪽", "양쪽"])
        capSize.selectItem(at: PageFormat.capSizes.firstIndex(of: original.captionSize) ?? 0)
        capFace.selectItem(at: PageFormat.capFaces.firstIndex(of: original.captionFace) ?? 0)
        capAlign.selectItem(at: PageFormat.capAlignments.firstIndex(of: original.captionAlign) ?? 0)
        choose(c, capFace, "글꼴 계열", 39)
        choose(c, capSize, "글자 크기", 79)
        choose(c, capAlign, "정렬", 119)
        capBold.state = original.captionBold ? .on : .off
        capItalic.state = original.captionItalic ? .on : .off
        c.put(label("스타일", 12.5, .medium), 0, 164, 90, 20)
        for (i, b) in [capBold, capItalic].enumerated() {
            c.put(b, 103 + CGFloat(i) * 103, 162, 96, 23)
            b.target = self
            b.action = #selector(changed(_:))
        }
        c.put(Panel(edge), 0, 203, 342, 1)
        let note = NSTextField(wrappingLabelWithString: "개별 캡션은 문서에서 클릭해 편집하세요. 일부 글자만 드래그해 색상과 크기 등을 지정할 수 있습니다.")
        note.font = .systemFont(ofSize: 12)
        note.textColor = muted
        c.put(note, 0, 220, 331, 58)
        alert.accessoryView = host
        alert.addButton(withTitle: "적용")
        alert.addButton(withTitle: "취소")
        tabs.selectedSegment = tab
        changeTab()
    }
    @objc func changeTab() {
        for i in panes.indices { panes[i].isHidden = i != tabs.selectedSegment }
        refresh()
    }
    @objc func changed(_ sender: NSControl) {
        if sender === paper, PageFormat.papers.indices.contains(paper.indexOfSelectedItem) {
            let v = PageFormat.papers[paper.indexOfSelectedItem]
            width.stringValue = pageNumber(v.2)
            height.stringValue = pageNumber(v.3)
        }
        if sender === presets, examples.indices.contains(presets.indexOfSelectedItem) {
            for (f, v) in zip([left, right, top, bottom], examples[presets.indexOfSelectedItem]) {
                f.stringValue = pageNumber(v)
            }
        }
        if sender === leading, factors.indices.contains(leading.indexOfSelectedItem) {
            spread.stringValue = pageNumber(factors[leading.indexOfSelectedItem])
        }
        refresh()
    }
    func controlTextDidChange(_ obj: Notification) {
        if let f = obj.object as? NSTextField {
            if f === width || f === height { paper.selectItem(at: PageFormat.papers.count) }
            if [left, right, top, bottom].contains(f) { presets.selectItem(at: examples.count) }
            if f === spread { leading.selectItem(at: factors.count) }
        }
        refresh()
    }
    func value() throws -> PageFormat {
        func number(_ field: NSTextField, _ previous: Double) throws -> Double {
            let text = field.stringValue.trimmedTeX
            if text == pageNumber(previous) { return previous }
            guard let n = Double(text.replacingOccurrences(of: ",", with: ".")), n.isFinite else {
                throw Problem("모든 항목에 숫자를 입력하세요.")
            }
            return n
        }
        var v = original
        v.width = try number(width, v.width)
        v.height = try number(height, v.height)
        v.landscape = direction.selectedSegment == 1
        v.left = try number(left, v.left)
        v.right = try number(right, v.right)
        v.top = try number(top, v.top)
        v.bottom = try number(bottom, v.bottom)
        v.columns = columns.selectedSegment + 1
        v.gap = try number(gap, v.gap)
        v.indent = try number(indent, v.indent)
        v.paragraph = try number(paragraph, v.paragraph)
        v.spread = try number(spread, v.spread)
        v.captionSize = PageFormat.capSizes[capSize.indexOfSelectedItem]
        v.captionFace = PageFormat.capFaces[capFace.indexOfSelectedItem]
        v.captionAlign = PageFormat.capAlignments[capAlign.indexOfSelectedItem]
        v.captionBold = capBold.state == .on
        v.captionItalic = capItalic.state == .on
        try v.validate()
        return v
    }
    func refresh() {
        gap.isEnabled = columns.selectedSegment == 1
        do {
            let v = try value()
            sketch.spec = v
            summary.stringValue = "\(v.paperName)   ·   \(v.landscape ? "가로":"세로")   ·   \(v.columns)단"
            hint.stringValue = "단 너비  \(pageNumber((v.columnWidth*10).rounded()/10)) mm"
            alert.buttons.first?.isEnabled = true
            warning.stringValue = ""
        } catch {
            warning.stringValue = error.localizedDescription
            alert.buttons.first?.isEnabled = false
        }
    }
}
