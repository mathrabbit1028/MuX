import AppKit

extension MuXDocument {
    static func plot(_ overtone: Bool) -> Photo {
        let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 900, pixelsHigh: 340, bitsPerSample: 8, samplesPerPixel: 4,
            hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
        ink(overtone ? "F5F3ED" : "F4F1FA").setFill()
        NSRect(x: 0, y: 0, width: 900, height: 340).fill()
        for j in 1...9 {
            ink("DBD6E8").setFill()
            NSRect(x: j * 90, y: 32, width: 1, height: 276).fill()
        }
        for j in 1...3 {
            ink(j == 2 ? "ADA3C5" : "DFDBE9").setFill()
            NSRect(x: 30, y: j * 85, width: 840, height: 2).fill()
        }
        let path = NSBezierPath()
        for x in 30...870 {
            let a = Double(x - 30) * 4 * Double.pi / 840
            let y = 170 + 102 * (sin(a) + (overtone ? 0.44 * sin(3 * a) + 0.15 * sin(5 * a) : 0))
            let point = NSPoint(x: Double(x), y: y)
            if x == 30 { path.move(to: point) } else { path.line(to: point) }
        }
        ink(overtone ? "BC7041" : "634891").setStroke()
        path.lineWidth = 7
        path.lineCapStyle = .round
        path.stroke()
        NSGraphicsContext.restoreGraphicsState()
        return Photo(
            png: rep.representation(using: .png, properties: [:])!, width: 0.48,
            caption: overtone ? "배음이 섞인 파형" : "기본 파형")
    }
    static var illustrated: MuXDocument {
        var grid = Grid(rows: 4, cols: 3)
        grid.widths = [0.4, 0.3, 0.3]
        grid.values = [
            ["주파수 성분", "기본 파형", "합성 파형"], ["기본음", "1.00", "1.00"], ["제3 고조파", "0.00", "0.44"],
            ["제5 고조파", "0.00", "0.15"],
        ]
        grid.update(Span(0, 0, 0, 2)) { d in
            d.fill = "644C96"
            d.style = Style(face: 1, size: 10, bold: true, color: "FFFFFF", align: 1)
        }
        grid.update(Span(2, 0, 2, 2)) { $0.fill = "F4F1FA" }
        let t = Block(grid: grid, caption: "기본음에 대한 상대 진폭", label: "tab:amplitude")
        let b = Block(photos: [plot(false), plot(true)], caption: "같은 기본 주파수에서 파형의 변화", label: "fig:waves")
        return MuXDocument(runs: [
            Run(
                "MuX     /     Manage your TeX\n",
                Style(face: 1, size: 10, bold: true, color: "675099")),
            Run("\n", Style(size: 8)),
            Run("소리의 모양\n", Style(size: 28, bold: true, color: "30253E")),
            Run("파형과 배음의 관계\n", Style(face: 1, size: 14, color: "634891")),
            Run("\n", Style(size: 7)),
            Run("그림 \\ref{fig:waves}의 두 파형은 기본 주파수가 같다. 두 번째 파형에는 기본음보다 주파수가 세 배, 다섯 배 높은 성분이 더해졌다.\n"),
            Run(block: b),
            Run("\n\n", Style(size: 9)),
            Run("표 \\ref{tab:amplitude}은 각 성분의 진폭을 기본음의 진폭에 대한 비율로 나타낸 것이다.\n"),
            Run(block: t),
            Run("\n\n", Style(size: 10)),
            Run("직접 편집하기   ", Style(face: 1, size: 10, bold: true, color: "634891")),
            Run(
                "그림을 끌어 옮기고 오른쪽 아래 모서리로 크기를 바꿔 보세요.\n표는 이동 손잡이로 옮기고, 셀은 두 번 클릭해 여러 줄을 입력할 수 있습니다.",
                Style(face: 1, size: 10, color: "634891")),
        ])
    }
}
extension Editor {
    @objc func objectExample() {
        addDocument(.illustrated, url: nil, example: true)
    }
}


extension MuXDocument {
    static var flowDemo: MuXDocument {
        var table = Grid(rows: 3, cols: 2)
        table.widths = [0.43, 0.57]
        table.values = [["선택 범위", "글꼴을 바꾸면"], ["전체 선택", "본문과 표, 캡션에 적용"], ["표의 한 칸", "선택한 칸에만 적용"]]
        table.update(Span(0, 0, 0, 1)) {
            $0.fill = "644C96"
            $0.style = Style(face: 1, size: 10, bold: true, color: "FFFFFF", align: 1)
        }
        table.update(Span(2, 0, 2, 1)) { $0.fill = "F4F1FA" }
        var f = MuXDocument(runs: [
            Run(
                "MuX     /     Manage your TeX\n",
                Style(face: 1, size: 10, bold: true, color: "634891")),
            Run("\\vspace{7mm}\n"),
            Run("두 쪽에 걸친 인용문\n", Style(size: 22, bold: true, color: "30253E")),
            Run("아래 인용문에서 글자를 클릭해 직접 수정해 보세요. 문장이 길어지면 다음 쪽으로 이어집니다.\n", .body),
            Run("\\begin{quote}\n", .body),
            Run("첫째 쪽\n", Style(face: 1, size: 13, bold: true, color: "634891")),
            Run("책의 판형이 작아지면 한 줄에 담기는 글자 수도 줄어듭니다. 한 줄이 차면 줄이 바뀌고, 지면이 차면 글은 다음 쪽으로 이어집니다.\n", .body),
            Run("왼쪽 여백에서 쪽 나눔을 선택한 뒤 Delete 키를 눌러 보세요. 두 문단이 한 쪽으로 모입니다.\n", .body),
            Run("\\newpage\n", .body),
            Run("둘째 쪽\n", Style(face: 1, size: 13, bold: true, color: "634891")),
            Run("새 쪽에서도 들여쓰기와 인용문의 폭이 유지됩니다. 아래에서 인용문이 끝나면 본래 문단 폭으로 돌아옵니다.\n\\end{quote}\n", .body),
            Run("표와 본문 글꼴 바꾸기\n", Style(size: 18, bold: true, color: "30253E")),
            Run("Ctrl + A 또는 Command + A로 문서 전체를 선택하고 도구 막대에서 글꼴을 고르세요.\n", .body),
            Run(block: Block(grid: table, caption: "선택 범위에 따른 글꼴 적용", label: "tab:fonts")),
        ])
        try! f.settings.install(
            ClassProfile(
                source: #"""
                    \documentclass[a5paper,11pt]{article}
                    \usepackage[margin=20mm]{geometry}
                    \setlength{\parindent}{0pt}
                    \setlength{\parskip}{6pt}
                    \linespread{1.17}
                    """#))
        return f
    }
}

extension Editor {
    @objc func openFlowDemo() {
        addDocument(.flowDemo, url: nil, example: true)
    }
}


extension MuXDocument {
    static var commandDemo: MuXDocument {
        var f = MuXDocument(runs: [
            Run(
                "MuX     /     Manage your TeX\n",
                Style(face: 1, size: 10, bold: true, color: "634891")),
            Run("\\vspace{7mm}\n"),
            Run("페이지를 나누는 방법\n", Style(size: 22, bold: true, color: "30253E")),
            Run("왼쪽 여백의 표시를 클릭하면 조판 명령을 선택할 수 있습니다. 두 번 클릭하면 원문이 열립니다.\n", .body),
            Run("\\vspace{10mm}\n"),
            Run("01    고정 간격\n", Style(face: 1, size: 14, bold: true, color: "634891")),
            Run("이 단락 위에는 10 mm의 여백이 있습니다. 값을 5 mm로 바꿔 보세요.\n", .body),
            Run("\\vspace{\\stretch{1}}\n"),
            Run("02    남은 공간 채우기\n", Style(face: 1, size: 14, bold: true, color: "634891")),
            Run("위 명령이 남은 공간을 채워 이 문장이 쪽 아래에 놓입니다. 다음 단락은 새 쪽에서 시작합니다.\n", .body),
            Run("\\newpage\n"),
            Run("두 번째 페이지\n", Style(size: 22, bold: true, color: "30253E")),
            Run("여백의 newpage를 선택해 삭제하면 이 문단이 앞쪽으로 이동합니다. Command + Z로 되돌릴 수 있습니다.", .body),
        ])
        try! f.settings.install(
            ClassProfile(
                source: #"""
                    \documentclass[a5paper,11pt]{article}
                    \usepackage[margin=20mm]{geometry}
                    \setlength{\parindent}{0pt}
                    \setlength{\parskip}{5pt}
                    \linespread{1.15}
                    """#))
        return f
    }
}
extension Editor {
    @objc func openCommandDemo() {
        addDocument(.commandDemo, url: nil, example: true)
    }
}
