import Foundation

extension TeX {
    // A single command can occupy several lines. Measure the words inside
    // simple font commands but keep one source range and one edit dialog.
    func wrappedCommand(_ t: Token, _ index: Int) throws -> String? {
        guard t.length > 24, let name = t.latex?.name,
            ["textit", "textbf", "emph", "textrm", "textsf", "textnormal", "textsc"].contains(name),
            t.text.hasPrefix("\\\(name){"), t.text.last == "}", !t.style.under,
            !t.style.strike, t.style.bg.isEmpty, t.simpleHangul == nil else { return nil }
        let inner = t.text.dropFirst(name.count+2).dropLast()
        guard !inner.contains(where: { "\\{}$%#&~^_".contains($0) }) else { return nil }
        let words = inner.split(whereSeparator: \.isWhitespace)
        guard words.count > 1 else { return nil }
        try validateSource(t.text)
        let pieces = words.map { "\\FC{W \(index)}{\\strut \($0)}" }.joined(separator: " ")
        let marker = mapping ? "" : "\\MuXBoundary{\(index)}{\(Data(t.text.utf8).base64EncodedString())}"
        return marker + "\\\(name){\(pieces)}%\n"
    }
    func flowAnchor(_ index: Int) -> String {
        "\\pdfsavepos\\write\\MuXStream{\(index) \\number\\MuXPage\\space\\number\\pdflastxpos\\space\\number\\pdflastypos\\space 0 655360 196608}%\n"
    }
    // These commands must occur on the main list, outside the per-character
    // \hbox. Never put an anchor box in vertical glue or at the top of a page.
    var commandHelpers: String {
        #"""
        \long\def\MuXFlow#1#2{#2}
        \def\MuXSeparator#1#2{}
        \long\def\MuXMathCmd#1{$\displaystyle #1$}
        \long\def\MuXLiteral#1#2{#2}
        \makeatletter
        \def\MuXEnvAlign{\emergencystretch=2em\relax}
        \def\MuXEnter{\let\MuXFaceBase\relax\colorlet{MuXBodyColor}{.}\edef\MuXIndent{\the\parindent}\edef\MuXEnvSize{\noexpand\fontsize{\f@size}{\f@baselineskip}\noexpand\selectfont}}
        \long\def\MuXMaybe#1#2#3#4{\ifcsname#2\endcsname\expandafter\@firstoftwo\else\expandafter\@secondoftwo\fi{#3}{\typeout{MuX unresolved #1}#4}}
        \makeatother
        """# + "\n"
    }

    func commandCode(_ syntax: Syntax, _ raw: String, _ index: Int) throws -> String {
        if syntax.name == "verb" && syntax.environment == nil {
            let content = raw.dropFirst(raw.hasPrefix("\\verb*") ? 7 : 6).dropLast()
            return "\\MuXLiteral{\(Data(raw.utf8).base64EncodedString())}{\\texttt{\(plain(String(content)))}}"
        }
        if syntax.math && !syntax.display {
            try validateSource(raw)
            return "\\MuXMathCmd{\(raw)}"
        }
        let code = try codeSource(syntax, raw)
        guard syntax.generic else { return code }
        let key = syntax.environment ?? syntax.name
        let fallback = plain(String(raw.prefix(38))) + (raw.count > 38 ? "..." : "")
        return "\\MuXMaybe{\(index)}{\(key)}{\(code)}{\\texttt{\(fallback)}}"
    }

    // Preserve a source line ending after a standalone layout directive for
    // round trips, without adding a second, empty paragraph to the output.
    var separators: Set<Int> { Self.separators(in: tokens) }
    static func separators(in tokens: [Token]) -> Set<Int> {
        var indices = Set<Int>()
        var eatLine = false
        var eatSpace = false
        for (i, t) in tokens.enumerated() {
            if t.space && eatSpace {
                indices.insert(i)
                continue
            }
            if t.newline && eatLine {
                indices.insert(i)
                eatLine = false
                eatSpace = true
                continue
            }
            eatLine =
                t.latex?.verticalFlow == true || Syntax.lineEnds.contains(t.latex?.flowAlias ?? t.latex?.name ?? "")
            eatSpace = eatLine || (t.latex?.horizontalFlow == true && t.text.last?.isLetter == true)
        }
        return indices
    }

    // Derive caret locations from the adjacent mapped glyphs. This leaves the
    // page builder untouched, even for commands that ship out a whole page.
    func attachCommands(_ cells: inout [Cell?]) {
        let skipped = separators
        var preceding: Cell?
        var next = [Int: Cell]()
        var following: Cell?
        for i in cells.indices.reversed() {
            if let cell = cells[i] { following = cell } else if let after = following { next[i] = after }
        }
        for i in cells.indices {
            if let cell = cells[i] {
                preceding = cell
                continue
            }
            guard tokens[i].length == 0 || tokens[i].latex?.flow == true || skipped.contains(i) else { continue }
            let after = next[i]
            let useNext =
                preceding == nil || skipped.contains(i) || tokens[i].latex?.edge == .start
                || tokens[i].latex?.boxEdge == .start
                || tokens[i].latex?.listItem == true
            guard var c = (useNext ? after : preceding) ?? preceding ?? after else { continue }
            if !useNext { c.x += c.w }
            if let prior = preceding, let after, prior.page == after.page, !useNext,
                tokens[i].latex?.verticalFlow == true && after.y > prior.y + 25
            {
                c.y = (prior.y + after.y) / 2
            }
            c.w = 0
            c.h = 10
            c.d = 3
            cells[i] = c
        }
    }
}
