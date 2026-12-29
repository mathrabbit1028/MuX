import AppKit

// Keep text containers paired while exposing their content to TextKit.
// Consume only complete invocations and preserve the contents of the final
// argument. Never run this pass inside math, literal code or another macro.
enum EditableText {
    static let simple: Set<String> = [
        "mbox", "fbox", "framebox", "makebox", "hbox", "vbox", "vtop", "doublebox",
        "shadowbox", "ovalbox", "Ovalbox", "centerline", "llap", "rlap", "clap",
        "smash", "tcbox", "textnormal", "textbf", "textit", "textsl", "textrm", "textsf", "texttt",
        "emph", "underline", "uline", "sout",
    ]
    static let containers: Set<String> = [
        "MuXTextBox", "parbox", "raisebox", "resizebox", "scalebox", "fcolorbox", "adjustbox",
    ]
    static let environments: Set<String> = [
        "minipage", "boxedminipage", "framed", "shaded", "snugshade", "tcolorbox", "mdframed", "leftbar", "oframed",
    ]
    static let frames: Set<String> = containers.union([
        "mbox", "fbox", "framebox", "makebox", "hbox", "vbox", "vtop", "doublebox", "shadowbox", "ovalbox",
        "Ovalbox", "centerline", "llap", "rlap", "clap", "smash", "tcbox", "colorbox",
    ])
    static let commands = simple.union(containers).union(["colorbox", "textcolor"])
    static let inlineCommands = commands.subtracting(frames)
    static func expandable(_ t: Token) -> Bool {
        guard let syntax = t.latex, t.math == 0 else { return false }
        if let env = syntax.environment {
            return syntax.edge == nil
                && environments.contains(env.trimmingCharacters(in: CharacterSet(charactersIn: "*")))
        }
        return syntax.boxEdge == nil && commands.contains(syntax.name) && t.text.hasSuffix("}")
    }
}

extension TeXReader {
    // This reader is a value type. Roll back on incomplete input so the user
    // can continue typing or fix the original command.
    mutating func boxBody(_ name: String) -> (body: String, fill: String?, model: String?)? {
        var r = self
        var fill: String?
        var model: String?
        switch name {
        case "makebox", "framebox":
            _ = r.group(true)
            _ = r.group(true)
        case "smash", "tcbox": _ = r.group(true)
        case "raisebox":
            guard r.group() != nil else { return nil }
            _ = r.group(true)
            _ = r.group(true)
        case "MuXTextBox":
            for _ in 0..<4 { guard r.group() != nil else { return nil } }
        case "parbox":
            guard r.boxWidth() else { return nil }
        case "scalebox":
            guard r.group() != nil else { return nil }
            _ = r.group(true)
        case "resizebox":
            r.take("*")
            guard r.group() != nil, r.group() != nil else { return nil }
        case "adjustbox":
            guard r.group() != nil else { return nil }
        case "colorbox":
            model = r.group(true)
            guard let color = r.group() else { return nil }
            fill = color
        case "fcolorbox":
            let borderModel = r.group(true)
            guard r.group() != nil else { return nil }
            model = r.group(true) ?? borderModel
            guard let color = r.group() else { return nil }
            fill = color
        case "mbox", "fbox", "hbox", "vbox", "vtop", "doublebox", "shadowbox", "ovalbox", "Ovalbox", "centerline",
            "rlap", "llap", "clap":
            break
        default: return nil
        }
        guard let body = r.group() else { return nil }
        self = r
        return (body, fill, model)
    }
    mutating func boxWidth() -> Bool {
        for _ in 0..<3 { if group(true) == nil { break } }
        return group() != nil
    }
}

extension MuXDocument {
    // Reuse the same importer for legacy documents, pasted text and the
    // closing brace typed in the editor. It cannot resolve external files.
    func textReplacements(custom: Declarations, endingIn insertion: NSRange? = nil, inside: Bool = false) -> [(
        NSRange, NSAttributedString
    )] {
        let ns = string as NSString
        guard ns.range(of: "\\").location != NSNotFound else { return [] }
        var output = [(NSRange, NSAttributedString)]()
        var braces = 0
        var frameDepth = 0
        // Complete formulas are single tokens. Protect the inner commands
        // while a closing delimiter is still being typed.
        var unclosedMath: String?
        var within = false
        for token in tokens(custom: custom, splitBoxes: inside || insertion == nil) {
            if let insertion, token.start >= NSMaxRange(insertion) { break }
            if token.latex == nil && token.math == 0 {
                switch token.text {
                case "{": braces += 1
                case "}": braces = max(0, braces - 1)
                case "$" where unclosedMath == nil:
                    unclosedMath = token.end < ns.length && ns.character(at: token.end) == 36 ? "$$" : "$"
                case "\\" where unclosedMath == nil && token.end < ns.length:
                    let next = ns.character(at: token.end)
                    if next == 40 || next == 91 { unclosedMath = next == 40 ? "(" : "[" }
                case "\n" where unclosedMath == "$": unclosedMath = nil
                default: break
                }
                continue
            }
            if let edge = token.latex?.boxEdge {
                frameDepth += edge == .start ? 1 : -1
                continue
            }
            guard braces == 0, unclosedMath == nil, EditableText.expandable(token) else { continue }
            if let insertion, token.end <= insertion.location || token.end > NSMaxRange(insertion) {
                if token.end > NSMaxRange(insertion) { within = true }
                continue
            }
            if token.text.contains("\\includegraphics") || token.text.contains("\\input{")
                || token.text.contains("\\include{")
            {
                continue
            }
            if let name = token.latex?.name, RichCommand.names.contains(name) {
                if let value = RichCommand.read(token.text,base:token.style,custom:custom) {
                    output.append((token.range,value))
                }
                continue
            }
            if frameDepth == 0, let name = token.latex?.name, EditableText.inlineCommands.contains(name) { continue }
            // Formatted runs in an already imported box must survive reopen.
            if insertion == nil, let syntax = token.latex,
                syntax.environment != nil || EditableText.frames.contains(syntax.name)
            {
                continue
            }
            let parser = TeXImport(fragmentWith: custom)
            parser.frameDepth = frameDepth
            parser.parse(token.text, token.style)
            let result = MuXDocument(runs: parser.runs)
            guard !result.string.isEmpty, result.string != token.text,
                parser.runs.allSatisfy({ $0.style.valid && $0.block == nil })
            else { continue }
            output.append((token.range, result.attributed))
        }
        if !inside, within, output.isEmpty, let insertion {
            return textReplacements(custom: custom, endingIn: insertion, inside: true)
        }
        return output
    }
    // 0.8.2 omitted boundaries. Recover only the missing delimiters when
    // the archived source identifies a unique target. Keep the live attributed
    // string, including any edits, images and changed styles, as the authority.
    func recoverTextFrames() -> MuXDocument {
        guard let archive = settings.imported, archive.keepsTextFrames != true,
            !archive.source.contains("% MuX | typesetting source"),
            !tokens().contains(where: { $0.latex?.boxEdge != nil })
        else { return self }
        let clean = TeXReader.clean(TeXReader.unwrapChatDocument(archive.source))
        guard let begin = clean.range(of: "\\begin{document}"), let end = clean.range(of: "\\end{document}"),
            begin.upperBound <= end.lowerBound,
            EditableText.frames.contains(where: { clean.contains("\\" + $0) })
                || EditableText.environments.contains(where: { clean.contains("\\begin{" + $0 + "}") })
        else { return self }
        let custom = settings.classProfile.declarations()
        let parser = TeXImport(fragmentWith: custom)
        parser.recoveringLegacyFrames = true
        parser.parse(String(clean[begin.upperBound..<end.lowerBound]), .body)
        let restored = MuXDocument(runs: parser.runs).tokens(custom: custom)
        let flat = restored.filter { $0.latex?.boxEdge == nil }.map(\.text).joined() as NSString
        let live = string as NSString
        var position = 0
        var insertions = [(Int, Token)]()
        var level = 0
        var items = [(Int, Token)]()
        func unique(_ sample: String) -> NSRange? {
            guard !sample.isEmpty else { return nil }
            let r = live.range(of: sample)
            return r.location != NSNotFound && live.range(of: sample, options: .backwards) == r ? r : nil
        }
        for t in restored {
            guard let edge = t.latex?.boxEdge else {
                position += t.length
                continue
            }
            items.append((position, t))
            level += edge == .start ? 1 : -1
            guard level == 0, let (start, _) = items.first else { continue }
            defer { items.removeAll() }
            guard position > start else { continue }
            let span = NSRange(location: start, length: position - start)
            if let found = unique(flat.substring(with: span)) {
                insertions += items.map { ($0.0 - start + found.location, $0.1) }
            } else if items.allSatisfy({ $0.0 == start || $0.0 == position }) {
                // An edited paragraph is safe only between unambiguous context on both sides.
                let before = String(flat.substring(to: start).suffix(32))
                let after = String(flat.substring(from: position).prefix(32))
                if before.count >= 6, after.count >= 6, let left = unique(before), let right = unique(after),
                    NSMaxRange(left) < right.location, right.location - NSMaxRange(left) < span.length * 3 + 80
                {
                    insertions += items.map { ($0.0 == start ? NSMaxRange(left) : right.location, $0.1) }
                }
            }
        }
        guard !insertions.isEmpty, zip(insertions, insertions.dropFirst()).allSatisfy({ $0.0.0 <= $0.1.0 }) else {
            return self
        }
        let copy = NSMutableAttributedString(attributedString: attributed)
        for (index, t) in insertions.reversed() {
            copy.insert(NSAttributedString(string: t.text, attributes: t.style.attrs), at: index)
        }
        var next = settings
        next.imported?.keepsTextFrames = true
        return MuXDocument.capture(copy, next)
    }
    func editableCopy() -> MuXDocument {
        guard string.contains("\\") else { return self }
        let changes = textReplacements(custom: settings.classProfile.declarations())
        guard !changes.isEmpty else { return self }
        let value = NSMutableAttributedString(attributedString: attributed)
        for (range, content) in changes.reversed() { value.replaceCharacters(in: range, with: content) }
        return MuXDocument.capture(value, settings)
    }
}

extension Paper {
    func insertEditableText(_ input: Any, replacing supplied: NSRange, block: Block? = nil) -> Bool {
        guard editingMath == nil, !hasMarkedText(), let storage = textStorage else { return false }
        let text = (input as? NSAttributedString)?.string ?? (input as? String ?? "")
        guard text.contains("}") || block != nil, text.contains("\\") || string.contains("\\") else { return false }
        let range = supplied.location == NSNotFound ? selectedRange() : supplied
        guard NSMaxRange(range) <= storage.length else { return false }
        let ns = string as NSString
        let prospective = ns.replacingCharacters(in: range, with: text)
        let original = active
        let test = MuXDocument(runs: [Run(prospective, original)])
        let added = NSRange(location: range.location, length: text.utf16.count)
        var images = [String:Photo]()
        var attachments = [Int:Block]()
        if let block { attachments[range.location] = block }
        for t in tokens {
            guard let existing = t.block else { continue }
            if t.start < range.location { attachments[t.start] = existing }
            if t.start >= NSMaxRange(range) { attachments[t.start+added.length-range.length] = existing }
            for photo in existing.photos where photo.grid == nil { images[photo.file] = photo }
        }
        let objects = test.objectReplacements(custom:custom, intersecting:added, project:projectFolder?(),
            images:images, attachments:attachments)
        if block != nil && objects.isEmpty { return false }
        let textChanges = test.textReplacements(custom: custom, endingIn: added).filter { change in
            !objects.contains { NSIntersectionRange(change.0, $0.0).length != 0 }
        }
        let changes = (objects + textChanges).sorted { $0.0.location < $1.0.location }
        guard let first = changes.first else { return false }
        let start = min(first.0.location, range.location)
        let value = NSMutableAttributedString(
            attributedString: storage.attributedSubstring(
                from: NSRange(location: start, length: range.location - start)))
        value.append((input as? NSAttributedString) ?? NSAttributedString(string: text, attributes: original.attrs))
        let trailing = max(0, NSMaxRange(changes.last!.0)-NSMaxRange(added))
        if trailing > 0 {
            value.append(storage.attributedSubstring(from:NSRange(location:NSMaxRange(range),length:trailing)))
        }
        for (part, content) in changes.reversed() {
            value.replaceCharacters(
                in: NSRange(location: part.location - start, length: part.length), with: content)
        }
        let replacing = NSRange(location: start, length: NSMaxRange(range) + trailing - start)
        breakUndoCoalescing()
        guard shouldChangeText(in: replacing, replacementString: value.string) else { return true }
        storage.replaceCharacters(in: replacing, with: value)
        if !objects.isEmpty { photoIndex = 0; selectedSpan = Span(0,0) }
        anchor = start + value.length - (block == nil ? 0 : 1)
        setSelectedRange(NSRange(location: anchor, length: block == nil ? 0 : 1))
        typingAttributes = original.attrs
        didChangeText()
        breakUndoCoalescing()
        undoManager?.setActionName(objects.isEmpty ? "본문으로 변환" : "LaTeX 개체 삽입")
        return true
    }
}
