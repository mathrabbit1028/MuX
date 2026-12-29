import Foundation

// A frame may be an inline box, a paragraph box or a breakable environment.
// Measure inline boxes with XeTeX. Vertical markers leave page breaks intact.
struct FrameLayout {
    static let pagedEnvironments: Set<String> = [
        "tcolorbox", "mdframed", "framed", "oframed", "shaded", "snugshade", "leftbar",
    ]
    var start = ""
    var beforeEnd = ""
    var afterEnd = ""
    var paragraph = false

    init(_ token: Token, index: Int, mapping: Bool, block: Bool) throws {
        guard let box = token.latex else { return }
        let name = box.name
        let edit = token.style.frameEdit ?? FrameEdit()
        guard edit.valid else { throw Problem("글상자 설정을 확인해 주세요.") }
        let width = edit.width.map { pageNumber($0) + "bp" }
        let height = edit.height.map { pageNumber($0) + "bp" }
        let rule = edit.rule.map { pageNumber($0) + "bp" }
        var prefix = token.text
        var r = TeXReader(prefix)
        if r.command() == "begin" { _ = r.group() }
        let head = r.slice(0)
        paragraph = box.environment != nil || ["MuXTextBox", "parbox", "vbox", "vtop"].contains(name)
        if edit != FrameEdit() {
            let tag = try JSONEncoder().encode(edit).base64EncodedString()
            start += "\\MuXFrameStyle{\(index)}{\(tag)}"
        }
        func minimum(_ value: String?) -> String {
            value.map { "\\MuXMinHeight{\($0)}{" } ?? ""
        }
        let shadedBorder = !BoxGroup.ruled.contains(name) && (edit.rule ?? 0) > 0
        let flowing = block && edit.inText && Self.pagedEnvironments.contains(name)
        let fixedBlock = block && !flowing && name != "tcolorbox" && (width != nil || shadedBorder)
        if flowing, let w = width ?? edit.inlineWidth.map({ pageNumber($0) + "bp" }) {
            start += "\\ifdim\\linewidth>\(w)\\relax\\linewidth=\(w)\\relax\\hsize=\\linewidth\\fi "
        }
        if fixedBlock {
            start += "\\noindent"
            afterEnd = "\\par "
        }
        if block && mapping && !fixedBlock {
            start += "\\MuXBoxMark{T \(index)}"
            afterEnd = "\\MuXBoxMark{U \(index)}"
        } else if mapping && BoxGroup.editable(token) {
            // xcolor schedules its pop with aftergroup. Keep that pop inside
            // the measured hbox so it travels with the stroke at shipout.
            start += "\\FC{B \(index)}{\\begingroup "
            afterEnd = "\\endgroup}" + afterEnd
        }
        if edit == FrameEdit() {
            start += prefix
            return
        }
        var restoreInk = ""
        if let color = edit.color {
            start += "\\definecolor{MuXEdge}{HTML}{\(color)}"
        }
        if name == "tcbox" || name == "tcolorbox" || name == "mdframed" {
            let md = name == "mdframed"
            var options = [r.group(true) ?? ""].filter { !$0.isEmpty }
            if let rule { options.append((md ? "linewidth=" : "boxrule=") + rule) }
            if edit.color != nil { options.append(md ? "linecolor=MuXEdge" : "colframe=MuXEdge") }
            if name == "tcolorbox" {
                if flowing {
                    options += ["breakable", "width=\\linewidth"]
                } else if let width {
                    options.append("width=" + width)
                }
                if let height { options.append("height from=\(height) to 10000pt") }
            }
            if !options.isEmpty { prefix = head + "[" + options.joined(separator: ",") + "]" + r.rest }
        } else {
            if let rule {
                start += "\\fboxrule=\(rule)\\relax "
                if block { start += "\\FrameRule=\(rule)\\relax " }
            }
            if name == "framed", edit.color != nil {
                start +=
                    "\\colorlet{MuXPreviousInk}{.}\\let\\MuXDefaultFrame\\FrameCommand"
                    + "\\long\\def\\FrameCommand#1{\\begingroup\\color{MuXEdge}\\MuXDefaultFrame{\\color{MuXPreviousInk}#1}\\endgroup}"
            } else if name == "fcolorbox", edit.color != nil {
                let model = r.group(true)
                _ = r.group()
                let fillModel = r.group(true) ?? model
                prefix = head + "{MuXEdge}" + (fillModel.map { "[\($0)]" } ?? "") + r.rest
            } else if edit.color != nil {
                start += "\\colorlet{MuXPreviousInk}{.}\\color{MuXEdge}"
                restoreInk = "\\color{MuXPreviousInk}"
            }
            if !block, !BoxGroup.ruled.contains(name), (edit.rule ?? 0) > 0 {
                start += "\\fbox{" + restoreInk
                restoreInk = ""
                afterEnd = "}" + afterEnd
            }
        }

        if name == "parbox" || name.hasSuffix("minipage") {
            var options = [String]()
            for _ in 0..<3 { if let arg = r.group(true) { options.append(arg) } else { break } }
            if let original = r.group() {
                if let height, options.count > 1 {
                    options[1] = name == "boxedminipage" ? height : "\\MuXAtLeast{\(height)}"
                }
                prefix = head + options.map { "[\($0)]" }.joined() + "{\(width ?? original)}" + r.rest
            }
            if height != nil && options.count < 2 {
                start += minimum(height)
                afterEnd = "}" + afterEnd
            }
        } else if block {
            if fixedBlock {
                let extent = width ?? "\\dimexpr\\linewidth-2\\fboxsep-2\\fboxrule\\relax"
                if shadedBorder {
                    start += "\\fbox{" + restoreInk
                    restoreInk = ""
                    afterEnd = "}" + afterEnd
                }
                start += "\\begin{minipage}{\(extent)}"
                afterEnd = "\\end{minipage}" + afterEnd
                if let height {
                    // Stretch the paragraph inside the rule, not the whitespace
                    // following the environment. Preserve package padding.
                    var minimum = height
                    if name == "mdframed" {
                        let offsets = ["innertopmargin", "innerbottommargin", "linewidth", "linewidth"]
                        minimum =
                            "\\dimexpr" + height + offsets.map { "-\\csname mdf@\($0)@length\\endcsname" }.joined()
                            + "\\relax"
                    } else if ["framed", "oframed"].contains(name) {
                        minimum = "\\dimexpr\(height)-2\\FrameRule-2\\FrameSep\\relax"
                    }
                    prefix +=
                        restoreInk + "\\noindent\\begin{minipage}[t][\\MuXAtLeast{\(minimum)}][t]{\\linewidth}"
                    restoreInk = ""
                    beforeEnd = "\\end{minipage}"
                }
            }
        } else if let width {
            // Keep the existing macro but give its content a line-breaking
            // paragraph of its own when the user requests an explicit size.
            if ["framebox", "makebox"].contains(name), r.group(true) != nil {
                let align = r.group(true)
                prefix =
                    head + "[\\dimexpr\(width)" + (name == "framebox" ? "+2\\fboxsep+2\\fboxrule" : "")
                    + "\\relax]" + (align.map { "[\($0)]" } ?? "") + r.rest
            }
            prefix += restoreInk + minimum(height) + "\\parbox{\(width)}{"
            restoreInk = ""
            beforeEnd = height == nil ? "}" : "}}"
            paragraph = true
        }
        start += prefix + restoreInk
    }
}
