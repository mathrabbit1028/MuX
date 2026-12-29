import AppKit

// Overrides stay on the opening token. Its original TeX, including all
// arguments and nested containers, remains available for reset and export.
struct FrameEdit: Hashable, Codable {
    var width: CGFloat?
    var height: CGFloat?
    var rule: CGFloat?
    var color: String?
    var position: Placement?
    var inlineWidth: CGFloat?
    var inText: Bool { inlineWidth != nil && position == nil }
    var valid: Bool {
        (position?.valid ?? true) && (inlineWidth.map { (20...10000).contains($0) } ?? true)
            && (width.map { (28...2000).contains($0) } ?? true)
            && (height.map { (12...2000).contains($0) } ?? true)
            && (rule.map { (0...12).contains($0) } ?? true)
            && (color.map { $0.range(of: "^[a-fA-F0-9]{6}$", options: .regularExpression) != nil } ?? true)
    }
}

struct BoxGroup {
    static let ruled: Set<String> = [
        "fbox", "fcolorbox", "framebox", "boxedminipage", "doublebox", "shadowbox",
        "ovalbox", "Ovalbox", "tcbox", "tcolorbox", "framed", "oframed", "mdframed", "leftbar", "MuXTextBox",
    ]
    static let inline: Set<String> = [
        "fbox", "fcolorbox", "framebox", "mbox", "makebox", "colorbox", "hbox",
        "vbox", "vtop", "doublebox", "shadowbox", "ovalbox", "Ovalbox", "tcbox", "parbox", "MuXTextBox",
    ]
    static func editable(_ t: Token) -> Bool {
        guard let box = t.latex, box.boxEdge == .start else { return false }
        return inline.contains(box.name) || box.environment != nil
    }
    let pair: EnvironmentPair
    let body: NSRange
    let layers: [Int]
    let borders: [Int]
    var sizeIndex: Int { layers.last! }

    static func collect(_ tokens: [Token], _ commands: [Int]) -> [BoxGroup] {
        var stack = [Int]()
        var ends = [Int: Int]()
        for i in commands {
            if tokens[i].latex?.boxEdge == .start { stack.append(i) }
            if tokens[i].latex?.boxEdge == .end, let j = stack.popLast(), editable(tokens[j]) {
                ends[j] = i
            }
        }
        var groups = [BoxGroup]()
        // Only collapse wrappers around the exact same body. A box inside
        // a longer paragraph has its own handles and editing context.
        for i in commands {
            guard let end = ends.removeValue(forKey: i) else { continue }
            var layers = [i]
            var a = i
            var b = end
            while tokens[a].latex?.name != "MuXTextBox" {
                var next = a + 1
                var last = b - 1
                while next < last && (tokens[next].space || tokens[next].newline) { next += 1 }
                while next < last && (tokens[last].space || tokens[last].newline) { last -= 1 }
                guard ends[next] == last, tokens[next].latex?.name != "MuXTextBox",
                    tokens[a].latex?.environment == nil, tokens[a].latex?.name != "parbox",
                    !(["framebox", "makebox"].contains(tokens[a].latex!.name) && tokens[a].text.contains("["))
                else { break }
                ends.removeValue(forKey: next)
                layers.append(next)
                a = next
                b = last
            }
            let rules = layers.filter { ruled.contains(tokens[$0].latex!.name) }
            groups.append(
                BoxGroup(
                    pair: EnvironmentPair(start: tokens[i], end: tokens[end], items: []),
                    body: NSRange(location: tokens[a].end, length: tokens[b].start - tokens[a].end),
                    layers: layers, borders: rules.isEmpty ? [i] : rules))
        }
        return groups
    }
}

extension Paper {
    func boxGroup(_ pair: EnvironmentPair) -> BoxGroup? {
        boxGroups.first { $0.pair.start.range == pair.start.range }
    }
    func boxSpec(_ pair: EnvironmentPair, layer: Int = 0) -> BoxSpec? {
        if let native = BoxSpec(pair.start.text) { return native }
        guard let group = boxGroup(pair), group.borders.indices.contains(layer) else { return nil }
        let target = tokens[group.sizeIndex]
        let frame = tokens[group.borders[layer]]
        var spec = BoxSpec()
        spec.line = frame.style.frameEdit?.rule ?? (BoxGroup.ruled.contains(frame.latex!.name) ? 0.4 : 0)
        spec.color = frame.style.frameEdit?.color ?? "000000"
        if frame.latex?.name == "fcolorbox", frame.style.frameEdit?.color == nil {
            var r = TeXReader(frame.text)
            r.command()
            let model = r.group(true)
            if let ink = r.group() { spec.color = TeXImport(fragmentWith: custom).color(ink, model) ?? spec.color }
        }
        var size = layoutPDF?.textBoxes[group.sizeIndex]?.rect.size ?? .zero
        if target.latex?.name == "parbox" || target.latex?.name.hasSuffix("minipage") == true {
            var r = TeXReader(target.text)
            if r.command() == "begin" { _ = r.group() }
            for _ in 0..<3 { if r.group(true) == nil { break } }
            if let value = r.group(), let mm = PageFormat.dimension(value, em: Double(target.style.size)) {
                size.width = mm * 72 / 25.4
            }
        } else if ["fbox", "fcolorbox", "framebox", "colorbox"].contains(target.latex!.name) {
            let inset = 2 * (3 + (target.latex?.name == "colorbox" ? 0 : target.style.frameEdit?.rule ?? 0.4))
            size.width -= inset
            size.height -= inset
        }
        spec.width =
            target.style.frameEdit?.width ?? pair.start.style.frameEdit?.inlineWidth
            ?? min(2000, max(28, size.width.rounded()))
        spec.height = target.style.frameEdit?.height ?? min(2000, max(12, size.height.rounded()))
        return spec
    }

    func applyBoxEdits(_ group: BoxGroup, changes: [Int: FrameEdit]) {
        guard !changes.isEmpty, let storage = textStorage, changes.values.allSatisfy(\.valid),
            changes.keys.allSatisfy(group.layers.contains)
        else { return }
        let span = NSUnionRange(tokens[changes.keys.min()!].range, tokens[changes.keys.max()!].range)
        let value = NSMutableAttributedString(attributedString: storage.attributedSubstring(from: span))
        for (i, edit) in changes {
            var style = tokens[i].style
            style.frameEdit = edit == FrameEdit() ? nil : edit
            value.setAttributes(
                style.attrs, range: NSRange(location: tokens[i].start - span.location, length: tokens[i].length))
        }
        guard !value.isEqual(to: storage.attributedSubstring(from: span)) else { return }
        replaceBoxText(span, value, selection: selectedRange(), name: "글상자 설정")
    }

    func editImportedBox(_ group: BoxGroup, _ next: BoxSpec, layer: Int) {
        guard let old = boxSpec(group.pair, layer: layer) else { return }
        var changes = [Int: FrameEdit]()
        if old.width != next.width || old.height != next.height {
            var edit = tokens[group.sizeIndex].style.frameEdit ?? FrameEdit()
            if old.width != next.width
                || !["parbox", "minipage", "boxedminipage"].contains(tokens[group.sizeIndex].latex!.name)
            {
                edit.width = next.width
            }
            if old.height != next.height { edit.height = next.height }
            changes[group.sizeIndex] = edit
        }
        let i = group.borders[layer]
        if old.line != next.line || old.color != next.color {
            var edit = changes[i] ?? tokens[i].style.frameEdit ?? FrameEdit()
            if old.line != next.line { edit.rule = next.line }
            if old.color != next.color { edit.color = next.color }
            changes[i] = edit
        }
        applyBoxEdits(group, changes: changes)
    }
    func resetImportedBox() {
        guard let pair = activeTextBox, let group = boxGroup(pair) else { return }
        applyBoxEdits(
            group,
            changes: Dictionary(
                uniqueKeysWithValues: group.layers.map {
                    let current = tokens[$0].style.frameEdit
                    return ($0, FrameEdit(position: current?.position, inlineWidth: current?.inlineWidth))
                }))
    }
}
