import Foundation

extension TeX {
    // Measure each piece *after* TeX has decided where to break. A fragment
    // is a view on the same logical object, never a second editable copy.
    var paginationHelpers: String {
        var out = #"""
            \newbox\MuXRest
            \newbox\MuXPart
            \newbox\MuXBackup
            \newdimen\MuXAvailable
            \newdimen\MuXPad
            \newdimen\MuXMinimum
            \newdimen\MuXWidth
            \newdimen\MuXHeight
            \newdimen\MuXOffset
            \newif\ifMuXFirst
            \def\MuXExtent#1{\dimexpr\ht#1+\dp#1\relax}
            \makeatletter
            \def\MuXRoom{%
              \MuXAvailable=\dimexpr\@colht-3pt\relax
              \ifdim\pagegoal<\maxdimen
                \MuXAvailable=\dimexpr\pagegoal-\pagetotal-\pagedepth-3pt\relax
              \fi
              \ifhmode\advance\MuXAvailable by -\baselineskip\fi
              \advance\MuXAvailable by -\MuXPad
              \ifinner\MuXAvailable=\maxdimen\fi
              \ifdim\pagetotal=0pt\ifdim\MuXAvailable<15pt
                \PackageError{MuX}{No printable space for this object}{Check the page margins and border width.}%
              \fi\fi}
            \def\MuXBeginSplit#1#2#3{%
              \def\MuXPieceID{#1}\MuXMinimum=#3\relax
              \MuXFirsttrue
              \setbox\MuXPart=\hbox{\MuXWrap{\hbox{}}}%
              \MuXPad=\MuXExtent\MuXPart
              \MuXWidth=#2\relax
              \ifdim\MuXWidth>\dimexpr\linewidth-\wd\MuXPart\relax
                \MuXWidth=\dimexpr\linewidth-\wd\MuXPart\relax\fi
              \setbox\MuXRest=\vbox\bgroup
              \hsize=\MuXWidth \@parboxrestore \linewidth=\hsize \columnwidth=\hsize
              \parindent=0pt\relax\parskip=0pt\relax\MuXEnter}
            \makeatother
            \def\MuXOutputPiece{%
              \ifvmode\noindent\else\penalty0\relax\fi
              \FC{\MuXPieceID}{\begingroup\MuXWrap{\box\MuXPart}\endgroup}}
            \def\MuXFinishSplit{\par\egroup
              \splittopskip=0pt\splitmaxdepth=\maxdimen\vbadness=10000\vfuzz=\maxdimen
              \MuXFirsttrue
              \loop
                \MuXRoom
                \MuXHeight=\MuXExtent\MuXRest
                \ifdim\MuXHeight<\MuXMinimum\MuXHeight=\MuXMinimum\fi
                \ifdim\MuXHeight>\MuXAvailable
                  \ifhmode\par\fi\MuXRoom
                \fi
                \ifdim\MuXHeight>\MuXAvailable
                  \ifdim\MuXAvailable>14pt
                    \setbox\MuXBackup=\copy\MuXRest
                    \setbox\MuXPart=\vsplit\MuXRest to\MuXAvailable
                    \setbox\MuXPart=\vbox{\unvbox\MuXPart}%
                    \ifdim\MuXExtent\MuXPart>\MuXAvailable
                      \ifdim\pagetotal>0pt
                        \setbox\MuXRest=\box\MuXBackup
                        \setbox\MuXPart=\hbox{}%
                      \fi
                    \fi
                    \ifdim\MuXExtent\MuXPart>0pt
                      \advance\MuXMinimum by -\MuXExtent\MuXPart
                      \MuXOutputPiece\par
                    \else
                      \ifdim\pagetotal=0pt\relax
                        \setbox\MuXPart=\vbox to\MuXAvailable{\hbox to\MuXWidth{\hfil}\vfil}%
                        \advance\MuXMinimum by -\MuXAvailable
                        \MuXOutputPiece\par
                      \fi
                    \fi
                  \fi
                \else
                  \setbox\MuXPart=\vbox to\MuXHeight{\unvbox\MuXRest\vfil}%
                  \MuXOutputPiece\MuXMinimum=0pt
                \fi
                \MuXHeight=\MuXExtent\MuXRest
                \ifdim\MuXHeight<\MuXMinimum\MuXHeight=\MuXMinimum\fi
              \ifdim\MuXHeight>0pt
                \par\newpage\MuXFirstfalse
              \repeat}
            """# + "\n"
        if tokens.contains(where: { $0.block?.inText == true && $0.block?.grid == nil }) {
            out += #"""
                \def\MuXFlowPicture#1#2#3#4{%
                  \begingroup\MuXPad=0pt\MuXOffset=0pt
                  \MuXWidth=#2\relax\ifdim\MuXWidth>\linewidth\MuXWidth=\linewidth\fi
                  \linewidth=\MuXWidth
                  \setbox\MuXRest=\hbox to\linewidth{#3}%
                  \setbox\MuXRest=\hbox{\raise\dp\MuXRest\box\MuXRest}%
                  \MuXHeight=\ht\MuXRest
                  \setbox\MuXBackup=\vbox{\hsize=\MuXWidth\parindent=0pt #4\par}%
                  \loop
                    \MuXRoom
                    \ifdim\dimexpr\MuXHeight+\MuXExtent\MuXBackup\relax>\MuXAvailable
                      \ifhmode\par\fi\MuXRoom
                    \fi
                    \ifdim\MuXAvailable>12pt
                      \ifdim\dimexpr\MuXHeight+\MuXExtent\MuXBackup\relax>\MuXAvailable
                        \ifdim\MuXAvailable>\dimexpr\MuXHeight-14pt\relax
                          \MuXAvailable=\dimexpr\MuXHeight-14pt\relax\fi
                      \else\MuXAvailable=\MuXHeight\fi
                      \ifdim\pagetotal=0pt\ifdim\MuXAvailable<1pt\MuXAvailable=\MuXHeight\fi\fi
                      \ifdim\MuXAvailable>0pt
                        \advance\MuXHeight by -\MuXAvailable
                        \edef\MuXCut{\noexpand\clipbox{0pt \the\MuXHeight\space 0pt \the\MuXOffset}}%
                        \setbox\MuXPart=\hbox{\MuXCut{\copy\MuXRest}}%
                        \ifvmode\noindent\else\penalty0\relax\fi
                        \FC{F #1}{\vbox{\hbox{\FC{P #1}{\box\MuXPart}}%
                          \ifdim\MuXHeight=0pt\nointerlineskip\box\MuXBackup\fi}}%
                        \advance\MuXOffset by \MuXAvailable
                      \fi
                    \fi
                  \ifdim\MuXHeight>0pt \par\newpage\repeat\endgroup}
                """# + "\n"
        }
        return out
    }

    func splitFrame(_ group: BoxGroup) throws -> String {
        let i = group.layers[0]
        let inner = tokens[group.sizeIndex]
        let native = BoxSpec(group.pair.start.text)
        var width =
            native?.width ?? inner.style.frameEdit?.width ?? group.pair.start.style.frameEdit?.inlineWidth ?? 235
        var height = native?.height ?? inner.style.frameEdit?.height ?? 0
        var wrap = "#1"
        for layer in group.layers.reversed() {
            let t = tokens[layer]
            try validateSource(t.text)
            guard let name = t.latex?.name else { continue }
            let edit = t.style.frameEdit
            let edge = native?.line ?? edit?.rule
            let tint = native?.color ?? edit?.color
            var r = TeXReader(t.text)
            if r.command() == "begin" { _ = r.group() }
            if name == "parbox" || name.hasSuffix("minipage") {
                _ = r.group(true)
                if let h = r.group(true), let mm = PageFormat.dimension(h, em: 11), height == 0 {
                    height = min(2000, max(0, mm * 72 / 25.4))
                }
            }
            let border = BoxGroup.ruled.contains(name) || (edge ?? 0) > 0
            if !border && name != "colorbox" { continue }
            let rule = edge.map { pageNumber($0) + "bp" } ?? "\\MuXFrameRule"
            let padding = native != nil ? "5bp" : "\\MuXFramePad"
            var outer = "\\fboxsep=\(padding)\\relax\\fboxrule=\(rule)\\relax "
            if let tint { outer += "\\definecolor{MuXEdge}{HTML}{\(tint)}" }
            if name == "fcolorbox" || name == "colorbox" {
                var model = r.group(true)
                var ink = "MuXEdge"
                var inkModel = ""
                if name == "fcolorbox" {
                    let old = r.group() ?? "black"
                    if tint == nil {
                        ink = old
                        inkModel = model.map { "[\($0)]" } ?? ""
                    }
                    model = r.group(true) ?? model
                }
                let bg = r.group() ?? "white"
                let fillModel = model.map { "[\($0)]" } ?? ""
                if border {
                    if name == "colorbox", tint == nil { ink = "black" }
                    wrap = "{\(outer)\\fcolorbox\(inkModel){\(ink)}\(fillModel){\(bg)}{\(wrap)}}"
                } else {
                    wrap = "{\(outer)\\colorbox\(fillModel){\(bg)}{\(wrap)}}"
                }
            } else {
                let command = ["doublebox", "shadowbox", "ovalbox", "Ovalbox"].contains(name) ? name : "fbox"
                if tint != nil { outer += "\\colorlet{MuXOriginalInk}{.}\\color{MuXEdge}" }
                let restore = tint == nil ? "" : "\\color{MuXOriginalInk}"
                wrap = "{\(outer)\\\(command){\(restore)\(wrap)}}"
            }
        }
        width = max(20, min(2000, width))
        return
            "\\long\\def\\MuXWrap#1{\(wrap)}\\MuXBeginSplit{B \(i)}{\(pageNumber(width))bp}{\(pageNumber(height))bp}"
    }
}
