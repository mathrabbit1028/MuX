# MuX 개발 인수인계

MuX(Manage your TeX)는 Swift 5와 AppKit, PDFKit, XeLaTeX를 사용하는 macOS 편집기다. 소스와 리소스는 이 폴더에 있다. 이전 채팅이나 원본 작업 폴더에 의존하지 않는다.

## 빌드와 확인

- 프로젝트 루트에서 `./build.command`를 실행한다. 산출물은 `build/MuX.app`이며 로컬 서명한다. 앱 버전과 파일 연결은 `Info.plist`에서 관리한다. 아이콘은 `Resources/Icon.swift`로 생성한다.
- `./build.command --check`는 로그인된 macOS 데스크톱에서 실행한다. 별도 임시 앱을 빌드하고, 테스트용 라이브러리와 합성 문서를 써서 편집·조판·내보내기·변경 적용·취소를 확인한다. 기본 검사는 Codex에 연결하지 않는다. 실패 시 첫 FAIL과 조판 로그를 확인한다. 테스트 코드는 `MUX_TESTS` 빌드에만 포함한다.
- 화면을 고치면 파일 메뉴의 표와 그림 예제, 빈 문서, 마지막 탭을 닫은 화면을 확인한다. UI 강조색은 연보라 계열이다. 문서 안의 사용자가 지정한 색은 그대로 둔다.

## 작업 위치

| 주제 | Sources 아래의 시작점 |
| --- | --- |
| 실행, 메뉴, 탭별 상태 | main.swift, UI.swift, Actions.swift, DocumentTabs.swift, Welcome.swift |
| 문서와 편집 | Model.swift의 MuXDocument, Canvas.swift의 Paper, DirectEditing.swift |
| 명령과 환경 | Syntax.swift, EnvironmentTree.swift, Declarations.swift, Gutter.swift, EnvironmentEditing.swift |
| 조판 및 역매핑 | Engine.swift, Compilation.swift, Typeset.swift, NativeText.swift, FormulaPositions.swift |
| 가져오기와 내보내기 | TeXImport.swift, TeXBody.swift, TeXGenerated.swift, ProjectFiles.swift |
| 설정과 스타일 | Preamble.swift, PageFormat.swift, LayoutCode.swift, StyleLibrary.swift, AppFonts.swift |
| 개체 및 인용 | Objects.swift, ObjectSource.swift, ObjectFlow.swift, TableText.swift, Citations.swift |
| 문서 에이전트 | AgentBridge.swift의 지침 및 스키마, AgentEditing.swift의 변경 검증, AgentPanel.swift의 검토와 적용 |

## 유지할 동작

- `.mux`는 Codable JSON이다. 무결성 검사, 서식과 글꼴 ID, 객체 표시 문자 U+FFFC, UTF-16 위치를 보존한다. 가져온 `.tex`의 관련 파일은 문서에 내장될 수 있다.
- 편집 기준은 실제 조판 위치다. 일반 본문과 중첩 환경 내부는 직접 편집한다. 환경의 양 끝은 여백에서 짝을 지어 고친다. 인수와 명령은 원문 편집을 유지한다. 버튼과 직접 입력이 같은 구문으로 왕복해야 한다.
- 문서 클래스 설정은 현재 문서의 사본이다. GUI와 Preamble을 함께 갱신한다. 개인 라이브러리는 `~/Library/Application Support/MuX/Library`에서만 읽고 쓴다. 추가 글꼴은 `~/Library/Application Support/MuX/Fonts`에서 읽는다.
- 에이전트는 현 탭의 스냅샷을 바탕으로 변경 목록을 반환한다. 전송할 데이터를 확인할 수 있게 한다. 스타일 원문은 사용자가 선택할 때만 전송한다. 조판 실패, 원본 변경, 취소 시 문서 상태를 보존하고 적용은 한 번에 실행 취소할 수 있어야 한다.
- 공개 전 `git diff --cached --stat`과 `git ls-files`를 점검한다. 개인 라이브러리, 원문, 글꼴 추가본, 자격 증명, 빌드 산출물은 커밋하지 않는다. 새 파일 유형은 `.gitignore`의 허용 목록을 확인한다.
