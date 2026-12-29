import Foundation

struct Syntax: Equatable {
    var name: String
    var display: Bool
    var math: Bool = false
    var environment: String?
    var generic = false
    var flowAlias: String?
    enum Edge { case start, end }
    var edge: Edge?
    var boxEdge: Edge?
    var listItem = false
    // Path pieces on either side of editable node text share a source range.
    var drawing: NSRange?
    static let examItems: Set<String> = [
        "question", "bonusquestion", "titledquestion", "bonustitledquestion", "part", "bonuspart",
        "subpart", "bonussubpart", "subsubpart", "bonussubsubpart",
    ]
    static let vertical: Set<String> = [
        "newpage", "clearpage", "cleardoublepage", "pagebreak", "nopagebreak", "vspace", "vfill", "vfil",
        "vskip", "smallskip", "medskip", "bigskip", "par", "addvspace", "enlargethispage", "newgeometry",
        "restoregeometry", "onecolumn", "twocolumn", "tcblower", "thispagestyle", "pagestyle", "pagenumbering",
        "maketitle", "tableofcontents", "listoffigures", "listoftables", "chapter", "part", "hrule", "smallbreak",
        "medbreak", "bigbreak", "filbreak", "goodbreak", "bibitem",
    ]
    static let faceSwitches: Set<String> = [
        "bfseries", "mdseries", "itshape", "slshape", "upshape", "scshape", "normalfont", "rmfamily", "sffamily",
        "ttfamily", "em",
    ]
    static let alignmentSwitches: Set<String> = ["raggedright", "centering", "raggedleft"]
    static let horizontal: Set<String> = Set([
        "hspace", "hfill", "hfil", "hskip", "kern", "linebreak", "nolinebreak", "newline", "\\", "allowbreak",
        "noindent", "indent", "break", "color", "nobreak", "dotfill", "hrulefill", "footnote", "footnotemark",
        "footnotetext", "marginpar",
    ]).union(faceSwitches).union(alignmentSwitches).union(Style.relative)
    static let lineEnds: Set<String> = ["newline", "linebreak", "\\"]
    static let displayedRows: Set<String> = ["align", "alignat", "gather", "multline", "flalign"]
    var multiDisplay: Bool { environment != nil && edge == nil && Self.displayedRows.contains(name) }
    var literalListing: Bool { environment != nil && Self.literals.contains(name) }
    var verticalFlow: Bool {
        multiDisplay || literalListing || edge != nil || listItem
            || (environment != nil && ["algorithm", "rubric", "table", "figure"].contains(name))
            || (environment == nil && Self.vertical.contains(flowAlias ?? name))
    }
    var horizontalFlow: Bool { environment == nil && Self.horizontal.contains(flowAlias ?? name) }
    var flow: Bool { verticalFlow || horizontalFlow || boxEdge != nil }
    static let extraMath: Set<String> = Set(
        """
        sin cos tan cot sec csc arcsin arccos arctan sinh cosh tanh coth log ln exp max min sup inf
        iint iiint oint bigcup bigcap cap cup land lor neg notin in subset subseteq supset supseteq pm mp div
        leftrightarrow Leftrightarrow mapsto longrightarrow implies iff complement emptyset varnothing
        equiv sim simeq cong propto le ge ne prec succ otimes oplus cdots vdots ddots triangle
        zeta eta iota kappa nu xi upsilon chi psi Xi Upsilon Psi varepsilon varphi vartheta
        varrho varsigma varpi mathrm mathsf mathit mathtt mathbf mathbb mathscr mathfrak mathcal operatorname
        widehat widetilde tilde ddot check breve acute grave overbrace underbrace overset underset stackrel
        text boxed boldsymbol pmod mod bmod perp parallel angle ell Re Im
        """.split(whereSeparator: \.isWhitespace).map(String.init))
    static let required: [String: Int] = {
        var result = [String: Int]()
        for v in text.union(headings).union([
            "color", "sqrt", "vec", "hat", "overline", "bar", "dot", "mathbf", "mathrm", "mathbb", "mathcal",
            "vspace", "hspace", "addvspace", "enlargethispage", "footnote", "footnotetext", "marginpar",
            "pagestyle", "thispagestyle", "pagenumbering", "chapter", "part", "newgeometry", "boxed", "text",
            "operatorname", "overbrace", "underbrace", "widehat", "widetilde", "raisebox", "parbox", "makebox",
            "textsuperscript", "textsubscript", "bibitem", "'", "\"", "\u{60}", "^", "~", "H", "v", "c",
        ]) { result[v] = 1 }
        for v in [
            "frac", "dfrac", "tfrac", "binom", "textcolor", "colorbox", "href", "rule", "overset", "underset",
            "stackrel", "raisebox", "parbox", "setlength", "addtolength", "setcounter", "addtocounter", "fontsize",
        ] { result[v] = 2 }
        for name in EditableText.simple { result[name] = 1 }
        for name in ["adjustbox", "scalebox"] { result[name] = 2 }
        result["resizebox"] = 3
        result["fcolorbox"] = 3
        result["MuXTextBox"] = 5
        return result
    }()
    static let rawLength = try! NSRegularExpression(
        pattern:
            #"\s*(?:[+-]?\s*(?:\d*\.?\d+)\s*(?:pt|em|ex|in|bp|pc|cm|mm|sp|dd|cc|mu|filll|fill|fil)|\\[a-zA-Z]+)(?:\s*(?:plus|minus)\s*[+-]?\d*\.?\d+\s*(?:pt|em|ex|in|bp|pc|cm|mm|sp|dd|cc|mu|filll|fill|fil))*"#
    )

    static let headings: Set<String> = ["section", "subsection", "subsubsection", "paragraph"]
    static let text: Set<String> = [
        "textbf", "textit", "emph", "underline", "textrm", "textsf", "texttt", "textsc", "textnormal",
        "textsuperscript", "textsubscript", "mbox", "ref", "eqref", "pageref", "label", "url", "textcolor",
        "cite", "colorbox", "fbox", "framebox", "phantom", "ensuremath",
    ]
    static let expressions: Set<String> = [
        "sqrt", "frac", "dfrac", "tfrac", "binom", "vec", "hat", "overline", "bar", "dot", "mathbf", "mathrm",
        "mathbb", "mathcal", "sum", "int", "prod", "lim", "infty", "times", "pm", "leq", "geq", "neq", "to",
        "rightarrow", "Leftarrow", "Rightarrow", "approx", "cdot", "partial", "nabla", "forall", "exists", "alpha",
        "beta", "gamma", "delta", "epsilon", "theta", "lambda", "mu", "pi", "rho", "sigma", "tau", "phi", "omega",
        "Gamma", "Delta", "Theta", "Lambda", "Pi", "Sigma", "Phi", "Omega",
    ]
    static let environments: Set<String> = [
        "equation", "align", "alignat", "gather", "multline", "flalign", "displaymath", "itemize", "enumerate",
        "description", "quote", "quotation", "center", "flushleft", "flushright", "verse", "tabular", "table",
        "figure", "minipage", "abstract", "proof", "theorem", "lemma", "definition", "matrix", "pmatrix", "bmatrix",
        "vmatrix", "cases", "aligned", "array", "thebibliography", "lstlisting", "verbatim", "tikzpicture", "scope",
    ]
    static let inner: Set<String> = ["matrix", "pmatrix", "bmatrix", "vmatrix", "cases", "aligned", "array"]
    // Grammar affects typesetting, never the boundaries exposed to TextKit.
    static let formulaEnvironments = inner.union(displayedRows).union([
        "equation", "displaymath", "math", "eqnarray", "split", "smallmatrix", "alignedat", "gathered",
        "CD", "Vmatrix", "Bmatrix", "alignat", "flalign", "multline",
    ])
    static let structured = inner.union(EditableText.environments).union([
        "equation", "align", "alignat", "gather", "multline", "flalign", "displaymath", "math", "eqnarray",
        "tabular", "tabularx", "tabulary", "longtable", "table", "figure", "minipage", "picture", "tikzpicture",
        "verbatim", "Verbatim", "lstlisting", "minted", "algorithm", "algorithmic", "split", "subfigure",
        "subtable", "rubric",
        "smallmatrix", "alignedat", "gathered", "CD", "Vmatrix", "Bmatrix", "pspicture", "filecontents",
    ])
    // Preserve the native TeX grammar when importing these environments.
    // In the editor only the opening arguments and closing tag are atomic.
    static let literals: Set<String> = ["lstlisting", "verbatim", "Verbatim", "minted"]
    static let native = literals.union(formulaEnvironments).union(["picture", "pspicture", "rubric", "algorithm", "algorithmic", "figure", "table", "tabular",
                                        "tabularx", "tabulary", "longtable", "subfigure", "subtable", "tikzpicture"])
    static let lists: Set<String> = ["itemize", "enumerate", "description", "list", "thebibliography"]
    static let openingArgs = [
        "multicols": 1, "list": 2, "thebibliography": 1, "spacing": 1, "adjustwidth": 2, "otherlanguage": 1,
        "wrapfigure": 2, "rubric": 1, "tabular": 1, "tabularx": 2, "tabulary": 2, "longtable": 1,
        "subfigure": 1, "subtable": 1, "block": 1, "exampleblock": 1, "alertblock": 1,
        "alignat": 1, "alignedat": 1, "array": 1, "minted": 1,
    ]
    static let optionalOpening: Set<String> = [
        "itemize", "enumerate", "description", "theorem", "proof", "lemma", "definition", "proposition",
        "corollary", "remark", "example", "tcolorbox", "mdframed", "frame", "block",
        "lstlisting", "Verbatim", "algorithm", "algorithmic", "figure", "table", "tabular", "tabularx",
        "tabulary", "longtable", "subfigure", "subtable", "tikzpicture", "scope",
        "aligned", "alignedat", "gathered", "array", "minted",
    ]
    static let names = try! NSRegularExpression(pattern: #"\\label\{([A-Za-z0-9:._-]+)\}"#)
    static func labels(_ text: String) -> [String] {
        let ns = text as NSString
        return names.matches(in: text, range: NSRange(location: 0, length: ns.length)).map {
            ns.substring(with: $0.range(at: 1))
        }
    }
    static let env = try! NSRegularExpression(pattern: #"\\(begin|end)\s*\{(\#(EnvironmentTree.identifier))\}"#)
    static func scan(
        _ full: NSString, _ custom: Declarations, splitEnvironments: Bool = false,
        splitBoxes: Bool = false, includeStructuredEdges: Bool = false
    ) -> [Int: (
        Int, Syntax
    )] {
        if full.range(of: "\\").location == NSNotFound { return [:] }
        let s = full as String
        var result = [Int: (Int, Syntax)]()
        let n = full.length
        func ch(_ i: Int) -> unichar { i < 0 || i >= n ? 0 : full.character(at: i) }
        func escaped(_ pos: Int) -> Bool {
            var p = pos
            while ch(p - 1) == 92 { p -= 1 }
            return (pos - p) % 2 == 1
        }
        func group(_ i: Int, _ left: unichar = 123, _ right: unichar = 125) -> Int? {
            guard ch(i) == left else { return nil }
            var level = 1
            var braces = 0
            var j = i + 1
            while j < n {
                let c = ch(j)
                if c == 0xfffc { return nil }
                if c == 92 {
                    j += 2
                    continue
                }
                if left == 91 {
                    if c == 123 { braces += 1 }
                    if c == 125 { braces -= 1 }
                    if braces > 0 {
                        j += 1
                        continue
                    }
                }
                if c == left { level += 1 }
                if c == right {
                    level -= 1
                    if level == 0 { return j + 1 }
                }
                j += 1
            }
            return nil
        }
        func substring(_ i: Int, _ j: Int) -> String { full.substring(with: NSRange(location: i, length: j - i)) }
        func openEnd(_ start: Int, _ key: String, _ name: String) -> Int? {
            var cursor = start
            let count = name == "tabular*" ? 2 : custom.environmentArgs[name] ?? openingArgs[key] ?? 0
            func spaces() -> Int {
                var k = cursor
                while ch(k) == 32 || ch(k) == 9 || ch(k) == 10 || ch(k) == 13 { k += 1 }
                return k
            }
            if let signature = custom.environmentSignature[name] {
                for kind in signature {
                    if kind == "o" {
                        if let a = group(spaces(), 91, 93) { cursor = a }
                    } else if kind == "s" {
                        if ch(spaces()) == 42 { cursor = spaces() + 1 }
                    } else {
                        guard let a = group(spaces()) else { return nil }
                        cursor = a
                    }
                }
                return cursor
            }
            if key == "picture" || key == "pspicture" {
                for _ in 0..<2 {
                    guard let a = group(spaces(), 40, 41) else { break }
                    cursor = a
                }
                return cursor
            }
            if EditableText.environments.contains(key) {
                if key.hasSuffix("minipage") {
                    for _ in 0..<3 { if let end = group(spaces(), 91, 93) { cursor = end } else { break } }
                    return group(spaces())
                }
                if optionalOpening.contains(key), let end = group(spaces(), 91, 93) { cursor = end }
                return cursor
            }
            if optionalOpening.contains(key) || custom.optionalEnvironmentArgs.contains(name)
                || custom.environmentArgs[name] == nil && !environments.contains(key)
            {
                if let end = group(spaces(), 91, 93) { cursor = end }
            }
            if key == "frame" && custom.slides && count == 0 {
                // The optional frame title and subtitle belong to the opening tag.
                for _ in 0..<2 { if let end = group(spaces()) { cursor = end } else { break } }
            } else if count == 0, custom.environmentArgs[name] == nil,
                !environments.contains(key), !structured.contains(key), !custom.environments.contains(name) {
                // Undeclared package environment. Only collect adjacent arguments,
                // not a braced paragraph starting on a subsequent line.
                while let end = group(cursor) ?? group(cursor, 91, 93) {
                    let content = substring(cursor, end)
                    if content.contains("\\begin") || content.contains("\\end") { break }
                    cursor = end
                }
            }
            for _ in 0..<count {
                guard let end = group(spaces()) else { return nil }
                cursor = end
            }
            return cursor
        }
        var listRanges = IndexSet()
        var literalRanges = IndexSet()
        var drawings = [Range<Int>]()
        for pair in EnvironmentTree.pairs(in: full) {
            let name = pair.name, key = pair.key
            let i = pair.open.location, start = NSMaxRange(pair.open)
            let pos = pair.close.location, end = NSMaxRange(pair.close)
            // A missing argument must not turn the entire body into a command.
            let opening = openEnd(start, key, name) ?? start
            let a = opening <= pos ? opening : start
            if splitBoxes && EditableText.environments.contains(key) {
                result[i] = (a-i, Syntax(name: key, display: false, environment: name, boxEdge: .start))
                result[pos] = (end-pos, Syntax(name: key, display: false, environment: name, boxEdge: .end))
            } else if splitEnvironments {
                let unknown = !environments.contains(key) && !custom.environments.contains(name)
                result[i] = (a-i, Syntax(name: key, display: false, environment: name, generic: unknown, edge: .start))
                result[pos] = (end-pos, Syntax(name: key, display: false, environment: name, generic: unknown, edge: .end))
                if lists.contains(key) { listRanges.insert(integersIn: a..<pos) }
                if literals.contains(key) { literalRanges.insert(integersIn: a..<pos) }
                if key == "tikzpicture" && !includeStructuredEdges { drawings.append(a..<pos) }
            } else if full.range(of: marker, options: [], range: NSRange(location: i, length: end-i)).location == NSNotFound {
                result[i] = (end-i, Syntax(name: key, display: true, math: inner.contains(key), environment: name,
                    generic: !environments.contains(key) && !custom.environments.contains(name)))
            }
        }
        var i = 0
        while i < n {
            defer { i += 1 }
            guard ch(i) == 92 && !escaped(i) && result[i] == nil && !literalRanges.contains(i) else { continue }
            if ch(i + 1) == 36 {
                result[i] = (2, Syntax(name: "dollar", display: false))
                continue
            }
            if ch(i + 1) == 40 || ch(i + 1) == 91 {
                let close: unichar = ch(i + 1) == 40 ? 41 : 93
                var j = i + 2
                while j < n && ch(j) != 0xfffc {
                    if ch(j) == 92 && ch(j + 1) == close && !escaped(j) {
                        result[i] = (j + 2 - i, Syntax(name: "delimited", display: close == 93))
                        break
                    }
                    j += 1
                }
                continue
            }
            var j = i + 1
            while (65...90).contains(ch(j)) || (97...122).contains(ch(j)) { j += 1 }
            if j == i + 1 {
                guard j < n, ch(j) != 0xfffc, ch(j) != 10, ch(j) != 13 else { continue }
                j = NSMaxRange(full.rangeOfComposedCharacterSequence(at: j))
            }
            let name = substring(i + 1, j)
            guard !["begin", "end", ")", "]"].contains(name) else { continue }
            if custom.exam && examItems.contains(name) {
                // exam defines \part locally as an item with optional points.
                // A following group belongs to the body, except on titled questions.
                func next(_ pos: Int) -> Int {
                    var k = pos
                    while ch(k) == 32 || ch(k) == 9 || ch(k) == 10 || ch(k) == 13 { k += 1 }
                    return k
                }
                if name.hasSuffix("titledquestion") {
                    guard let end = group(next(j)) else { continue }
                    j = end
                }
                let option = next(j)
                if ch(option) == 91 {
                    guard let end = group(option, 91, 93) else { continue }
                    j = end
                }
                result[i] = (j - i, Syntax(name: name, display: false, listItem: true))
                continue
            }
            if name == "item" && listRanges.contains(i) {
                var option = j
                while ch(option) == 32 || ch(option) == 9 { option += 1 }
                let end = group(option, 91, 93) ?? j
                result[i] = (end - i, Syntax(name: name, display: false, listItem: true))
                continue
            }
            if name == "verb" {
                if ch(j) == 42 { j += 1 }
                let delimiter = ch(j)
                guard delimiter > 32 && delimiter != 0xfffc else { continue }
                j += 1
                while j < n && ch(j) != delimiter && ch(j) != 10 && ch(j) != 0xfffc { j += 1 }
                if ch(j) == delimiter {
                    result[i] = (j + 1 - i, Syntax(name: name, display: false))
                    i = j
                }
                continue
            }
            if name == "put" || name == "multiput" || name == "line" || name == "vector" {
                var cursor = j
                while ch(cursor) == 32 { cursor += 1 }
                while let end = group(cursor, 40, 41) { cursor = end }
                if name == "multiput", let end = group(cursor) { cursor = end }
                if cursor > j {
                    if name == "line" || name == "vector", let end = group(cursor) { cursor = end }
                    result[i] = (cursor-i, Syntax(name: name, display: false))
                    continue
                }
            }
            let heading = headings.contains(name)
            let math = expressions.contains(name) || extraMath.contains(name)
            let count = custom.commands[name] ?? required[name]
            let alias = custom.layoutAliases[name]
            let flow = vertical.contains(alias ?? name) || horizontal.contains(alias ?? name)
            let letter = (65...90).contains(ch(i + 1)) || (97...122).contains(ch(i + 1))
            let generic =
                letter && !flow && !heading && !math && !text.contains(name)
                && !["LaTeX", "TeX", "ldots", "dots", "today"].contains(name) && custom.commands[name] == nil
            if ch(j) == 42 && (letter || name == "\\") { j += 1 }
            if ["vskip", "hskip", "kern"].contains(name) {
                guard
                    let m = rawLength.firstMatch(
                        in: s, options: .anchored, range: NSRange(location: j, length: n - j))
                else { continue }
                j = NSMaxRange(m.range)
            }
            if flow && count == nil && ch(j) == 123 && ch(j + 1) == 125 { j += 2 }
            var read = 0
            var titleStart: Int?
            var complete = true
            while true {
                var k = j
                while ch(k) == 32 || ch(k) == 9 || ch(k) == 10 || ch(k) == 13 { k += 1 }
                let optional =
                    !flow
                    || [
                        "pagebreak", "nopagebreak", "color", "linebreak", "nolinebreak", "\\", "footnote",
                        "footnotemark", "footnotetext", "marginpar", "twocolumn", "chapter", "part", "bibitem",
                    ].contains(name) || alias != nil
                if ch(k) == 91 && optional
                    && ((count.map { read < $0 } ?? true) || (read == 0 && custom.commands[name] != nil))
                    && (letter || name == "\\")
                {
                    guard let end = group(k, 91, 93) else {
                        complete = false
                        break
                    }
                    j = end
                } else if ch(k) == 123 && (count.map { read < $0 } ?? (!flow || name == "twocolumn")) {
                    guard let end = group(k) else {
                        complete = false
                        break
                    }
                    if splitBoxes && EditableText.frames.contains(name) { titleStart = k + 1 }
                    j = end
                    read += 1
                } else if let count, read < count, k < n, ch(k) != 125, ch(k) != 0xfffc, ch(k) != 36, ch(k) != 37 {
                    // TeX also accepts a single token, e.g. \frac12 or \vspace\fill.
                    if ch(k) == 92 {
                        var end = k + 1
                        while (65...90).contains(ch(end)) || (97...122).contains(ch(end)) { end += 1 }
                        if end == k + 1 {
                            guard end < n, ch(end) != 0xfffc else {
                                complete = false
                                break
                            }
                            end = NSMaxRange(full.rangeOfComposedCharacterSequence(at: end))
                        }
                        j = end
                    } else if !flow && ch(k) != 93 {
                        j = NSMaxRange(full.rangeOfComposedCharacterSequence(at: k))
                    } else {
                        break
                    }
                    read += 1
                } else {
                    break
                }
            }
            guard complete, read >= (count ?? 0) else { continue }
            let titleEnd = j - 1
            if heading && j + 6 < n && substring(j, j + 6) == "\\label", let end = group(j + 6) { j = end }
            if splitBoxes, !heading, let start = titleStart, ch(titleEnd) == 125, start <= titleEnd {
                result[i] = (start - i, Syntax(name: name, display: false, boxEdge: .start))
                result[titleEnd] = (1, Syntax(name: name, display: false, boxEdge: .end))
                continue
            }
            result[i] = (
                j - i, Syntax(name: name, display: heading, math: math, generic: generic, flowAlias: alias)
            )
        }
        for range in drawings {
            splitDrawing(full, range, &result)
        }
        return result
    }
}
extension MuXDocument {
    var labels: [String] {
        var all = [String]()
        for t in tokens() {
            if let b = t.block { all += b.labels }
            if t.isSource { all += Syntax.labels(t.text) }
        }
        return all
    }
}
