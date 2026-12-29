import AppKit

struct AgentCandidate {
    let document: MuXDocument
    let selection: NSRange
    let review: String
}

private extension AgentPlan.Edit {
    var invalid: Problem { Problem("변경값을 확인할 수 없습니다 · \(key) \(after.prefix(60))") }
    func number() throws -> Double {
        guard let n = Double(after), n.isFinite else { throw invalid }
        return n
    }
    func flag() throws -> Bool {
        guard let v = Bool(after.lowercased()) else { throw invalid }
        return v
    }
    func setPage(_ value: inout PageFormat) throws {
        switch key {
        case "paper":
            guard let match = PageFormat.papers.first(where: { $0.0.lowercased() == after.lowercased() }) else { throw invalid }
            value.width = match.2
            value.height = match.3
        case "landscape": value.landscape = try flag()
        case "left": value.left = try number()
        case "right": value.right = try number()
        case "top": value.top = try number()
        case "bottom": value.bottom = try number()
        case "margin":
            let n = try number()
            value.left = n
            value.right = n
            value.top = n
            value.bottom = n
        case "columns":
            guard let n = Int(after), n == 1 || n == 2 else { throw invalid }
            value.columns = n
        case "gap": value.gap = try number()
        case "spread": value.spread = try number()
        case "indent": value.indent = try number()
        case "paragraph": value.paragraph = try number()
        case "captionBold": value.captionBold = try flag()
        case "captionItalic": value.captionItalic = try flag()
        case "captionSize" where PageFormat.capSizes.contains(after): value.captionSize = after
        case "captionFace" where PageFormat.capFaces.contains(after): value.captionFace = after
        case "captionAlign" where PageFormat.capAlignments.contains(after): value.captionAlign = after
        default: throw invalid
        }
    }
    func format(_ style: inout Style) throws {
        switch key {
        case "bold": style.bold = try flag()
        case "italic": style.italic = try flag()
        case "underline": style.under = try flag()
        case "strike": style.strike = try flag()
        case "code": style.setCode(try flag())
        case "color": style.fixColor(after)
        case "background": style.bg = after
        case "size": guard let n = Int(after) else { throw invalid }; style.fixSize(n)
        case "font": guard let f = fonts.firstIndex(of:after) else { throw invalid }; style.fixFace(f)
        case "koreanFont":
            guard let font = koreanFonts.first(where: { $0.name == after }) else { throw invalid }
            style.koreanFace = font.id
        case "alignment":
            guard let i = ["left","center","right","justify"].firstIndex(of:after) else { throw invalid }
            style.align = i
        default: throw invalid
        }
        guard style.valid else { throw invalid }
    }
    func patch(_ source: String) throws -> String {
        if before.isEmpty { return source + (source.isEmpty || source.hasSuffix("\n") ? "" : "\n") + after }
        let r = try unique(in:source)
        return (source as NSString).replacingCharacters(in:r,with:after)
    }
    func unique(in source: String) throws -> NSRange {
        let text = source as NSString
        let r = text.range(of:before,options:.literal)
        guard !before.isEmpty, r.location != NSNotFound, r == text.range(of:before,options:[.backwards,.literal]) else {
            throw Problem("수정할 내용을 한 곳으로 특정할 수 없습니다. 대상 문장을 선택해 다시 요청하세요.")
        }
        return r
    }
}

extension AgentRequest {
    func candidate(_ plan: AgentPlan, library: Library) throws -> AgentCandidate {
        guard !plan.changes.isEmpty, plan.changes.count <= 64 else {
            throw Problem(plan.changes.isEmpty ? String(plan.summary.prefix(1200)) : "한 번에 최대 64개까지 변경할 수 있습니다.")
        }
        let original = doc.string as NSString
        let body = NSMutableAttributedString(attributedString:doc.attributed)
        let initial = doc.settings.classProfile
        var profile = initial
        var config = doc.settings
        var preamble = try initial.parsed()
        var pageEdits = [AgentPlan.Edit]()
        var patches = [(NSRange,NSAttributedString)]()
        var fragments = [(NSRange,Run)]()
        var formatRanges = [NSRange]()
        var styleFiles = Set<String>()
        var details = [String]()
        let validator = TeX(settings:config,tokens:[],library:library)
        let objects = doc.tokens(custom:initial.declarations()).filter { $0.block != nil }
        func change(_ title: String, _ from: String, _ to: String) {
            // Present the actual local delta, independent of the model summary.
            let old = from.components(separatedBy:"\n")
            let new = to.components(separatedBy:"\n")
            let prefix = zip(old,new).prefix { $0 == $1 }.count
            let suffix = zip(old.dropFirst(prefix).reversed(), new.dropFirst(prefix).reversed()).prefix { $0 == $1 }.count
            let removed = old.dropFirst(prefix).dropLast(suffix).map { "− " + $0 }
            let added = new.dropFirst(prefix).dropLast(suffix).map { "+ " + $0 }
            details.append(([title] + removed + added).joined(separator:"\n"))
        }
        func guardCode(_ s: String) throws {
            if s.contains("^^") || s.range(of: #"\\(?:csname|endcsname|expandafter|input|include|openin|openout|read|write|special|immediate|catcode|directlua|shipout|loop|scantokens|newread|newwrite|filecontents|MuX[A-Za-z]*)\b|\\(?:begin|end)\s*\{(?:filecontents\*?|document)\}"#,options:.regularExpression) != nil {
                throw Problem("외부 파일 접근이나 편집기 내부 명령이 포함된 변경은 적용할 수 없습니다.")
            }
        }
        func validRange(_ range: NSRange) throws {
            guard range.location != NSNotFound, NSMaxRange(range) <= original.length,
                !original.substring(with:range).contains(marker),
                Range(range, in:doc.string) != nil else {
                throw Problem("개체나 글자의 일부를 덮어쓸 수 없습니다. 본문만 선택해 주세요.")
            }
        }
        for item in plan.changes {
            guard ![item.key,item.before,item.after].contains(where: { $0.contains("\0") || $0.contains(marker) }),
                item.after.utf8.count <= 300000 else { throw item.invalid }
            switch item.kind {
            case .page: pageEdits.append(item)
            case .package, .removePackage:
                let name = item.key.hasSuffix(".sty") ? String(item.key.dropLast(4)) : item.key
                guard Preamble.valid(name) && !name.hasPrefix("-") else { throw item.invalid }
                try guardCode(item.after)
                preamble = try preamble.setting(name+".sty", options:item.kind == .package ? item.after : nil)
            case .preamble:
                try guardCode(item.after)
                preamble = try Preamble(item.patch(preamble.text))
            case .style:
                let name = item.key
                guard shareStyles, name.hasSuffix(".sty"), ProjectFiles.valid(name) else {
                    throw Problem("내장 .sty 파일만 변경할 수 있습니다. 스타일 전송 옵션을 확인하세요.")
                }
                let existing = profile.resources[name]
                if existing == nil {
                    guard !name.contains("/"), !MacTeX.installed(name),
                        !library.entries.contains(where:{ $0.file == name }), !library.custom.contains(where:{ $0.file == name })
                    else { throw Problem("설치된 스타일 파일을 가릴 수 없습니다. 새 파일 이름을 지정하세요.") }
                    if !preamble.names.contains(String(name.dropLast(4))) {
                        preamble = try preamble.setting(name,options:"")
                    }
                }
                guard let code = String(data:existing ?? Data(),encoding:.utf8) else { throw item.invalid }
                let new = try item.patch(code)
                try guardCode(item.after)
                guard !new.trimmedTeX.isEmpty else { throw item.invalid }
                profile.resources[name] = Data(new.utf8)
                styleFiles.insert(name)
                change(name,code,new)
            case .caption:
                guard let id = Int(item.key), id > 0, id <= objects.count, var block = objects[id-1].block,
                      block.caption == item.before else { throw item.invalid }
                try validator.validateSource(item.after)
                let base = block.captionPieces(-1).first?.style ?? .caption(false)
                block.setCaption([CellRun(text:item.after,style:base)],-1)
                guard block.valid else { throw item.invalid }
                patches.append((objects[id-1].range,block.string))
                change("개체 \(id)  ·  캡션",item.before,item.after)
            case .format:
                let r = try item.before.isEmpty ? selection : item.unique(in:doc.string)
                try validRange(r)
                guard r.length > 0 else { throw Problem("서식을 바꿀 범위를 선택하세요.") }
                let part = NSMutableAttributedString(attributedString:body.attributedSubstring(from:r))
                var pos = 0
                while pos < part.length {
                    var span = NSRange()
                    var face = Style.read(part.attribute(styleKey,at:pos,effectiveRange:&span))
                    try item.format(&face)
                    part.setAttributes(face.attrs,range:span)
                    pos = NSMaxRange(span)
                }
                body.replaceCharacters(in:r,with:part)
                formatRanges.append(r)
                details.append("글자 서식  ·  \(item.key) → \(item.after)\n\(part.string)")
            case .selection, .append, .insert, .replace:
                let r: NSRange
                switch item.kind {
                case .selection:
                    guard selection.length > 0 else { throw Problem("바꿀 본문을 선택하세요.") }
                    r = selection
                case .append: r = NSRange(location:original.length,length:0)
                case .insert: r = NSRange(location:selection.location,length:0)
                default: r = try item.unique(in:doc.string)
                }
                try validRange(r)
                try validator.validateSource(item.after)
                let base = r.length == 0 ? typing : Style.read(body.attribute(styleKey,at:r.location,effectiveRange:nil))
                fragments.append((r,Run(item.after,base)))
                change(r.length == 0 ? "본문 삽입  ·  \(r.location)" : "본문 변경  ·  \(r.location)",
                       original.substring(with:r),item.after)
            }
        }
        if !pageEdits.isEmpty {
            let old = PageFormat(preamble,metrics:preamble.text == initial.source ? metrics : nil)
            var new = old
            for item in pageEdits { try item.setPage(&new) }
            try new.validate()
            preamble = try LayoutCode.update(preamble,from:old,to:new)
        }
        guard preamble.cls == config.cls else { throw Problem("클래스 교체는 파일 메뉴에서 진행하세요.") }
        profile.source = preamble.text
        if profile != initial {
            let resolved = try library.prepared(profile)
            guard styleFiles.isSubset(of:Set(resolved.resources.keys)) else { throw Problem("변경한 스타일이 문서에서 사용되지 않습니다.") }
            if resolved.source != initial.source { change("Preamble 및 문서 설정",initial.source,resolved.source) }
            for name in Set(initial.dependencies).subtracting(resolved.dependencies).sorted() {
                details.append("내장 의존 파일 해제  ·  \(name)")
            }
            for name in Set(resolved.dependencies).subtracting(initial.dependencies).subtracting(styleFiles).sorted() {
                details.append("내장 의존 파일 추가  ·  \(name)")
            }
            try config.install(resolved)
        }
        // Normalize only newly inserted content with the proposed declarations.
        // Existing styled runs, objects and the cursor's UTF-16 offset survive.
        for (r, run) in fragments {
            let fragment = MuXDocument(settings:config,runs:[run]).editableCopy().explicitLists().upgradeRawObjects()
            patches.append((r,fragment.attributed))
        }
        var cursor = selection
        var limit = Int.max
        for (r, replacement) in patches.sorted(by: { $0.0.location > $1.0.location }) {
            guard NSMaxRange(r) <= limit, r.location < limit,
                  !formatRanges.contains(where: { NSIntersectionRange(r,$0).length > 0 }) else {
                throw Problem("변경 범위가 겹칩니다. 한 구간에 한 번씩만 수정하도록 요청해 주세요.")
            }
            limit = r.location
            body.replaceCharacters(in:r,with:replacement)
            cursor = NSRange(location:r.location+replacement.length,length:0)
        }
        let value = MuXDocument.capture(body,config)
        if !fragments.isEmpty && EnvironmentTree.unclosed(in:value.string as NSString) >
            EnvironmentTree.unclosed(in:original) {
            throw Problem("변경 후 시작과 끝이 맞지 않는 환경이 있습니다. 환경 이름과 중첩 순서를 확인하세요.")
        }
        guard value != doc else { throw Problem("현재 문서와 같은 내용입니다.") }
        return AgentCandidate(document:value,selection:cursor,review:details.joined(separator:"\n\n"))
    }
}
