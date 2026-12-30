import AppKit
import PDFKit

extension Editor {
    func releaseCheck() {
        check(documents.count == 1 && paper.string.isEmpty, "blank document on launch")
        closeCurrentTab()
        check(documents.isEmpty && welcome != nil && window.title == "MuX", "MuX welcome after last tab")
        root.layoutSubtreeIfNeeded()
        captureUI("welcome")
        newFile()
        check(welcome == nil && documents.count == 1 && window.title.contains("MuX"),"open blank tab again")
        let source = #"""
        \documentclass{article}
        \usepackage{kotex,tikz}
        \newenvironment{설명문}[1]{\par\noindent #1\quad}{\par}
        \newenvironment{leaf}[1]{\par\noindent #1\quad}{\par}
        \NewDocumentEnvironment{branch}{O{a} m o}{\par\noindent #2\quad}{\par}
        \begin{document}
        \begin{quote}
        앞문장
        \begin{quote}
        \begin{branch}[a]{자료}[b]
        \begin{설명문}{순서}
        \begin{leaf}{과정}
        안쪽문장
        \end{leaf}
        한글환경
        \end{설명문}
        형제문장
        \end{branch}
        \end{quote}
        끝문장
        \end{quote}
        \begin{figure}[htbp]
        \centering
        \begin{minipage}{0.7\linewidth}
        그림앞\includegraphics[width=0.18\linewidth]{sample.png}그림뒤
        \begin{center}
        \begin{tabular}{p{5cm}}
        \begin{leaf}{항목}표안쪽\end{leaf}\\
        \end{tabular}
        \end{center}
        \begin{tikzpicture}
        \begin{scope}[xshift=2cm]\node[draw] at (0,0){그림안쪽};\end{scope}
        \end{tikzpicture}
        \end{minipage}
        \caption{자료 처리}
        \end{figure}
        \begin{equation}
        \begin{aligned}
        x &= y+1 \\
        y &= 2
        \end{aligned}
        \end{equation}
        \begin{itemize}\item 목록\begin{enumerate}\item 다른항목\end{enumerate}\end{itemize}
        \end{document}
        """#
        let url = URL(fileURLWithPath:"Nested.tex")
        do {
            captureUI("sample")
            try caretChecks()
            try source.write(to:url,atomically:true,encoding:.utf8)
            let doc = try TeXImport(url,library:library).read()
            load(doc,url:nil)
            let p = paper
            let code = try TeX(settings:settings,tokens:p.tokens,library:library).source()
            try code.write(to: URL(fileURLWithPath:"trace.tex"), atomically:true, encoding:.utf8)
            let ends = p.tokens.environmentEnds()
            check(ends.count == 16, "independent nested environment pairs \(ends.count)")
            check(p.tokens.filter { $0.block != nil }.count == 1, "mixed float stores only its image as an attachment")
            let export = TeX(settings:settings, tokens:p.tokens, library:library, mapping:false)
            let folder = URL(fileURLWithPath:"export")
            try fm.createDirectory(at:folder,withIntermediateDirectories:true)
            let file = folder.appendingPathComponent("Nested.tex")
            let exported = try export.source()
            check(exported.contains("% MuX | typesetting source") && exported.contains("\\MuXBoundary"),
                  "MuX export markers")
            try export.writeAssets(to:folder,source:exported)
            try exported.write(to:file,atomically:true,encoding:.utf8)
            let back = try TeXImport(file,library:library).read()
            check(back.string.contains("그림앞") && back.string.contains("그림뒤") &&
                  back.runs.contains { $0.block != nil } && back.tokens(custom:back.settings.classProfile.declarations()).environmentEnds().count == 16,
                  "export and re-import keep nested text and attachment")
            check(p.tokens.contains { $0.text == #"\begin{branch}[a]{자료}[b]"# }, "ordered xparse arguments")
            let hangul = #"\begin{설명문}{순서}"#
            check(p.tokens.contains { $0.text == hangul && p.environmentPair($0.range).map {
                p.replacementName(hangul,for:$0) == "설명문"
            } == true }, "editable Unicode environment with mandatory argument")
            check(ends.allSatisfy { p.environmentPair(p.tokens[$0.value].range)?.start == p.tokens[$0.key] },
                  "closing tags resolve without absorbing parents or siblings")
            let literal = #"\begin{quote}\verb|\end{quote}|\begin{verbatim}\begin{dummy}\end{verbatim}\end{quote}"#
            check(EnvironmentTree.pairs(in:literal as NSString).count == 2,"literal tag examples are not environments")
            afterRender {
                self.captureUI("nested")
                let pdf = PDFDocument(data:p.layoutPDF!.data)!
                for key in ["앞문장","안쪽문장","한글환경","형제문장","끝문장","그림앞","그림뒤","표안쪽","그림안쪽","다른항목","x"] {
                    let r = (p.string as NSString).range(of:key, options:key == "x" ? .backwards : [])
                    guard r.location != NSNotFound, let k = p.tokens.firstIndex(where: { $0.start == r.location }) else {
                        self.check(false,"missing editor text \(key)");return
                    }
                    let c = p.cells[k]
                    self.check(!p.tokens[k].isSource && c.w > 0, "plain editable glyph \(key)")
                    let page = pdf.page(at:c.page)!
                    let rect = p.convertCell(c)
                    self.check(page.string?.contains(key) == true && p.hit(NSPoint(x:rect.midX,y:rect.midY)).1 == k,
                               "PDF and caret \(key)")
                }
                let target = p.tokens.first { $0.text == #"\begin{leaf}{과정}"# }!
                p.changeEnvironment(p.environmentPair(target.range)!, to:#"\begin{leaf}{설계}"#)
                self.check(p.string.contains("안쪽문장") && p.string.contains("형제문장") && p.string.contains("{설계}"),
                           "edit inner opening without replacing its text")
                self.afterRender { self.agentCheck() }
            }
        } catch { check(false,error.localizedDescription) }
    }
    func capturePanel(_ name: String) {
        guard let view = agentPanel?.window.contentView else { return }
        view.layoutSubtreeIfNeeded()
        if let bitmap = view.bitmapImageRepForCachingDisplay(in:view.bounds) {
            view.cacheDisplay(in:view.bounds,to:bitmap)
            try? bitmap.representation(using:.png,properties:[:])?.write(to:URL(fileURLWithPath:name+".png"))
        }
    }
    func waitRelease(_ label: String, _ condition: @escaping () -> Bool, _ count: Int = 0, _ done:@escaping () -> Void) {
        if condition() { done(); return }
        if count > 250 { check(false,label + " " + (agentPanel?.output.string.suffix(500).description ?? "")); return }
        DispatchQueue.main.asyncAfter(deadline:.now()+0.1) { self.waitRelease(label,condition,count+1,done) }
    }
    func agentCheck() {
        let base = current
        paper.selectCommand((paper.string as NSString).range(of:"안쪽문장"))
        agentButton.runAction()
        guard let panel = agentPanel else { check(false,"toolbar opens agent"); return }
        panel.input.string = "선택한 글을 다듬고 여백을 22mm로 설정해 줘. 강조 스타일도 추가해 줘."
        check(panel.includeStyles.state == .off,"style source excluded by default")
        panel.includeStyles.state = .on
        let req = panel.request
        do {
            let blank = AgentRequest(doc:MuXDocument(),selection:NSRange(location:0,length:0),
                                     typing:.body,metrics:nil,shareStyles:false)
            _ = try blank.prompt("첫 문단 작성")
            let first = try blank.candidate(AgentPlan(summary:"",changes:[
                .init(kind:.insert,after:"시작합니다.")]),library:library)
            check(first.document.string == "시작합니다." && first.selection.location == "시작합니다.".utf16.count,
                  "write into empty document and advance caret")
            let data = try req.prompt(panel.input.string)
            let text = String(decoding:data,as:UTF8.self)
            check(text.contains("MuXDocument.runs") && text.contains("안쪽문장") && !text.contains(NSHomeDirectory()),
                  "harness, current body and selection without project paths")
            let denied: [AgentPlan.Edit] = [
                .init(kind:.replace,before:"문장",after:"중복"),.init(kind:.page,key:"columns",after:"9"),
                .init(kind:.style,key:"../escape.sty",after:"not allowed"),
                .init(kind:.preamble,before:"{article}",after:"{report}"),
                .init(kind:.append,after:#"\input{other}"#),
                .init(kind:.append,after:#"\begin{quote}미완성"#)]
            for edit in denied {
                let plan = AgentPlan(summary:"",changes:[edit])
                check((try? req.candidate(plan,library:library)) == nil,"reject \(edit.kind) \(edit.key)")
            }
            let plan = AgentPlan(summary:"선택한 문장을 고치고 여백과 스타일을 조정합니다.",changes:[
                .init(kind:.selection,after:#"\textbf{새로운 문장}"#),
                .init(kind:.format,key:"italic",before:"형제문장",after:"true"),
                .init(kind:.page,key:"margin",after:"22"),.init(kind:.page,key:"spread",after:"1.2"),
                .init(kind:.package,key:"booktabs"),
                .init(kind:.preamble,after:#"\newcommand{\KeyPoint}{Key}"#),
                .init(kind:.style,key:"muxtheme.sty",after:#"\ProvidesPackage{muxtheme}\newcommand{\Accent}[1]{\textbf{#1}}"#)])
            try JSONEncoder().encode(plan).write(to:URL(fileURLWithPath:"sample-plan.json"))
            DispatchQueue.main.asyncAfter(deadline:.now()+0.28) {
                self.capturePanel("request")
                panel.context()
                self.check(panel.output.string.contains("selectedText"),"inspect actual data before send")
                panel.back()
                panel.review(plan)
                self.capturePanel("review")
                self.check(panel.candidate != nil && self.current == base && panel.output.string.contains("22mm"),
                           "local diff, no mutations \(panel.candidate == nil ? panel.output.string : "")")
                panel.run()
                self.waitRelease("commit verified edits",{self.agentPanel == nil}) {
                    self.afterRender { self.verifyAgent(base) }
                }
            }
        } catch { check(false,error.localizedDescription) }
    }
    func verifyAgent(_ base: MuXDocument) {
        let result = current
        let profile = settings.classProfile
        check(result.string.contains("새로운 문장") && !result.string.contains("안쪽문장") &&
              result.runs.contains { $0.style.bold && $0.text.contains("새로운") } &&
              result.runs.contains { $0.style.italic && $0.text.contains("형제문장") },"rewrite + formatting")
        check(settings.packages.contains("booktabs") && profile.source.contains("22mm") &&
              profile.source.contains("linespread") && profile.source.contains("KeyPoint") &&
              profile.resources["muxtheme.sty"] != nil && paper.custom.commands["Accent"] == 1,
              "GUI / preamble / package / style synchronization")
        check(abs((paper.layoutPDF?.metrics?.left ?? 0)-22) < 0.15, "PDF uses new margin")
        check(updated,"dirty document")
        captureUI("agent-result")
        paper.undoManager?.undo()
        check(current == base, "single undo restores all fields")
        paper.undoManager?.redo()
        check(current == result,"redo restores exact plan")
        check(save(to:URL(fileURLWithPath:"Result.mux")), "save agent document")
        let stored = try! JSONDecoder().decode(MuXDocument.self,from:Data(contentsOf:URL(fileURLWithPath:"Result.mux")))
        check(stored == current,"saved style and body survive round-trip")
        openAgent()
        let panel = agentPanel!
        panel.includeStyles.state = .on
        let changes = AgentPlan(summary:"스타일 변경",changes:[
            .init(kind:.style,key:"muxtheme.sty",before:#"\textbf{#1}"#,after:#"\textit{#1}"#)])
        panel.review(changes)
        check(panel.candidate?.document.settings.classProfile.resources["muxtheme.sty"] != profile.resources["muxtheme.sty"] &&
              panel.candidate != nil, "existing embedded style edit")
        panel.back()
        panel.includeStyles.state = .off
        check((try? panel.request.context().contains("ProvidesPackage")) == false,"style opt-out")
        check((try? panel.request.candidate(changes,library:library)) == nil,"reject hidden style edit")
        panel.review(AgentPlan(summary:"bad",changes:[.init(kind:.preamble,after:#"\ClearlyUndefined"#)]))
        check(panel.candidate != nil,"compile failure fixture")
        panel.run()
        waitRelease("failed compile",{panel.candidate == nil}) {
            self.check(self.current == result && self.agentPanel != nil && !self.updated,"compile error leaves original unchanged")
            panel.back()
            panel.back()
            self.waitRelease("close review",{self.agentPanel == nil}) {
                self.livePlanCheck()
            }
        }
    }
    func livePlanCheck() {
        do {
            let sample = MuXDocument(runs:[Run("첫 문장입니다.",.body)])
            load(sample,url:nil)
            paper.moveTo(paper.string.utf16.count)
            openAgent()
            let panel = agentPanel!
            if CommandLine.arguments.contains("--connected-panel") {
                panel.input.string = "커서에 ‘ 다음 문장입니다.’를 추가하고 모든 여백을 21mm로 바꿔 줘. insert와 page를 사용해."
                panel.run()
                waitRelease("connected agent", {panel.candidate != nil || !panel.output.string.isEmpty},-1450) {
                    self.check(panel.candidate != nil && self.current.string == sample.string,
                               "live proposal awaiting review \(panel.candidate == nil ? panel.output.string : "")")
                    self.capturePanel("connected-review")
                    panel.run()
                    self.waitRelease("live panel applies",{self.agentPanel == nil}) {
                        self.afterRender {
                            self.check(self.paper.string.contains("다음 문장입니다.") &&
                                abs((self.paper.layoutPDF?.metrics?.right ?? 0)-21) < 0.15,
                                "connected UI applies real proposal")
                            exit(0)
                        }
                    }
                }
                return
            }
            let plan = AgentPlan(summary:"테스트",changes:[.init(kind:.insert,after:" 다음 문장입니다."),
                                                   .init(kind:.page,key:"margin",after:"21")])
            panel.review(try JSONDecoder().decode(AgentPlan.self,from:JSONEncoder().encode(plan)))
            check(panel.candidate != nil,"review offline response")
            panel.run()
            waitRelease("live plan",{self.agentPanel == nil}) {
                self.afterRender {
                    self.check(self.paper.string.contains("다음 문장입니다.") &&
                        abs((self.paper.layoutPDF?.metrics?.right ?? 0)-21) < 0.15,
                        "proposal produces expected PDF setting and text")
                    self.load(.illustrated,url:nil,example:true)
                    self.afterRender {
                        self.captureUI("editor")
                        self.check(self.paper.layoutPDF != nil, "bundled table and image example")
                        exit(0)
                    }
                }
            }
        } catch { check(false,error.localizedDescription) }
    }
}
