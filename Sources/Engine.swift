import AppKit
import CoreGraphics

struct Problem: LocalizedError {
    var message: String
    init(_ s: String) { message = s }
    var errorDescription: String? { message }
}
let fm = FileManager.default
let supportDir = fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
let libraryDir: URL = {
    #if MUX_TESTS
    return fm.temporaryDirectory.appendingPathComponent("MuX-test-" + UUID().uuidString)
    #else
    return supportDir.appendingPathComponent("MuX/Library")
    #endif
}()
let texbin = "/Library/TeX/texbin"
struct Library {
    var entries = [LibraryEntry]()
    var custom = [Resource]()
    var all: [Resource] { builtins + custom }
    static func load() -> Library {
        let entries = (try? entriesOnDisk()) ?? []
        guard let data = try? Data(contentsOf: libraryDir.appendingPathComponent("index.json")),
            let list = try? JSONDecoder().decode([Resource].self, from: data)
        else { return Library(entries: entries) }
        return Library(entries: entries, custom: list.filter { $0.valid && $0.custom })
    }
    mutating func add(_ url: URL, desc: String) throws {
        let r = Resource(
            name: url.deletingPathExtension().lastPathComponent, desc: desc,
            cls: url.pathExtension.lowercased() == "cls", custom: true)
        guard r.valid, ["cls", "sty"].contains(url.pathExtension.lowercased()) else {
            throw Problem("파일 이름은 영문, 숫자, -, _, + 만 사용할 수 있습니다.")
        }
        guard !builtins.contains(where: { $0.file == r.file }), !["amsmath.sty", "xcolor.sty"].contains(r.file)
        else { throw Problem("기본 제공 파일과 같은 이름입니다.") }
        let data = try Data(contentsOf: url)
        try fm.createDirectory(at: libraryDir, withIntermediateDirectories: true)
        try data.write(to: libraryDir.appendingPathComponent(r.file), options: .atomic)
        custom.removeAll { $0.file == r.file }
        custom.append(r)
        try JSONEncoder().encode(custom).write(
            to: libraryDir.appendingPathComponent("index.json"), options: .atomic)
    }
}

struct Cell {
    var page: Int
    var x, y, w, h, d: CGFloat  // baseline y measured down from top in PDF points
    var rect: CGRect { CGRect(x: x, y: y - h, width: max(w, 1), height: h + d) }
}
struct Layout {
    var data: Data
    var pdf: CGPDFDocument
    var tokens: [Token]
    var cells: [Cell]
    var sizes: [CGSize]
    var warnings: String
    var metrics: PageMetrics?
    var bands = BandMetrics()
    var displayRows = [Int: [Cell]]()
    var captionBaselines = [Int: [Int: [CGFloat]]]()
    var rowY = [Int: [Int: CGFloat]]()
    var textBoxes = [Int: Cell]()
    var fragments = [Int: [Cell]]()
    var tableRows = [Int: [Int: Cell]]()
    var imageSlices = [Int: [Int: [Cell]]]()
    var captionPages = [Int: [Int: Int]]()
    var imageCells = [Int: [Int: Cell]]()
}
struct TeX {
    var settings: Settings
    var tokens: [Token]
    var library: Library
    var mapping = true
    var bibliographyBase = "references"

    func source() throws -> String {
        let profile = settings.classProfile
        let p = try profile.parsed()
        guard p.cls == settings.cls, p.names == settings.packages else {
            throw Problem("클래스와 Preamble 설정이 일치하지 않습니다.")
        }
        var src = "% !TeX program = xelatex\n% MuX | typesetting source\n"
        src += AppFonts.setup(profile)
        // A class or embedded style may load a package before the preamble.
        // Deliver its options at that first load, without modifying user files.
        if !profile.resources.isEmpty && p.packages.contains(where: { !$0.options.isEmpty }) {
            let deps = Set(profile.resources.filter { !ProjectFiles.isFont($0.key) }.values.flatMap(ProjectFiles.references))
            for line in p.packages where !line.options.isEmpty && !line.options.contains("\\") {
                for name in line.names where deps.contains(name + ".sty") {
                    src += "\\PassOptionsToPackage{\(line.options)}{\(name)}\n"
                }
            }
        }
        // The default packages must be loaded before declarations like
        // \definecolor. Mark only the automatically inserted line for reimport.
        var config = p.text
        let defaults = ["amsmath", "xcolor"].filter { !p.names.contains($0) }
        if !defaults.isEmpty {
            let index = config.index(config.startIndex, offsetBy: p.header.span.upperBound)
            config.insert(
                contentsOf: "\n\\usepackage{\(defaults.joined(separator:","))}% MuX | auto\n", at: index)
        }
        src += "% MuX | preamble\n" + config + "\n% MuX | helpers\n"
        if !p.names.contains("amssymb") && !p.names.contains("amsfonts")
            && (p.text.contains("\\mathbb")
                || tokens.contains(where: { $0.isSource && $0.text.contains("\\mathbb") }))
        {
            src += "\\ifdefined\\mathbb\\else\\usepackage{amsfonts}\\fi\n"
        }
        src += extraPackages
        if p.names.contains("cochineal") {
            // Cochineal's circled-text face is requested without the .otf
            // extension and is usually only present inside TeX Live.
            src += "\\ifdefined\\defaultfontfeatures\\defaultfontfeatures[Cochineal-Roman]{Extension=.otf}\\fi\n"
        }
        if tokens.contains(where: { $0.latex?.name == "tcolorbox" && $0.style.frameEdit?.inText == true }) {
            src += "\\tcbuselibrary{breakable}\n"
        }
        src += commandHelpers
        src += listingMarks
        src += bandFonts(config)
        src += #"""
            \def\MuXBoundary#1#2{}
            \def\MuXFrameStyle#1#2{}
            \def\MuXObject#1#2{}
            \def\MuXAtLeast#1{\ifdim\totalheight>#1 \totalheight\else#1\fi}
            \protected\long\def\MuXMinHeight#1#2{\begingroup
              \setbox\MuXBoxContent=\hbox{#2}%
              \ifdim\dimexpr\ht\MuXBoxContent+\dp\MuXBoxContent\relax<#1\relax
                \vbox to#1{\box\MuXBoxContent\vfil}%
              \else\box\MuXBoxContent\fi\endgroup}
            \protected\long\def\MuXHeading#1{{\MuXEnter#1}}
            \long\def\MuXSpan#1#2#3{{#3}}
            \protected\long\def\MuXInlineFrame#1{{\fboxsep=\MuXFramePad\relax #1}}
            \def\MuXDefine#1#2#3#4#5{\if\relax\detokenize{#4}\relax\expandafter\def\csname MuXFont#1\endcsname{#5}\else\expandafter\def\csname MuXFont#1\endcsname{\MuXSelect{#1}{#4}{#5}}\fi}
            \def\MuXSelect#1#2#3{\XeTeXinterchartokenstate=0\relax\ifcsname MuXRaw#1:#3\endcsname\else\global\expandafter\font\csname MuXRaw#1:#3\endcsname="#2" at #3pt\relax\fi\csname MuXRaw#1:#3\endcsname}
            \let\MuXFaceBase\normalfont
            \def\MuXFaceA{\MuXFaceBase}
            \def\MuXFaceB{\MuXFaceBase\bfseries}
            \def\MuXFaceC{\MuXFaceBase\itshape}
            \def\MuXFaceD{\MuXFaceBase\bfseries\itshape}
            """# + "\n"
        src += #"""
            \newbox\MuXBox
            \newbox\MuXBoxContent
            \newbox\MuXFloatBox
            \protected\long\def\MuXTextBox#1#2#3#4#5{\begingroup
              \setbox\MuXBoxContent=\hbox{\parbox{#1bp}{#5}}%
              \fboxsep=5bp\relax\fboxrule=#3bp\relax
              \colorlet{MuXInnerInk}{.}\color[HTML]{#4}%
              \fbox{\color{MuXInnerInk}\vbox to \ifdim\dimexpr\ht\MuXBoxContent+\dp\MuXBoxContent\relax>#2bp
                \dimexpr\ht\MuXBoxContent+\dp\MuXBoxContent\relax\else#2bp\fi
                {\box\MuXBoxContent\vfil}}\endgroup}
            \newbox\MuXInk
            \def\MuXStroke#1{\setbox\MuXInk=\hbox{#1}\rlap{\raise.28em\hbox{\vrule width\wd\MuXInk height.045em}}\box\MuXInk}
            \edef\MuXFramePad{\the\fboxsep}
            \edef\MuXFrameRule{\the\fboxrule}
            \setlength{\fboxsep}{0pt}
            \raggedbottom
            \begin{document}
            \edef\MuXIndent{\the\parindent}
            """# + "\n"
        src += "\\colorlet{MuXBodyColor}{.}\n"
        if mapping {
            src += #"""
                \newwrite\MuXStream\immediate\openout\MuXStream=layout.txt
                \makeatletter
                \immediate\write\MuXStream{S \baselinestretch}
                \immediate\write\MuXStream{H \number\headsep\space\number\footskip\space\number\dimexpr\f@size pt\relax\space\number\dimexpr1in+\hoffset+\evensidemargin\relax\space\if@twoside 1\else 0\fi}
                \immediate\write\MuXStream{P \number\paperwidth\space\number\paperheight\space\number\dimexpr1in+\hoffset+\oddsidemargin\relax\space\number\dimexpr1in+\voffset+\topmargin+\headheight+\headsep\relax\space\number\textwidth\space\number\textheight\space\number\columnsep\space\number\parindent\space\number\dimexpr\parskip\relax\space\if@twocolumn 2\else 1\fi}
                \makeatother
                \def\MuXTraceRow#1{\pdfsavepos\write\MuXStream{D #1 \number\MuXPage\space\number\pdflastxpos\space\number\pdflastypos}}
                \def\MuXBoxMark#1{\pdfsavepos\edef\MuXTag{\noexpand\write\MuXStream{#1 \noexpand\number\noexpand\MuXPage\space\noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number\linewidth}}\MuXTag}
                \newcount\MuXPage
                \AddToHook{shipout/before}{\global\advance\MuXPage by 1}
                \long\def\FC#1#2{\leavevmode\setbox\MuXBox=\hbox{#2}\pdfsavepos\edef\MuXTag{\noexpand\write\MuXStream{#1 \noexpand\number\noexpand\MuXPage\space\noexpand\number\noexpand\pdflastxpos\space\noexpand\number\noexpand\pdflastypos\space\number\wd\MuXBox\space\number\ht\MuXBox\space\number\dp\MuXBox}}\MuXTag\box\MuXBox}
                """# + "\n"
        } else {
            src += "\\long\\def\\FC#1#2{\\leavevmode\\hbox{#2}}\n"
        }
        src += drawingHelpers
        let groups = BoxGroup.collect(tokens, tokens.indices.filter { tokens[$0].latex?.boxEdge != nil })
        var flows = [Int: BoxGroup]()
        var wrappers = Set<Int>()
        var moving = [Int: Placement]()
        for group in groups {
            let first = group.layers[0]
            if let position = group.pair.start.style.frameEdit?.position { moving[first] = position }
            if group.pair.start.style.frameEdit?.inText == true {
                if let name = group.pair.start.latex?.name, FrameLayout.pagedEnvironments.contains(name) {
                    continue
                }
                flows[first] = group
                wrappers.formUnion(group.layers.dropFirst())
            }
        }
        if !flows.isEmpty || tokens.contains(where: { $0.block?.inText == true }) {
            src += paginationHelpers
        }
        src += marks
        var names = [String: String]()
        var checked = Set<Style>()
        var defs = ""
        var body = ""
        var open = false
        var lastStyle = ""
        var declaredSize: String?
        var list: String?
        var prior: Token?
        var depth = 0
        // Save the enclosing paragraph while laying out a nested text frame.
        var frames = [(index: Int, open: Bool, list: String?, size: String?, block: Bool, frame: FrameLayout)]()
        var endedEnvironment = false
        var hasMappedBody = false
        let suppressed = separators
        var prepared = [(Int, Placement?, String)]()
        var surrounding = [Int: String]()
        func font(_ t: Token) -> String {
            let s = t.style
            let inherited = t.korean ? s.koreanFace == nil : s.autoFace
            let base = ["\\MuXFaceA", "\\MuXFaceB", "\\MuXFaceC", "\\MuXFaceD"][
                (s.bold ? 1 : 0) + (s.italic ? 2 : 0)]
            if inherited && s.familyCode == -1 { return base }
            let choice = Typeface(s, korean: t.korean)
            let raw = inherited ? "" : choice.xeName
            let dimension = inherited ? base : (s.autoSize ? "\\csname f@size\\endcsname" : String(s.size))
            let key = "\(s.familyCode):\(choice.variant):\(raw):\(dimension)"
            if let n = names[key] { return n }
            let index = names.count
            let n = "\\csname MuXFont\(index)\\endcsname"
            names[key] = n
            defs += "\\MuXDefine{\(index)}{\(s.familyCode)}{\(choice.variant)}{\(raw)}{\(dimension)}%\n"
            return n
        }
        func close() {
            if open {
                body += "\\par\\endgroup\n"
                open = false
                lastStyle = ""
                declaredSize = nil
            }
        }
        let native = nativeRanges
        let boundaries = tokens.environmentEnds()
        var through = -1
        for (idx, t) in tokens.enumerated() {
            if idx <= through { continue }
            if let end = native[idx] {
                close()
                if let active = list { body += "\\end{\(active)}\n"; list = nil }
                if !mapping {
                    var start = idx
                    for i in idx...end where tokens[i].block != nil {
                        let raw = tokens[start..<i].map(\.text).joined()
                        if !raw.isEmpty { body += "\\MuXBoundary{\(start)}{\(Data(raw.utf8).base64EncodedString())}%\n" }
                        body += try tokens[i].block!.archiveMarker(i)
                        start = i+1
                    }
                    let raw = tokens[start...end].map(\.text).joined()
                    body += "\\MuXBoundary{\(start)}{\(Data(raw.utf8).base64EncodedString())}%\n"
                }
                if settings.cls == "curve" && t.latex?.name == "rubric" {
                    body += "\\makerubric{mux-rubric-\(idx)}%\n"
                } else { body += try nativeText(idx,end,boundaries:boundaries,font:font) + "\n" }
                through = end
                hasMappedBody = true
                endedEnvironment = true
                prior = nil
                continue
            }
            let s = t.style
            guard !checked.insert(s).inserted || s.valid else { throw Problem("지원하지 않는 서식입니다.") }
            if let b = t.block {
                if !mapping {
                    body += try b.archiveMarker(idx)
                }
                if b.isFloat && frames.isEmpty {
                    close()
                    if let active = list {
                        body += "\\end{\(active)}\n"
                        list = nil
                    }
                    let item = try blockSource(b, idx, font, asFloat: true)
                    body += """
                        \\begin{figure}[\(b.floatOptions)]
                        \\centering
                        \\setbox\\MuXFloatBox=\\hbox{\\FC{\(idx)}{\(item)}}%
                        \\ifdim\\dimexpr\\ht\\MuXFloatBox+\\dp\\MuXFloatBox\\relax>\\textheight
                          \\FC{Z \(idx)}{\\resizebox*{!}{.98\\textheight}{\\box\\MuXFloatBox}}%
                        \\else\\leavevmode\\box\\MuXFloatBox\\fi
                        \\end{figure}

                        """
                    prior = nil
                    endedEnvironment = true
                    hasMappedBody = true
                    continue
                }
                if let position = b.position {
                    let item = try blockSource(b, idx, font)
                    prepared.append((idx, position, "\\FC{\(idx)}{\(item)}"))
                }
                if b.position?.reserve == false { continue }
            }
            if suppressed.contains(idx) {
                let kind = t.newline ? "n" : t.text == "\t" ? "t" : "s"
                body += "\\MuXSeparator{\(idx)}{\(kind)}%\n"
                continue
            }
            if t.latex?.boxEdge == .end {
                guard let outer = frames.popLast(), tokens[outer.index].latex?.name == t.latex?.name else {
                    throw Problem("텍스트 상자의 시작과 끝이 일치하지 않습니다.")
                }
                if wrappers.contains(outer.index) {
                    let marker = Data(t.text.utf8).base64EncodedString()
                    body += "\\MuXBoundary{\(idx)}{\(marker)}%\n"
                    continue
                }
                if idx == outer.index + 1 {
                    body += "\\FC{\(idx)}{\\strut\\kern.2em}%\n"
                }
                if outer.frame.paragraph {
                    close()
                    if let list { body += "\\end{\(list)}%\n" }
                    depth -= 1
                }
                let marker = Data(t.text.utf8).base64EncodedString()
                let first = outer.index
                let end = flows[first] != nil ? "\\MuXFinishSplit " : t.text
                body +=
                    outer.frame.beforeEnd + end + outer.frame.afterEnd
                    + "\\endgroup\\MuXBoundary{\(idx)}{\(marker)}%\n"
                if let p = moving[first], let original = surrounding.removeValue(forKey: first) {
                    let saved = "\\begingroup\\MuXEnter " + body + "\\endgroup"
                    prepared.append((first, p, saved))
                    body = original + (p.reserve ? "\\phantom{\\copy\(boxName(first))}%\n" : "")
                }
                open = outer.open
                list = outer.list
                declaredSize = outer.size
                lastStyle = ""
                prior = nil
                endedEnvironment = outer.block
                continue
            }
            let flowBlock = t.block?.inText == true
            let floating = moving[idx]
            if let box = t.latex, box.boxEdge == .start, box.environment != nil, !box.name.hasSuffix("minipage"),
                floating == nil && flows[idx] == nil && !wrappers.contains(idx)
            {
                close()
                if let active = list {
                    body += "\\end{\(active)}%\n"
                    list = nil
                }
            }
            if t.latex?.verticalFlow == true {
                try validateSource(t.text)
                close()
                if let active = list {
                    body += "\\end{\(active)}\n"
                    list = nil
                }
                let edge = t.latex?.edge
                let code = "\\MuXFlow{\(idx)}{\(t.text)}"
                if let syntax = t.latex,
                    syntax.literalListing || syntax.environment == "frame" && edge != nil
                    || syntax.environment == "abstract" && p.cls == "acmart" && edge != nil
                {
                    // Verbatim readers and frame/abstract collectors look
                    // for a literal end tag, outside any macro argument.
                    if !mapping {
                        body += "\\MuXBoundary{\(idx)}{\(Data(t.text.utf8).base64EncodedString())}%\n"
                    }
                    if mapping && syntax.literalListing { body += flowAnchor(idx) }
                    body += t.text + "\n"
                } else if t.latex?.multiDisplay == true {
                    // Keep the AMS alignment intact and let TeX break between rows.
                    body += "\\begingroup"
                    if !p.text.contains("\\allowdisplaybreaks") { body += "\\allowdisplaybreaks[1]" }
                    if mapping { body += "\\everymath\\expandafter{\\the\\everymath\\MuXTraceRow{\(idx)}}" }
                    body += code + "\\endgroup%\n"
                    hasMappedBody = true
                } else if let edge, let name = t.latex?.environment, t.latex?.generic == true {
                    // An unavailable package must not swallow the enclosed content.
                    let fallback = edge == .start ? "\\begingroup" : "\\endgroup"
                    body += "\\MuXMaybe{\(idx)}{\(name)}{\(code)}{\(fallback)}%\n"
                } else {
                    if mapping && p.cls == "curve" && edge == nil {
                        body += flowAnchor(idx)
                        hasMappedBody = true
                    }
                    body += code + "%\n"
                }
                let emptyParagraph = edge == .start &&
                    ["quote", "quotation", "center", "flushleft", "flushright", "verse"].contains(t.latex?.name ?? "")
                if emptyParagraph || t.latex?.listItem == true && t.latex?.name == "item",
                    let next = tokens.indices[(idx+1)...].first(where: { !suppressed.contains($0) }),
                    tokens[next].latex?.edge == .end || tokens[next].latex?.listItem == true {
                    // Measure the blank body on its own line, even if the
                    // only source characters inside are suppressed separators.
                    body += mapping ? "\\FC{\(idx)}{\\strut}%\n" : "\\leavevmode\\strut%\n"
                    hasMappedBody = true
                }
                if t.latex?.name == "tcblower" {
                    // tcolorbox opens a separate group for the lower panel.
                    body += "\\MuXEnter%\n"
                } else if edge == .start {
                    body += "\\MuXEnter%\n"
                    depth += 1
                } else if edge == .end {
                    depth = max(0, depth - 1)
                }
                endedEnvironment = edge == .end || t.latex?.multiDisplay == true
                prior = nil
                continue
            }
            // A caret after a closing tag must not force an extra page.
            if t.length == 0 && endedEnvironment && hasMappedBody { continue }
            hasMappedBody = true
            endedEnvironment = false
            if t.display && !flowBlock {
                close()
                body += "\\vskip 6pt\n"
            }
            let blockFrame =
                t.latex.map { $0.boxEdge == .start && $0.environment != nil && !$0.name.hasSuffix("minipage") }
                ?? false
            if !open && (!blockFrame || floating != nil || flows[idx] != nil) && !wrappers.contains(idx)
                && floating?.reserve != false
            {
                let kind = t.display ? nil : s.list
                if kind != list {
                    if let list { body += "\\end{\(list)}\n" }
                    if let kind {
                        body += "\\begin{\(kind)}\\setlength{\\itemsep}{2pt}\\setlength{\\parsep}{0pt}\n"
                    }
                    list = kind
                }
                if kind != nil { body += "\\item " }
                let alignment = t.display && !flowBlock ? 1 : s.align
                let first = t.latex?.flowAlias ?? t.latex?.name
                let customIndent =
                    first == "noindent" || first == "indent" || Syntax.alignmentSwitches.contains(first ?? "")
                body +=
                    "\\begingroup"
                    + [
                        depth > 0 ? "\\MuXEnvAlign" : "\\raggedright", "\\centering", "\\raggedleft",
                        "\\emergencystretch=2em\\relax",
                    ][alignment]
                    + (customIndent
                        ? "\\parindent=\\MuXIndent\\relax%\n"
                        : !t.display && kind == nil && (alignment == 0 || alignment == 3) && !t.newline
                            && !t.text.isEmpty ? "\\parindent=\\MuXIndent\\relax\\indent%\n" : "\\noindent%\n")
                open = true
            }
            if let box = t.latex, box.boxEdge == .start {
                try validateSource(t.text)
                if floating != nil {
                    surrounding[idx] = body
                    body = ""
                }
                var frame = try FrameLayout(t, index: idx, mapping: mapping, block: blockFrame)
                if wrappers.contains(idx) || flows[idx] != nil {
                    frame.start = ""
                    if let edit = t.style.frameEdit {
                        let tag = try JSONEncoder().encode(edit).base64EncodedString()
                        frame.start = "\\MuXFrameStyle{\(idx)}{\(tag)}"
                    }
                    if let group = flows[idx] { frame.start += try splitFrame(group) }
                    frame.beforeEnd = ""
                    frame.afterEnd = ""
                    frame.paragraph = flows[idx] != nil
                } else if let p = floating, blockFrame {
                    // Use the actual width of the moved environment, even
                    // when its original location was inside a narrower list.
                    let source = try FrameLayout(t, index: idx, mapping: false, block: true)
                    frame.start =
                        (mapping ? "\\FC{B \(idx)}{" : "") + "\\begin{minipage}{\(ratio(p.width))bp}" + source.start
                    frame.afterEnd = source.afterEnd + "\\end{minipage}" + (mapping ? "}" : "")
                }
                frames.append((idx, open, list, declaredSize, blockFrame, frame))
                let marker = Data(t.text.utf8).base64EncodedString()
                if wrappers.contains(idx) {
                    body += "\\MuXBoundary{\(idx)}{\(marker)}" + frame.start + "%\n"
                    continue
                }
                body +=
                    "\\MuXBoundary{\(idx)}{\(marker)}\\begingroup\\fboxsep=\\MuXFramePad\\relax "
                    + frame.start + "%\n"
                body += "\\fboxsep=0pt\\relax \\fboxrule=\\MuXFrameRule\\relax "
                if frame.paragraph {
                    open = false
                    list = nil
                    depth += 1
                    body += "\\MuXEnter%\n"
                }
                prior = nil
                lastStyle = ""
                continue
            }
            let size = Double(s.size)
            let lead = String(format: "%.2f", size * 1.58)
            let sizeCode =
                s.autoSize
                ? "\\"
                    + (s.relativeSize ?? declaredSize ?? (depth > 0 ? "MuXEnvSize" : "normalsize"))
                : "\\fontsize{\(s.size)}{\(lead)}\\selectfont"
            let style = sizeCode + (s.autoColor ? "\\color{MuXBodyColor}" : "\\color[HTML]{\(s.color)}")
            if let prev = prior, !prev.display && !prev.newline && !t.newline && !t.text.isEmpty {
                if prev.space {
                    body += "\\hskip0pt plus 1.4pt minus .4pt\\relax "
                } else if !t.space && (prev.korean || t.korean || prev.text == "-")
                    && !"，。.,?!:;)]}’”".contains(t.text) && !"([{‘“".contains(prev.text)
                {
                    body += "\\hskip0pt plus .25pt\\relax "
                }
            }
            if style != lastStyle && !t.newline && !t.text.isEmpty {
                body += style + "%\n"
                lastStyle = style
            }
            if t.latex?.horizontalFlow == true {
                try validateSource(t.text)
                if ["hfill", "hrulefill", "dotfill"].contains(t.latex?.flowAlias ?? t.latex?.name ?? ""),
                    s.align == 0
                {
                    body += "\\rightskip=0pt plus 1em\\relax "
                }
                body += "\\MuXFlow{\(idx)}{\(t.text)}%\n"
                let name = t.latex?.flowAlias ?? t.latex!.name
                if Syntax.faceSwitches.contains(name) { body += "\\let\\MuXFaceBase\\relax%\n" }
                if Style.relative.contains(name) { declaredSize = name }
                if name == "color" { body += "\\colorlet{MuXBodyColor}{.}%\n" }
                prior = nil
                continue
            }
            var item = ""
            if let b = t.block {
                item = b.position != nil ? "" : try blockSource(b, idx, font)
            } else if let syntax = t.latex {
                if let wrapped = try wrappedCommand(t, idx) {
                    body += wrapped
                    prior = t
                    continue
                }
                if let text = t.simpleHangul {
                    var fontStyle = s
                    if syntax.name == "textbf" { fontStyle.bold = true }
                    if ["emph", "textit"].contains(syntax.name) { fontStyle.italic = true }
                    let face = font(Token(text: "한", start: 0, length: 1, style: fontStyle))
                    item = "\\\(syntax.name){\(face) \(text)}"
                } else {
                    item = try commandCode(syntax, t.text, idx)
                }
                if !mapping && EditableText.inlineCommands.contains(syntax.name) {
                    item = "\\MuXLiteral{\(Data(t.text.utf8).base64EncodedString())}{\(item)}"
                }
            } else if t.math != 0 {
                var expr = t.expression
                if expr.contains("\n") {
                    let lines = expr.components(separatedBy: "\n").filter {
                        !$0.trimmingCharacters(in: .whitespaces).isEmpty
                    }
                    expr =
                        expr.contains("\\begin")
                        ? lines.joined(separator: " ")
                        : "\\begin{gathered}" + lines.joined(separator: "\\\\") + "\\end{gathered}"
                }
                try validateSource(expr)
                item = (s.bold ? "\\boldmath" : "") + "$" + (t.display ? "\\displaystyle " : "") + expr + "$"
            } else if t.space {
                item = "\\kern\(t.text == "\t" ? "1.36" : ".33")em"
            } else if !t.newline && !t.text.isEmpty {
                let value = t.text.unicodeScalars.map { scalar -> String in
                    if scalar.value < 32 || "\\{}%#$&^_~".unicodeScalars.contains(scalar) {
                        return "\\char\(scalar.value)\\relax "
                    }
                    return String(scalar)
                }.joined()
                item = font(t) + " " + value
            }
            if t.display && t.math == 0 { /* The minipage provides its own dimensions. */
            } else if !item.isEmpty {
                if s.under { item = "\\underline{\(item)}" }
                if s.strike { item = "\\MuXStroke{\(item)}" }
                if !s.bg.isEmpty {
                    item = "\\colorbox[HTML]{\(s.bg)}{\\vrule height.87em depth.23em width0pt \(item)}"
                }
                item = "\\vrule height.97em depth.32em width0pt " + item
            } else if lastStyle.isEmpty {
                item = sizeCode + "\\vrule height.97em depth.32em width0pt"
            }
            if flowBlock {
                body += item + "%\n"
            } else if t.block?.position != nil {
                body += "\\phantom{\\copy\(boxName(idx))}%\n"
            } else if t.length == 0 && !mapping {
                body += "\\leavevmode\\hbox{\(item)}%\n"
            } else {
                body += "\\FC{\(idx)}{\(item)}%\n"
            }
            if t.newline && frames.last(where: { !wrappers.contains($0.index) })?.frame.paragraph == false {
                body += "\\space "
            } else if t.newline || (t.display && !flowBlock && idx + 1 < tokens.count && !tokens[idx + 1].newline) {
                close()
            }
            prior = t
        }
        close()
        if let list { body += "\\end{\(list)}\n" }
        guard frames.isEmpty else { throw Problem("닫히지 않은 텍스트 상자가 있습니다.") }
        let (setup, finish) = placeBoxes(prepared)
        return src + defs + setup + body + bibliographySource + finish + "\\end{document}\n"
    }

    func render(cache: CompileCache = CompileCache(), ticket: CompileTicket = CompileTicket()) throws -> Layout {
        if cache.settings == settings, let hit = cache.last, hit.tokens == tokens, library.custom.isEmpty {
            cache.passes = 0
            cache.bibRuns = 0
            return hit
        }
        cache.last = nil
        let src = try source()
        let dir = fm.temporaryDirectory.appendingPathComponent("MuX-" + UUID().uuidString)
        try fm.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: dir) }
        for r in library.custom where settings.profile == nil && settings.files.contains(r.file) {
            try fm.copyItem(at: libraryDir.appendingPathComponent(r.file), to: dir.appendingPathComponent(r.file))
        }
        try writeAssets(to: dir, source: src)
        try src.write(to: dir.appendingPathComponent("mux.tex"), atomically: true, encoding: .utf8)
        let report = try compile(in: dir, cache: cache, ticket: ticket)
        let lines = report.components(separatedBy: "\n")
        guard let data = try? Data(contentsOf: dir.appendingPathComponent("mux.pdf")),
            let provider = CGDataProvider(data: data as CFData), let doc = CGPDFDocument(provider),
            doc.numberOfPages > 0
        else {
            let tail = lines.filter { !$0.isEmpty }.suffix(12).joined(separator: "\n")
            throw Problem("XeLaTeX 조판을 완료하지 못했습니다.\n" + tail)
        }
        let sizes = (1...doc.numberOfPages).map { doc.page(at: $0)!.getBoxRect(.mediaBox).size }
        let raw = try String(contentsOf: dir.appendingPathComponent("layout.txt"), encoding: .utf8)
        var cells = [Cell?](repeating: nil, count: tokens.count)
        var rows = [Int: [Cell]]()
        var extra = [[Int]]()
        var metrics: PageMetrics?
        var leading: Double?
        var bands = BandMetrics()
        var captionPoints = [[Int]]()
        var textBoxes = [Int: Cell]()
        var tops = [Int: Cell]()
        var fragments = [Int: [Cell]]()
        var pictures = [Int: [Cell]]()
        var fitted = [Int: Cell]()
        var codeLines = [Int:[Cell]]()
        var diagrams = DiagramPositions()
        for line in raw.split(separator: "\n") {
            let n = line.split(separator: " ").compactMap { Int($0) }
            if diagrams.consume(line, n, sizes: sizes, cells: &cells) { continue }
            if line.first == "L", n.count == 7, sizes.indices.contains(n[1]-1) {
                let page = n[1]-1
                func pt(_ k: Int) -> CGFloat { CGFloat(n[k]) / 65536 / 1.00375 }
                // listings also builds measurement boxes that are discarded.
                // Only count line markers actually shipped to the PDF.
                codeLines[n[0],default:[]].append(Cell(page:page,x:pt(2),
                    y:sizes[page].height-pt(3),w:pt(4),h:pt(5),d:pt(6)))
                continue
            }
            if line.first == "T" || line.first == "U", n.count == 5,
                tokens.indices.contains(n[0]), sizes.indices.contains(n[1] - 1)
            {
                let i = n[0]
                let page = n[1] - 1
                let scale = 65536.0 * 1.00375
                let y = sizes[page].height - CGFloat(n[3]) / scale
                if line.first == "T" {
                    let width = tokens[i].style.frameEdit?.width ?? CGFloat(n[4]) / scale
                    tops[i] = Cell(page: page, x: CGFloat(n[2]) / scale, y: y, w: width, h: 0, d: 0)
                } else if var top = tops[i] {
                    if top.page == page, y > top.y {
                        top.d = y - top.y
                        textBoxes[i] = top
                    } else if top.page < page, let metrics {
                        // Package environments split themselves. T and U
                        // record the outside edges on the first and last sheets.
                        let first = top.page
                        for sheet in first...page {
                            var part = top
                            part.page = sheet
                            if sheet != first { part.y = metrics.top * 72 / 25.4 }
                            let end = sheet == page ? y : sizes[sheet].height - metrics.bottom * 72 / 25.4
                            guard end > part.y + 1 else { continue }
                            part.d = end - part.y
                            fragments[i, default: []].append(part)
                            if textBoxes[i] == nil { textBoxes[i] = part }
                        }
                    }
                }
                continue
            }
            if line.first == "S", let factor = Double(line.dropFirst().trimmingCharacters(in: .whitespaces)),
                factor.isFinite
            {
                leading = factor
                continue
            }
            if line.first == "H" {
                bands = BandMetrics(n)
                continue
            }
            if line.first == "P", n.count != 7 {
                metrics = PageMetrics(n)
                metrics?.leading = leading
                continue
            }
            if line.first == "D", n.count == 4, tokens.indices.contains(n[0]), sizes.indices.contains(n[1] - 1) {
                let i = n[0]
                let page = n[1] - 1
                let x = CGFloat(n[2]) / 65536 / 1.00375
                let y = sizes[page].height - CGFloat(n[3]) / 65536 / 1.00375
                let left = CGFloat(metrics?.left ?? 26) * 72 / 25.4
                let right = CGFloat(metrics?.right ?? 26) * 72 / 25.4
                let gap = CGFloat(metrics?.gap ?? 0) * 72 / 25.4
                let columns = CGFloat(metrics?.columns ?? 1)
                let width = (sizes[page].width - left - right - gap * (columns - 1)) / columns
                let start = columns > 1 && x > left + width ? left + width + gap : left
                if let last = rows[i]?.last, last.page == page && last.x == start && abs(last.y - y) < 1 {
                    continue
                }
                let cell = Cell(page: page, x: start, y: y, w: max(1, width), h: 11, d: 4)
                rows[i, default: []].append(cell)
                if cells[i] == nil { cells[i] = cell }
                continue
            }
            if line.first == "C" {
                captionPoints.append(n)
                continue
            }
            if line.first == "R" || line.first == "I" || line.first == "M" {
                extra.append(n)
                continue
            }
            guard n.count == 7, tokens.indices.contains(n[0]), sizes.indices.contains(n[1] - 1) else { continue }
            let i = n[0]
            let page = n[1] - 1
            func pt(_ k: Int) -> CGFloat { CGFloat(n[k]) / 65536 / 1.00375 }
            if line.first == "W" {
                let part = Cell(page: page, x: pt(2), y: sizes[page].height-pt(3), w: pt(4), h: pt(5), d: pt(6))
                if var last = rows[i]?.last, last.page == page, abs(last.y-part.y) < 0.1, part.x >= last.x {
                    last.w = part.x + part.w - last.x
                    last.h = max(last.h,part.h)
                    last.d = max(last.d,part.d)
                    rows[i]![rows[i]!.count-1] = last
                } else { rows[i,default:[]].append(part) }
                cells[i] = rows[i]?.first
                continue
            }
            if line.first == "Z" {
                fitted[i] = Cell(page: page, x: pt(2), y: sizes[page].height - pt(3), w: pt(4), h: pt(5), d: pt(6))
                continue
            }
            if line.first == "B" || line.first == "F" || line.first == "P" {
                let piece = Cell(page: page, x: pt(2), y: sizes[page].height - pt(3), w: pt(4), h: pt(5), d: pt(6))
                if line.first == "P" {
                    pictures[i, default: []].append(piece)
                } else {
                    fragments[i, default: []].append(piece)
                    if line.first == "B" {
                        if textBoxes[i] == nil { textBoxes[i] = piece }
                    } else if cells[i] == nil {
                        cells[i] = piece
                    }
                }
                continue
            }
            let size = CGFloat(tokens[i].style.size)
            cells[i] = diagrams.convert(Cell(
                page: page, x: pt(2), y: sizes[page].height - pt(3), w: pt(4),
                h: tokens[i].block != nil ? pt(5) : max(pt(5), size * 0.83),
                d: tokens[i].block != nil ? pt(6) : max(pt(6), size * 0.2)), sizes[page].height)
        }
        if fitted.isEmpty { locateTransformedText(&cells, data: data, sizes: sizes) }
        locateFormulaText(&cells, rows: &rows, data: data, sizes: sizes)
        mapNativeText(&cells, lines: codeLines)
        attachCommands(&cells)
        let final = cells.compactMap { $0 }
        guard final.count == tokens.count else { throw Problem("이 양식에서 일부 글자 위치를 읽지 못했습니다.") }
        let warn = lines.filter {
            $0.contains("undefined") || $0.contains("multiply defined") || $0.contains("Missing character:")
                || $0.contains("Overfull \\hbox")
        }.prefix(5)
            .joined(separator: "\n")
        let missing = lines.compactMap { line -> String? in
            guard line.hasPrefix("MuX unresolved "), let i = Int(line.dropFirst("MuX unresolved ".count)),
                tokens.indices.contains(i)
            else { return nil }
            return String(tokens[i].text.prefix(50))
        }
        let notice =
            missing.isEmpty
            ? ""
            : "정의되지 않아 원문으로 표시한 명령이 있습니다. 패키지를 확인하거나 여백의 명령을 두 번 클릭해 수정하세요.\n"
                + missing.prefix(6).joined(separator: "\n")
        var layout = Layout(
            data: data, pdf: doc, tokens: tokens, cells: final, sizes: sizes,
            warnings: [notice, warn].filter { !$0.isEmpty }.joined(separator: "\n"))
        layout.textBoxes = textBoxes
        layout.metrics = metrics
        layout.bands = bands
        layout.displayRows = rows
        layout.fragments = fragments
        for v in captionPoints
        where v.count == 4 && final.indices.contains(v[0]) && sizes.indices.contains(v[2] - 1) {
            let page = v[2] - 1
            layout.captionPages[v[0], default: [:]][v[1]] = page
            let y = sizes[page].height - CGFloat(v[3]) / 65536 / 1.00375
            layout.captionBaselines[v[0], default: [:]][v[1], default: []].append(y)
        }
        var precedingRow = [Int: (Int, Int, CGFloat)]()
        for n in extra where n.count >= 3 && final.indices.contains(n[0]) {
            let i = n[0]
            let page = final[i].page
            func pt(_ k: Int) -> CGFloat { CGFloat(n[k]) / 65536 / 1.00375 }
            if n.count == 4, sizes.indices.contains(n[2] - 1) {
                let sheet = n[2] - 1
                let y = sizes[sheet].height - pt(3)
                layout.rowY[i, default: [:]][n[1]] = y
                if let (row, priorPage, top) = precedingRow[i], priorPage == sheet && row + 1 == n[1] {
                    let member = row / 1000 - 1
                    let frame =
                        layout.imageCells[i]?[member] ?? fragments[i]?.last(where: {
                            $0.page == sheet && $0.rect.minY <= top + 1 && $0.rect.maxY >= y - 1
                        }) ?? final[i]
                    layout.tableRows[i, default: [:]][row] = Cell(
                        page: sheet, x: frame.x, y: top, w: frame.w, h: 0, d: y - top)
                }
                precedingRow[i] = (n[1], sheet, y)
            }
            if n.count == 8, sizes.indices.contains(n[2] - 1) {
                let sheet = n[2] - 1
                let piece = Cell(
                    page: sheet, x: pt(3), y: sizes[sheet].height - pt(4), w: pt(5), h: pt(6), d: pt(7))
                if let last = layout.imageSlices[i]?[n[1]]?.last,
                    last.page == sheet && abs(last.rect.maxY - piece.rect.minY) < 1
                {
                    let extent = last.rect.union(piece.rect)
                    layout.imageSlices[i]?[n[1]]?.removeLast()
                    layout.imageSlices[i]?[n[1]]?.append(
                        Cell(page: sheet, x: extent.minX, y: extent.minY, w: extent.width, h: 0, d: extent.height))
                } else {
                    layout.imageSlices[i, default: [:]][n[1], default: []].append(piece)
                }
                layout.imageCells[i, default: [:]][n[1]] = piece
            }
            if n.count == 7 {
                layout.imageCells[i, default: [:]][n[1]] = Cell(
                    page: page, x: pt(2), y: sizes[page].height - pt(3), w: pt(4), h: pt(5), d: pt(6))
            }
        }
        for (i, slices) in pictures {
            guard let block = tokens[i].block else { continue }
            let sum = block.photos.map(\.width).reduce(0, +)
            let gap = (1 - sum) / CGFloat(max(1, block.photos.count - 1))
            var x: CGFloat = 0
            for (j, photo) in block.photos.enumerated() {
                let fraction = block.photos.count == 1 ? 1 : photo.width
                let fullHeight = slices[0].w * fraction * photo.aspectHeight
                var offset: CGFloat = 0
                for slice in slices {
                    let height = min(slice.rect.height, fullHeight - offset)
                    if height > 0.05 {
                        let cell = Cell(
                            page: slice.page, x: slice.x + x * slice.w, y: slice.rect.minY, w: slice.w * fraction,
                            h: 0, d: height)
                        layout.imageSlices[i, default: [:]][j, default: []].append(cell)
                        if layout.imageCells[i]?[j] == nil { layout.imageCells[i, default: [:]][j] = cell }
                    }
                    offset += slice.rect.height
                }
                x += fraction + gap
            }
        }
        if !fitted.isEmpty {
            layout.fitPositions(fitted)
            var corrected = layout.cells.map { Optional($0) }
            locateTransformedText(&corrected, data: data, sizes: sizes)
            layout.cells = corrected.compactMap { $0 }
        }
        layout.locateArguments()
        cache.last = layout
        return layout
    }
}
