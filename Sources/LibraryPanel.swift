import AppKit
import UniformTypeIdentifiers

struct LibraryRow {
    var title: String
    var info: String
}
final class LibraryPicker: NSObject, NSTableViewDataSource, NSTableViewDelegate, NSSearchFieldDelegate {
    let table = NSTableView(), search = NSSearchField()
    var rows = [LibraryRow](), visible = [Int]()
    let a = NSAlert()
    func numberOfRows(in tableView: NSTableView) -> Int { visible.count }
    func tableView(_ tableView: NSTableView, viewFor column: NSTableColumn?, row: Int) -> NSView? {
        guard visible.indices.contains(row) else { return nil }
        let entry = rows[visible[row]]
        let t =
            column?.identifier.rawValue == "name"
            ? label(entry.title, 13, .medium) : label(entry.info, 12, .regular, muted)
        t.toolTip = t.stringValue
        return t
    }
    func tableViewSelectionDidChange(_ notification: Notification) {
        a.buttons.first?.isEnabled = visible.indices.contains(table.selectedRow)
    }
    func controlTextDidChange(_ obj: Notification) {
        let query = search.stringValue.trimmedTeX
        let q = query.lowercased().hasSuffix(".sty") ? String(query.dropLast(4)) : query
        visible = rows.indices.filter {
            q.isEmpty || rows[$0].title.localizedCaseInsensitiveContains(q)
                || rows[$0].info.localizedCaseInsensitiveContains(q)
        }
        if !q.isEmpty {
            visible =
                visible.filter { rows[$0].title.lowercased().hasPrefix(q.lowercased()) }
                + visible.filter { !rows[$0].title.lowercased().hasPrefix(q.lowercased()) }
        }
        table.reloadData()
        if !visible.isEmpty {
            table.selectRowIndexes(IndexSet(integer: 0), byExtendingSelection: false)
            table.scrollRowToVisible(0)
        }
        a.buttons.first?.isEnabled = !visible.isEmpty
    }
    @objc func accept() { if table.selectedRow >= 0 { NSApp.stopModal(withCode: .alertFirstButtonReturn) } }
    func choose(_ items: [LibraryRow], title: String, hint: String, button: String, extra: String? = nil) -> Int? {
        rows = items
        a.messageText = title
        a.informativeText = hint
        let box = Panel(.clear)
        box.frame = NSRect(x: 0, y: 0, width: 540, height: 295)
        box.put(search, 0, 0, 540, 27)
        search.placeholderString = "이름 또는 설명 검색"
        search.delegate = self
        let scroll = box.put(NSScrollView(), 0, 36, 540, 259)
        scroll.hasVerticalScroller = true
        scroll.borderType = .bezelBorder
        for (key, title, width) in [("name", "이름", 194.0), ("info", "설명", 312.0)] {
            let c = NSTableColumn(identifier: NSUserInterfaceItemIdentifier(key))
            c.title = title
            c.width = width
            table.addTableColumn(c)
        }
        table.usesAlternatingRowBackgroundColors = true
        table.rowHeight = 26
        table.target = self
        table.doubleAction = #selector(accept)
        table.dataSource = self
        table.delegate = self
        scroll.documentView = table
        a.accessoryView = box
        a.addButton(withTitle: button)
        a.addButton(withTitle: "취소")
        if let extra { a.addButton(withTitle: extra) }
        controlTextDidChange(Notification(name: NSControl.textDidChangeNotification))
        a.window.initialFirstResponder = search
        let result = a.runModal()
        if extra != nil && result == .alertThirdButtonReturn { return -1 }
        guard result == .alertFirstButtonReturn, visible.indices.contains(table.selectedRow) else { return nil }
        return visible[table.selectedRow]
    }
}

extension Editor {
    func searchPackage() {
        let used = Set(settings.files + settings.classProfile.dependencies)
        let names = Set(MacTeX.packages + builtins.filter { !$0.cls }.map(\.name)).filter {
            !used.contains($0 + ".sty")
        }.sorted()
        let hints = [
            "hyperref": "목차, 인용과 링크 연결", "booktabs": "논문용 표 구분선", "graphicx": "그림 삽입과 크기 조절", "kotex": "한글 조판",
            "siunitx": "수치와 단위", "enumitem": "목록 간격과 번호 설정", "microtype": "활자 간격", "fancyhdr": "머리말과 꼬리말",
            "titlesec": "제목 서식", "fontspec": "시스템 글꼴 설정",
        ]
        let rows = names.map { name in
            LibraryRow(
                title: name,
                info: builtins.first { !$0.cls && $0.name == name }?.desc ?? hints[name] ?? name + ".sty  ·  MacTeX"
            )
        }
        guard
            let i = LibraryPicker().choose(
                rows, title: "패키지 검색", hint: "MacTeX에서 사용할 수 있는 패키지 \(rows.count)개입니다. 추가한 패키지는 문서 설정에서 옵션을 편집하세요.",
                button: "패키지 추가")
        else { return }
        editPackage(names[i] + ".sty", options: "")
    }
    func chooseStyleFile() {
        let saved = library.entries.filter { !$0.isClass }
        let legacy = library.custom.filter { !$0.cls }
        let rows =
            saved.map { LibraryRow(title: $0.name, info: $0.file + ($0.description.map { " · " + $0 } ?? "")) }
            + legacy.map { LibraryRow(title: $0.file, info: $0.desc) }
        guard
            let i = LibraryPicker().choose(
                rows, title: "스타일 라이브러리",
                hint: rows.isEmpty ? "저장한 스타일이 없습니다. .sty 파일을 직접 열어 추가할 수 있습니다." : "선택한 스타일과 관련 파일을 현재 클래스에 복사합니다.",
                button: "문서에 추가", extra: ".sty 파일 열기…")
        else { return }
        if i == -1 {
            importFile(styleOnly: true)
            return
        }
        let file = i < saved.count ? saved[i].file : legacy[i - saved.count].file
        let files = i < saved.count ? saved[i].resources : [:]
        if settings.files.contains(file) && files[file] == settings.profile?.resources[file] {
            options(file)
            return
        }
        editPackage(file, options: settings.options[file] ?? "", files: files)
    }
    @objc func saveCurrentClass() {
        if settleDraft() { offerLibrary(importing: false) }
    }
    @discardableResult func offerLibrary(importing: Bool, requireClass: Bool = false) -> Bool {
        let profile = settings.classProfile
        let styles = profile.dependencies.filter { $0.hasSuffix(".sty") }
        let a = NSAlert()
        a.messageText = importing ? "가져온 양식을 라이브러리에 저장할까요?" : "라이브러리에 저장"
        a.informativeText =
            "클래스에는 패키지 설정, 내장 파일, Preamble의 주석과 저자 정보까지 포함됩니다. 따로 사용할 스타일도 선택해 이름을 지정하세요."
            + (importing ? "\n건너뛰어도 문서에는 관련 파일이 보관됩니다." : "")
        let box = Panel(.clear)
        let h = CGFloat(styles.count + 1) * 39 + 6
        box.frame = NSRect(x: 0, y: 0, width: 476, height: h)
        var fields = [(NSButton, NSTextField)]()
        for (i, key) in ([settings.cls + ".cls"] + styles).enumerated() {
            let y = CGFloat(i) * 39 + 4
            let kind = NSButton(checkboxWithTitle: key, target: nil, action: nil)
            kind.toolTip = key
            kind.state = i == 0 && !importing ? .on : .off
            kind.isEnabled = i != 0 || !requireClass
            box.put(kind, 0, y + 2, 205, 23)
            let suggestion =
                i == 0
                ? (importing ? settings.imported?.title ?? settings.cls : profile.title ?? settings.cls)
                : (key as NSString).deletingPathExtension
            let field = box.put(NSTextField(string: suggestion), 208, y, 261, 26)
            field.placeholderString = "표시 이름"
            fields.last?.1.nextKeyView = field
            fields.append((kind, field))
        }
        if h > 278 {
            let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 500, height: 278))
            scroll.documentView = box
            scroll.hasVerticalScroller = true
            a.accessoryView = scroll
        } else {
            a.accessoryView = box
        }
        a.addButton(withTitle: "선택 저장")
        a.addButton(withTitle: importing ? "건너뛰기" : "취소")
        if importing {
            a.buttons[0].keyEquivalent = ""
            a.buttons[1].keyEquivalent = "\r"
        }
        while a.runModal() == .alertFirstButtonReturn {
            do {
                var selected = [LibraryEntry]()
                for (i, pair) in fields.enumerated() where pair.0.state == .on {
                    let name = pair.1.stringValue
                    if i == 0 {
                        selected.append(try LibraryEntry(name, profile: profile))
                    } else {
                        selected.append(try LibraryEntry(name, style: styles[i - 1], files: profile.resources))
                    }
                }
                guard !selected.isEmpty else { throw Problem("저장할 클래스 또는 스타일을 선택하세요.") }
                try library.saveEntries(selected)
                return true
            } catch { showError(error) }
        }
        return false
    }
    @objc func manageLibrary() {
        let rows = library.entries.map {
            LibraryRow(title: $0.name, info: ($0.isClass ? "클래스  ·  " : "스타일  ·  ") + $0.file
                + ($0.description.map { "  ·  " + $0 } ?? ""))
        }
        guard
            let i = LibraryPicker().choose(
                rows, title: "라이브러리 관리",
                hint: rows.isEmpty ? "새 양식을 등록하거나 파일 메뉴에서 현재 클래스를 저장하세요." : "라이브러리에서 삭제해도 문서에 복사된 파일은 그대로 유지됩니다.",
                button: "선택 삭제…", extra: "파일 등록…")
        else { return }
        if i < 0 {
            importResource()
            return
        }
        let entry = library.entries[i]
        let a = NSAlert()
        a.messageText = "‘\(entry.name)’을 라이브러리에서 삭제할까요?"
        a.addButton(withTitle: "취소")
        a.addButton(withTitle: "삭제")
        if a.runModal() == .alertSecondButtonReturn {
            do { try library.saveEntries([], removing: entry.id) } catch { showError(error) }
        }
    }
    @objc func importResource() { importFile(styleOnly: false) }
    func importFile(styleOnly: Bool) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = (styleOnly ? ["sty"] : ["cls", "sty"]).compactMap {
            UTType(filenameExtension: $0)
        }
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let name = url.deletingPathExtension().lastPathComponent
        let cls = url.pathExtension.lowercased() == "cls"
        let file = name + (cls ? ".cls" : ".sty")
        let hint = "신뢰할 수 있는 파일만 여세요. 같은 폴더의 의존 파일도 함께 읽습니다." + (cls ? "\n등록한 양식은 파일 → 문서 클래스 변경…에서 선택하세요." : "")
        guard let values = fields(file, hint, [("표시 이름", name), ("설명", "")], button: styleOnly ? "등록 후 추가" : "등록")
        else { return }
        do {
            var resolver = ProjectFiles(root: url.deletingLastPathComponent(), library: library)
            try resolver.collect(file)
            guard resolver.files[file] != nil else { throw Problem("파일을 찾지 못했습니다. 이름을 확인하세요.") }
            var entry: LibraryEntry
            if cls {
                var base = ClassProfile.base(name)
                base.resources = resolver.files
                entry = try LibraryEntry(values[0], profile: base)
            } else {
                entry = try LibraryEntry(values[0], style: file, files: resolver.files)
            }
            entry.description = values[1].isEmpty ? nil : values[1]
            try library.saveEntries([entry])
            if styleOnly { editPackage(file, options: "", files: entry.resources) }
        } catch { showError(error) }
    }
}
