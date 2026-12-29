import Foundation

enum LayoutCode {
    struct Directive {
        var span: Range<Int>
        var key: String
        var value: String
    }
    static let paperKeys: Set<String> = Set(PageFormat.papers.map { $0.1 }).union([
        "paper", "papername", "paperwidth", "paperheight", "papersize", "landscape", "portrait", "a0paper",
        "a1paper", "a2paper", "a6paper", "b4paper", "b6paper",
    ])
    static let marginKeys: Set<String> = [
        "margin", "hmargin", "vmargin", "left", "lmargin", "inner", "right", "rmargin", "outer", "top", "tmargin",
        "bottom", "bmargin", "width", "height", "textwidth", "textheight", "total", "body", "scale", "hscale",
        "vscale", "hmarginratio", "vmarginratio", "ratio", "centering", "hcentering", "vcentering",
    ]
    static let lines: Set<String> = [
        "linespread", "setstretch", "baselinestretch", "singlespacing", "onehalfspacing", "doublespacing",
    ]
    static let lengths: Set<String> = ["columnsep", "parskip", "parindent"]
    static func options(_ s: String) -> [String] { TeXReader(s).split(",").filter { !$0.isEmpty } }
    static func pair(_ option: String) -> (String, String) {
        let parts = option.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
        var value = parts.count > 1 ? String(parts[1]).trimmedTeX : ""
        if value.hasPrefix("{") && value.hasSuffix("}") { value = String(value.dropFirst().dropLast()).trimmedTeX }
        return (String(parts[0]).trimmedTeX, value)
    }
    static func scan(_ p: Preamble) -> [Directive] {
        let skip = Dictionary(
            uniqueKeysWithValues: ([p.header] + p.packages).map { ($0.span.lowerBound, $0.span.upperBound) })
        var r = TeXReader(Preamble.masked(p.text))
        var found = [Directive]()
        while !r.done {
            if let end = skip[r.i] {
                r.i = end
                continue
            }
            if r.here == "{", r.group() != nil { continue }
            guard r.here == "\\" else {
                r.i += 1
                continue
            }
            let start = r.i
            let command = r.command()
            var key = command
            var value: String?
            switch command {
            case "captionsetup":
                // Preserve figure/table-specific overrides.
                if r.take("*") || r.group(true) != nil { continue }
                value = r.group()
            case "geometry", "linespread", "setstretch": value = r.group()
            case "singlespacing", "onehalfspacing", "doublespacing": value = ""
            case "setlength", "renewcommand", "def":
                r.take("*")
                if let name = r.group() {
                    key = String(name.trimmedTeX.dropFirst())
                } else {
                    r.spaces()
                    key = r.command()
                }
                if lengths.contains(key) || key == "baselinestretch" { value = r.group() }
            case "parindent", "parskip", "columnsep":
                r.spaces()
                r.take("=")
                r.spaces()
                let pos = r.i
                while let c = r.here, c.isNumber || c == "." || c == "-" || c == "+" { r.i += 1 }
                r.spaces()
                if r.i + 2 <= r.chars.count {
                    let unit = String(r.chars[r.i..<r.i + 2])
                    if ["cm", "mm", "in", "pt", "em", "ex", "pc", "bp"].contains(unit) {
                        r.i += 2
                        value = r.slice(pos)
                        // Direct glue assignments can have optional stretch and shrink.
                        if command == "parskip" {
                            for word in ["plus", "minus"] {
                                var probe = r
                                probe.spaces()
                                guard probe.i + word.count <= probe.chars.count,
                                    String(probe.chars[probe.i..<probe.i + word.count]) == word
                                else { continue }
                                probe.i += word.count
                                probe.spaces()
                                while let c = probe.here, c.isNumber || ".-+".contains(c) { probe.i += 1 }
                                probe.spaces()
                                for unit in [
                                    "filll", "fill", "fil", "pt", "mm", "cm", "in", "em", "ex", "bp", "pc",
                                ]
                                where probe.i + unit.count <= probe.chars.count
                                    && String(probe.chars[probe.i..<probe.i + unit.count]) == unit
                                {
                                    probe.i += unit.count
                                    r = probe
                                    break
                                }
                            }
                        }
                    }
                }
            default: break
            }
            if let value { found.append(Directive(span: start..<r.i, key: key, value: value.trimmedTeX)) }
        }
        return found
    }
    // Edit only families that changed in the dialog. Drop competing assignments
    // in that family while retaining unknown options, unrelated code and order.
    static func update(_ original: Preamble, from old: PageFormat, to new: PageFormat) throws -> Preamble {
        if old == new { return original }
        try new.validate()
        var p = original
        let paper = old.width != new.width || old.height != new.height || old.landscape != new.landscape
        let margins = old.margins != new.margins
        let columns = old.columns != new.columns
        let gap = old.gap != new.gap
        let leading = old.spread != new.spread
        let capStyle = old.capFont != new.capFont
        let capAlign = old.captionAlign != new.captionAlign
        var geometry = Set<String>()
        var header = Set<String>()
        var cap = Set<String>()
        var geometryAdd = [String]()
        var headerAdd = [String]()
        var capAdd = [String]()
        var remove = Set<String>()
        var append = [String]()
        if paper {
            geometry.formUnion(paperKeys)
            header.formUnion(paperKeys)
            if let index = new.paperIndex {
                let name = PageFormat.papers[index].1
                geometryAdd.append(name)
                if ["a4paper", "a5paper", "b5paper", "letterpaper", "legalpaper", "executivepaper"].contains(name) {
                    headerAdd.append(name)
                }
            } else {
                geometryAdd += ["paperwidth=\(pageNumber(new.width))mm", "paperheight=\(pageNumber(new.height))mm"]
            }
            if new.landscape { geometryAdd.append("landscape") }
        }
        if margins {
            geometry.formUnion(marginKeys)
            if Set(new.margins).count == 1 {
                geometryAdd.append("margin=\(pageNumber(new.left))mm")
            } else {
                for (name, value) in zip(["left", "right", "top", "bottom"], new.margins) {
                    geometryAdd.append("\(name)=\(pageNumber(value))mm")
                }
            }
        }
        if columns {
            header.formUnion(["onecolumn", "twocolumn"])
            geometry.formUnion(["onecolumn", "twocolumn"])
            headerAdd.append(new.columns == 2 ? "twocolumn" : "onecolumn")
        }
        if gap {
            remove.insert("columnsep")
            geometry.insert("columnsep")
            append.append("\\setlength{\\columnsep}{\(pageNumber(new.gap))mm}")
        }
        if leading {
            remove.formUnion(lines)
            append.append("\\linespread{\(pageNumber(new.spread))}")
        }
        if old.indent != new.indent {
            remove.insert("parindent")
            append.append("\\setlength{\\parindent}{\(pageNumber(new.indent))pt}")
        }
        if old.paragraph != new.paragraph {
            remove.insert("parskip")
            append.append("\\setlength{\\parskip}{\(pageNumber(new.paragraph))pt}")
        }
        if capStyle {
            cap.formUnion(["font", "font+"])
            let known = Set(PageFormat.capSizes + PageFormat.capFaces + ["bf", "it", "sl"])
            var other = [String]()
            for value in [original.options["caption.sty"] ?? ""]
                + scan(original).filter({ $0.key == "captionsetup" }).map(\.value)
            {
                for option in options(value) {
                    let (k, v) = pair(option)
                    if k == "font" { other.removeAll() }
                    if k == "font" || k == "font+" { other += options(v).filter { !known.contains($0) } }
                }
            }
            let font = other + new.capFont
            if !font.isEmpty { capAdd.append("font={" + font.joined(separator: ",") + "}") }
        }
        if capAlign {
            cap.formUnion(["justification", "singlelinecheck"])
            if !new.captionAlign.isEmpty {
                capAdd += ["justification=" + new.captionAlign, "singlelinecheck=false"]
            }
        }
        func filtered(_ original: String, _ keys: Set<String>) -> [String] {
            options(original).filter { !keys.contains(pair($0).0) }
        }
        for entry in scan(original).reversed() {
            if remove.contains(entry.key) {
                p = try p.replacing(entry.span, "")
                continue
            }
            let keys = entry.key == "geometry" ? geometry : (entry.key == "captionsetup" ? cap : [])
            if keys.isEmpty { continue }
            let rest = filtered(entry.value, keys)
            if rest != options(entry.value) {
                let replacement = rest.isEmpty ? "" : "\\\(entry.key){" + rest.joined(separator: ",") + "}"
                p = try p.replacing(entry.span, replacement)
            }
        }
        if !header.isEmpty {
            let items = filtered(p.header.options, header) + headerAdd
            p = try p.setting(p.cls + ".cls", options: items.joined(separator: ","))
        }
        if !geometry.isEmpty && (p.names.contains("geometry") || !geometryAdd.isEmpty) {
            let raw = p.options["geometry.sty"] ?? ""
            let opts = filtered(raw, geometry) + geometryAdd
            if opts != options(raw) || !p.names.contains("geometry") {
                // Avoid option clashes when a custom class has already loaded geometry.
                if !p.names.contains("geometry") || raw.isEmpty {
                    if !p.names.contains("geometry") { p = try p.setting("geometry.sty", options: "") }
                    if !opts.isEmpty { append.append("\\geometry{" + opts.joined(separator: ",") + "}") }
                } else {
                    p = try p.setting("geometry.sty", options: opts.joined(separator: ","))
                }
            }
        }
        if leading, let raw = p.options["setspace.sty"] {
            let opts = filtered(raw, lines)
            if opts != options(raw) { p = try p.setting("setspace.sty", options: opts.joined(separator: ",")) }
        }
        if !cap.isEmpty {
            if let raw = p.options["caption.sty"] {
                let opts = filtered(raw, cap)
                if opts != options(raw) { p = try p.setting("caption.sty", options: opts.joined(separator: ",")) }
            } else if !capAdd.isEmpty && !p.names.contains("subcaption") {
                p = try p.setting("caption.sty", options: "")
            }
            if !capAdd.isEmpty { append.append("\\captionsetup{" + capAdd.joined(separator: ",") + "}") }
        }
        if !append.isEmpty {
            let suffix = append.joined(separator: "\n") + "\n"
            return try Preamble(p.text + (p.text.hasSuffix("\n") ? "" : "\n") + suffix)
        }
        return p
    }
}
