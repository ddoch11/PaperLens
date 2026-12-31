# PaperLens v2

네이티브 macOS 앱. 영어 논문을 고른 언어(한국어, 일본어, 중국어 간체·번체, 스페인어, 프랑스어, 독일어)로 번역해 읽고, 문장 단위로 원문과 대조하며, 결과를 일반 폴더(기본 `~/Documents/PaperLens`)나 Obsidian vault의 논문 워크플로우(`10_INBOX/`)에 저장한다. 앱 화면은 영어가 기본이고 한국어를 고를 수 있다.
PDF 파일은 "레이아웃 유지 모드"로 가져온다: 원본 PDF의 글 덩어리 자리에 번역을 채운 번역 PDF를 만들고, 원본·번역 PDF를 나란히 놓고 문장을 서로 연결한다.
그 밖의 웹 링크는 "웹 페이지 모드"로 가져온다: 원본 페이지를 앱 안의 웹 뷰에 그대로 띄우고 글자만 그 자리에서 한국어로 바꾼다 (배치·스타일·사이트 스크립트 유지).
방향·설계의 정본은 vault의 `35_Projects/PaperLens/PaperLens v2 방향성.md`, 단계별 계획은 `PaperLens v2 구현 계획.md`.
이전 Next.js 웹앱은 `legacy-web` 브랜치에만 있다.

## 빌드

```bash
swift build                      # 전체 (Core, CLI, 앱)
swift test                       # PaperLensCoreTests
swift run paperlens-cli <cmd>    # UI 없이 파이프라인 실행 (import/translate/show/render/export-vault/health)
scripts/build_app.sh [--install] # build/PaperLens.app 조립 (+ /Applications 설치)
```

Xcode 프로젝트 파일은 없다. Xcode에서는 `Package.swift`를 연다.

## 구조

```
Sources/PaperLensCore/   라이브러리 (UI 없음)
  Model/        Paper, Section, Block, Paragraph, Sentence / Translation, PaperDocument (translation.json), PaperFigures (그림 뷰어에 넘길 것만 추리기, 웹 페이지·레이아웃 PDF의 그림 목록을 뷰어용 논문으로 바꾸기, 저장할 파일 이름)
  Importers/    ArxivID, LaTeXMLParser (arXiv HTML/ar5iv), ArxivHTMLImporter (fetch+figures+metadata), ImageFetcher (그림 받기·다시 시도), PDFImporter (구조 폴백),
                PDFFigureExtractor, PDFTextLocator (NormalizedText)
  Web/          웹 페이지 모드: WebPageIndex (web.json), WebPageSession (화면 밖 WKWebView), WebPageImporter, PagePictureFiles (페이지의 그림을 파일로: 뷰어와 요약 영상이 같이 씀), OutsideLink (페이지와 논문이 시스템에 넘길 수 있는 주소, 웹 뷰가 스스로 띄울 수 있는 주소, 내려받는 파일의 이름). 페이지 스크립트는 Reader/webpage.js
  Layout/       레이아웃 유지 모드: LayoutModel (layout.json / layout-index.json), LayoutFigures (설명 글로 그림 자리를 찾아 PDF로 오려 내기), LayoutExtractor (줄→블록→단위, 역할 분류),
                TranslatedPDFRenderer (translated.pdf + 문장 좌표와 줄마다 글자 위치 색인), LayoutWords (고른 글자를 두 PDF에서 읽고 다시 찾기), FormulaSetter (⟦m⟧ → 조판한 수식), LaTeXPlainText (⟦m⟧ → 유니코드 수식 텍스트), LayoutIndices (글자 크기로 첨자 찾기)
  Text/         SentenceSplitter (NLTokenizer + 약어 보정), TextNormalizer, MathPlaceholder (⟦m12⟧)
  Translation/  TranslationProvider, ClaudeCLIProvider, CodexCLIProvider, CLIRunner/CLILocator,
                TranslationPrompt (version!), AlignmentValidator, Batcher, TranslationRunner (actor, 재개 가능),
                ModelCatalog (설치된 CLI에 모델 목록을 물어봄)
  Library/      LibraryEntry (library.json, 앱만 쓴다), LibraryFolders (folders.json: 사이드바의 폴더와 논문 순서, 한 단계),
                RequestBox (requests/: `paperlens` 명령과 앱이 주고받는 요청·결과 파일),
                PaperSearch (모든 논문에서 찾기: 내용과 제목을 따로 답한다. 글을 소문자 바이트로 펴 두고 memmem으로 찾는다)
  Notes/        PaperNotes (논문 폴더의 notes.json: 메모, 질문 대화, 문장 위치 NoteAnchor, 고른 글자 NotePiece, 다시 읽은 뒤 reanchor, 표시 Mark), Bookmark ("여기까지 읽음": 마지막으로 읽은 문단, 비율·절 이름은 ReadingOrder가 잰다)
  Accounts/     CLIAccount (Claude·GPT·Gemini 로그인: 각 CLI의 login 명령 실행과 상태 확인, 로그인 없음 판별 looksSignedOut)
  Ask/          AskAgent (claude / codex / agy CLI 호출과 출력 해석, 회사 로고), AskRunner, AskPrompt, AnswerText (메모로 저장한 답을 SwiftUI로 보여 줄 글로)
  Film/         요약 영상: Storyboard (대본 형식과 검사), StoryboardPrompt (설계·장 지시문, FilmPlan), FilmTiming, NarrationVoice (고를 수 있는 목소리 목록), Narrator (Voice/narrate.py를 uv 환경에서 실행, 받아쓰기로 확인), FilmRenderer (film.html을 화면 밖에서 그려 MP4로), FilmMaker (전체 흐름, SummaryFilm)
  Voice/        narrate.py, requirements.txt   <- 리소스
  Vault/        VaultExporter (11_Translations/<slug>/, 번역.md, inbox 노트), PlainFolder (일반 폴더: 사이드바 폴더를 따라 <폴더>/<제목>/에 사본), MarkdownRenderer (둘이 같이 쓰는 번역문 Markdown)
  Language/     UILanguage (앱 화면 언어, `L("...")`), Korean (영어 문장 → 한국어 표), TargetLanguage (번역 언어)
  Util/         Hashing, ReaderBundle (reader 설치·preview.html), SettingsUpgrade (예전 버전의 설정에 없는 값 채우기)
  Reader/       words.js (페이지 글의 번역표 `PLText`) / reader.html / reader.css / reader.js / marks.js (고른 글자 찾기와 칠하기, 형광펜 띠와 연필 밑줄, webpage.js와 같이 씀) / fonts/ (PL Serif KR = Noto Serif KR, OFL) / katex/, viewer.html / viewer.css / viewer.js (그림 뷰어), film.html / film.css / film.js (요약 영상 화면), drawing.css (TikZ 그림 속 글자, 둘이 같이 씀)   <- 리소스. Swift 파일을 두면 안 됨
Sources/paperlens-cli/   검증용 CLI
Sources/paperlens-command/  사용자·에이전트용 터미널 명령 `paperlens` (add, list). 앱 안 Contents/Helpers/paperlens로 들어간다
agent/paperlens/SKILL.md 에이전트가 읽는 `paperlens` 사용법 (scripts/install_command.sh가 ~/.claude, ~/.codex에 연결)
Sources/PaperLens/       SwiftUI 앱: AppStore(상태·흐름), ReaderController(WKWebView 브리지), ContentView (창 배치·위 막대), LibrarySidebar,
                         Theme (색 `PL`·버튼·탭·카드. 색을 바꾸면 reader.css의 --pl-*도 같이), WindowChrome (종이와 탭 도형, 창 버튼 위치, 폭 조절),
                         PDFPanel, LayoutPDFView (원본·번역 PDF 대조, 클릭·hover 연결), WebPageView (원본 웹 페이지 위 번역), SettingsView (설정 창 `SettingsWindow`, 그 안의 한 장과 목차), SettingsParts (설정과 첫 실행 화면이 같이 쓰는 줄·카드·메뉴), SetupView (첫 실행), Accounts (로그인), PaperFiles (폴더·Obsidian에 저장, 폴더를 바꾸면 사본도 옮기기), AppSettings,
                         SidebarOutline (폴더 접기·끌어 옮기기, NSOutlineView), LibrarySearch (왼쪽 위 검색 칸과 결과 목록), NotesController (메모·질문 흐름, AppStore 확장),
                         NotesPanel (오른쪽 패널), ModelLists (모델 목록 갱신 시점·보관, 모델 고르는 메뉴), AskChoice (질문 칸 아래의 버튼과 모델·effort 카드), ChatPage (질문과 답을 그리는 페이지, `Reader/chat.js`), Waiting (한도·혼잡으로 기다리는 표시, "실패 이유"), CommandInbox (`paperlens` 명령의 요청 처리), MissingImages (빠진 그림 나중에 받기), FigureViewer (그림 뷰어: 창을 덮는 층, 따로 띄운 창, 복사·저장, 그림 파일 만들기), PagePictures (웹 페이지와 레이아웃 PDF의 그림을 뷰어가 달라고 할 때 만들기), WordMark (PDF 위의 형광펜 색과 두 쪽 사이 그림자, 띠 모양은 Core의 `Notes/MarkBand`), SelectionPencil (PDF에서 고른 글의 연필 밑줄), SummaryVideo (요약 영상: 만들기, 목소리 고르기, 패널 탭, 재생), DebugHooks (PAPERLENS_UI_PROBE: 사람 없이 화면 확인)
Tests/PaperLensCoreTests/  Fixtures/ 에 arXiv·ar5iv HTML 샘플
fixtures/                reader 미리보기용 샘플 데이터 (preview.html)
macos/                   Info.plist, 아이콘(원본 icon/*.svg → scripts/make_icon.swift가 PaperLens.icns와 Assets.car를 만든다)
docs/intent/             기능별로 사용자와 정한 목표와 하지 않을 것
docs/readme/             README의 그림 (draw.py가 영어판과 한국어판(-ko)을 그린다. 글자는 윤곽선이라 고치려면 다시 그려야 한다)
```

## 핵심 규칙 (바꾸면 안 되는 계약)

- 번역 가능한 모든 것(제목·초록·섹션 제목·본문·캡션·목록 항목)은 `Paragraph { id, sentences[] }`. 문장 id는 `p{n}-s{k}`.
- 문장 대응은 번역 결과에 들어 있다: 번역 문장마다 `src: [원문 문장 id]`. `AlignmentValidator`가 검증하고, 실패 시 `alignment: paragraph`로 degrade. 웹 reader에서는 좌표 기반 hover를 만들지 않는다.
- 레이아웃 유지 모드(`paper.meta.layoutPath`): `layout.json`의 단위(`LayoutUnit`) 하나 = `Paragraph` 하나 (id 동일). 번역은 같은 파이프라인을 그대로 쓴다. 번역 PDF를 그릴 때 문장 좌표를 `layout-index.json`에 적고(원본 쪽은 PDFKit 선택 영역, 번역 쪽은 CoreText 줄), 앱의 클릭·hover는 이 색인만 본다. 좌표는 전부 PDFKit 페이지 공간(mediaBox, 원점 왼쪽 아래).
- "PDF 다시 읽기"(`AppStore.rereadPDF`)는 문단 번호를 믿지 않는다. 읽는 규칙이 바뀌면 번호가 밀리므로, `LayoutReread`가 `layout.json`의 글이 같은 문단끼리 번역과 복원한 수식을 옮긴다(수식을 복원한 문단은 `translation.json`의 글이 PDF와 다르다). 메모와 질문은 웹 페이지처럼 `reanchorNotes`가 원문으로 다시 찾는다. `PAPERLENS_REREAD=1`이면 켠 뒤 저절로 다시 읽는다.
- 번역 PDF의 번역되지 않은 블록(표·수식·참고문헌·그림 글자·저자)은 원본 그대로 남긴다. 덮개 아래에 원문 텍스트 레이어가 남아 있으므로 번역 PDF에서 PDFKit 텍스트 검색은 쓰지 않는다.
- 별행 수식은 글자가 아니라 자리로 알아본다(`LayoutExtractor.markEquations`): 오른쪽 끝에 번호가 있거나, 양옆이 비고 낱말이 거의 없는 줄. 첨자가 풀린 글자("WQxt")는 글자 크기로 가려 낱말로 세지 않는다. PDFKit의 줄 상자는 큰 기호나 루트가 있으면 글자보다 두세 배 높고, `characterBounds`의 순번은 `page.string`과 맞지 않아 글자 높이를 재는 데 쓸 수 없다. 그래서 문단과 수식의 경계는 그릴 때 쪽의 빈 띠로 정한다(`TranslatedPDFRenderer.apart`).
- 알고리즘 상자는 선으로 알아본다(`LayoutAlgorithms`): 제목 바로 위에 선이 있고 그 아래에 폭이 같은 선이 둘 더 있을 때만. "Algorithm 1 shows ..."로 시작하는 본문 줄에는 선이 없다. 제목은 설명 글처럼 번역하고 단계는 원본 그대로 둔다. 선은 쪽을 그린 그림(`PageInk`)에서 찾는다.
- 표도 선으로 알아본다(`LayoutTables`): "Table 1" 바로 위나 아래에 폭이 같은 선이 둘 이상 있을 때, 그 사이의 짧은 칸은 번역하지 않는다. 역할을 나누기 전에 표시해야 한다. 칸에 "References"가 있으면 그 뒤가 참고문헌이 된다.
- 작은 그림이나 표를 비켜 흐르는 문단은 줄 폭에 따라 블록 여럿으로 나누고 `LayoutBlock.flow`로 묶는다(`LayoutExtractor.flowing`). 단위는 하나다. 상자 하나로 두면 문단의 흰 바탕이 옆의 표를 덮는다. 폭이 들쭉날쭉한 목록이나 표의 이름표는 나누지 않는다.
- 인라인 수식은 `⟦m12⟧` 자리표시자 + `paper.inlineMath`. 번역 프롬프트는 자리표시자를 그대로 복사하게 한다.
- 단위를 묶은 뒤 `LayoutSentences`가 한 번 더 훑어, 단이나 쪽이 바뀌면서 반으로 잘린 문장을 잇는다. 그림 설명과 각주는 건너뛴다. 앞 글이 문장을 끝내지 않았고, 앞의 끝줄에 뒤의 첫 낱말이 들어갈 자리가 없었고, 뒤가 목록 항목의 시작이 아니어야 한다. 대문자로 시작하면 새 문단일 수 있어서, 앞이 "of the"처럼 끝날 수 없는 말로 끝나고 뒤 낱말이 그 논문에 소문자로 나온 적이 없을 때만 잇는다.
- 캐시 키는 문단 원문 sha256 + `TranslationPrompt.version(for:)`. 프롬프트를 바꾸면 version을 올린다. 한국어는 `v2-2`, 다른 언어는 `v2-2-ja`처럼 뒤에 언어가 붙는다. 한국어 지시문을 건드리면 이미 있는 번역이 모두 다시 번역되므로, 다른 언어의 규칙은 `other(...)`와 `Style`에만 쓴다.
- 앱 화면의 글은 코드에 영어로 쓴다: `L("Add paper")`, `L("Saved \(name)")`, 세는 말은 `L("\(n, "paragraph") left")`. 한국어는 `Language/Korean.swift`에 넣는다(값 자리는 `%1`, 세는 말은 `%1{paragraph}`). 페이지(reader, chat, viewer, webpage)의 글은 `T('...')`로 쓰고 `UILanguage.pageKeys`에도 넣는다. `LanguageTests`가 빠진 것, 남는 것, 코드에 남은 한글을 찾는다. macOS가 넣는 메뉴와 파일 고르기 창은 `AppSettings.applyLanguage()`가 적는 `AppleLanguages`를 따르며, 앱을 켤 때만 읽는다.
- 번역 언어는 논문마다 하나다(`Translation.targetLanguage`). 설정의 언어는 아직 번역한 문단이 없는 논문에만 쓰고, 이어서 번역과 실패한 문단 다시 번역은 그 논문의 언어를 쓴다(`AppStore.translationLanguage(of:)`). 다른 언어로 바꾸면 새 언어의 첫 결과가 왔을 때 예전 번역을 통째로 지운다. 하나도 오지 않으면 예전 번역이 남는다(`TargetLanguageTests`).
- 저장 형식의 `ko`는 "번역문"이라는 뜻이다. 다른 언어도 이 자리에 들어간다. 모델에게 받을 때만 한국어는 `ko`, 다른 언어는 `text`다. 문장을 이을 때는 `PaperDocument.joined`(일본어와 중국어는 사이를 띄우지 않는다).
- vault에 쓰는 이름(`번역.md`, `제목:`, `읽기상태:`)은 화면 언어와 상관없이 그대로다. 앱이 `제목:`으로 기존 노트를 찾는다.
- 일반 폴더(`PlainFolder`)에는 사본만 둔다. 어느 논문의 사본인지는 폴더의 확장 속성(`kr.sangjin.paperlens.paper`)에 적는다. 앱에서 논문을 지워도 사본은 지우지 않고, 폴더는 비었을 때만 지운다.
- 예전 버전에서 올라온 설정에는 `SettingsUpgrade`가 한국어 화면, 한국어 번역, vault(없으면 "앱 안에만")를 채운다. 새 항목의 기본값이 새 사용자와 기존 사용자에게 달라야 하면 여기에 넣는다.
- `translation.json` 하나가 정본. reader.js와 Swift가 같은 JSON을 읽는다. 필드를 추가할 때는 옵션으로, 둘 다 고친다.
- Claude CLI는 `--bare`를 쓰지 않는다 (keychain 인증을 건너뛰어 실패). 대신 `--system-prompt` + `--tools ""` + 빈 작업 디렉토리. 번역과 질문 모두 `--setting-sources project --strict-mcp-config`도 붙인다: 읽는 글이 밖에서 온 것이고, `--tools ""`는 기본 도구만 끄므로 사용자의 설정·훅·MCP 서버를 붙이지 않는다(`testClaudeCallsLeaveTheUsersSetupOut`).
- 앱은 App Sandbox 없음 (CLI 자식 프로세스 + `~/.claude`, `~/.codex` 인증 필요). App Store 배포 없음.
- 번역 호출은 전부 `CallQueue` 하나를 거친다(앱의 `AppStore.calls`, 모두 합쳐 `callLimit`개). 실패의 뜻은 `CallTrouble.error`가 정한다: 한도(`limitReached`)와 혼잡·연결 문제(`busy`)는 줄 전체가 기다렸다가 같은 호출을 다시 하므로 문단이 실패로 남지 않는다. 다른 이유는 한 번 더 해 보고 `errorDetail`에 적으며, 묶음 5개가 연달아 실패하면 그 논문을 멈추고 나머지는 번역 전으로 둔다.
- `CallTrouble`에는 CLI의 오류 문구만 넘긴다. Codex는 실패할 때 프롬프트(논문 글)까지 stderr에 찍으므로 마지막 `ERROR:` 줄만 읽는다.
- 막히는 파이프 입출력은 전용 스레드(`CLIRunner.onOwnThread`)에서 한다. GCD 스레드는 64개까지라 호출이 많으면 원문이 늦게 들어가고, Claude CLI는 3초 안에 글이 오지 않으면 바로 실패한다.
- 모델 이름과 reasoning 단계를 코드에 목록으로 적지 않는다. `ModelCatalog.read`가 CLI에 묻는다: Claude는 `initialize` 제어 요청(stream-json, 메시지를 보내지 않아 사용량 없음), Codex는 `codex debug models`(안 되면 `models_cache.json`), Antigravity는 `agy models`. 목록에 없는 이름도 고르면 그대로 보낸다. Claude 번역의 effort는 "기본값"(설정에는 `off`로 저장, `MAX_THINKING_TOKENS=0`)이 기본이고, 단계를 고르면 `--effort`로 보낸다. 5.6 모델은 생각하기를 끌 수 없어서 이 값이 듣지 않으니 화면에 "끔"이라고 쓰지 않는다. effort 단계도 모델마다 CLI가 알려 준 것만 보여 주고, 없는 모델(Haiku 4.5 등)에는 "이 모델에는 없습니다"라고 쓴다. Antigravity는 단계마다 모델 이름이 따로라서(`gemini-4-neon-high`) `ModelOption.family`·`level`로 묶어 보여 주고, 보낼 때는 그 이름을 그대로 쓴다. 질문의 모델·effort는 번역 모델과 따로다.
- 검색 칸은 SwiftUI `TextField`가 아니라 `LiveField`(NSTextField)다. SwiftUI와 `controlTextDidChange`는 조합 중인 한글을 알려 주지 않으므로 편집기의 `NSTextStorage` 알림을 듣는다. `textDidEndEditing`은 커서가 남아 있어도 온다(빈 칸의 안내 문구를 바꿀 때, `selectText`를 부를 때). 그래서 `currentEditor()`가 없을 때만 끝난 것으로 본다.
- 본문으로 가는 번호(`webJump`, `layoutJump`, `pdfJump`)는 `AppStore.nextJump()`에서만 받는다. 되풀이되면 화면이 새 이동을 무시한다. 논문을 바꾸면 셋 다 비운다.
- 그림 뷰어(`viewer.js`)는 pointer 이벤트가 아니라 mouse 이벤트를 쓴다. 오른쪽 클릭 메뉴가 버튼 뗌을 가져가면 WebKit이 다음 클릭의 pointerdown을 보내지 않는다. 확대는 손짓 중에만 CSS transform이고 끝나면 실제 크기로 다시 놓는다(SVG가 흐려지지 않게). 막대의 단추 자리는 오른쪽 끝에서 잰 폭으로 앱에 알린다. 왼쪽에서 재면 창 폭이 바뀌는 순간 창을 끄는 영역이 단추를 덮는다.
- 뷰어는 그림 파일만 안다. arXiv 논문과 구조 PDF는 논문 폴더의 파일을 바로 쓰고, 웹 페이지(`WebPictures`)와 레이아웃 PDF(`LayoutPictures`)는 `PictureSupply`가 필요할 때 만든다. 뷰어가 `need`로 달라고 하면 만들어 `Viewer.arrived`로 알린다. 파일은 `<서재>/viewer/<UUID>/`에 쓰고 앱을 켤 때마다 통째로 지운다. 논문 폴더에는 아무것도 쓰지 않는다.
- 웹 페이지의 그림은 페이지가 그 클릭에 반응하지 않을 때만 연다. 누른 뒤 90ms 동안 페이지가 바뀌었거나, 링크·단추이거나, 페이지가 정한 커서가 있으면 열지 않는다(사이트의 동작이 먼저다). 그런 그림은 오른쪽 클릭 메뉴의 "그림 크게 보기"로 연다. 그림 파일은 앱이 직접 받고(http(s)와 data:만), 페이지가 그린 그림은 `WKWebView.pdf`로 지금 모습을 그대로 뜬다(`PagePictureFiles`). 뜨는 동안 떠 있는 요소와 말풍선은 숨긴다(`pictureRect`, `pictureDone`).
- 레이아웃 PDF의 그림 자리 규칙(`LayoutFigures`)을 바꾸면 `paperlens-cli layout-figures <논문 폴더> -o <폴더>`로 오려 낸 그림을 모두 눈으로 본다. 본문 줄, 머리글, 옆 단 글자가 섞이기 쉽다.
- 본문과 그림·표 속 글은 `LayoutExtractor.isRunningText`가 가른다. 그림 속 글이 되면 번역되지 않고 영어로 남으므로, 규칙을 바꾸면 `layout.json`에서 `role`이 `figure`인데 본문 크기에 낱말이 여덟 개가 넘는 블록을 모두 읽어 본다. PDFKit은 PDF에 박힌 글꼴의 이름을 대개 모른다(Helvetica라고 한다). 코드는 이름이 아니라 "폭 ÷ 글자 수"가 줄마다 같은지로 가린다(`PageLayout.code`).
- SVG 그림의 복사·PNG·PDF는 화면 밖 웹 페이지로 그린다(`FigureRender`). AppKit으로 SVG를 읽으면 TikZ 그림의 글자가 사라진다.
- 책갈피는 문단 id로 `notes.json`에 남고(`PaperNotes.bookmark`), 화면마다 따로 그린다. 읽기 화면은 줄 사이에 끼운 요소, 웹 페이지는 `<body>` 밖에 얹은 층(사이트의 글을 건드리지 않게), 레이아웃 PDF는 `.stamp` 주석이다(`.highlight`는 `draw`를 부르지 않는다). 웹에서 자리를 내는 여백(`data-pl-room`)은 실제로 늘어난 높이를 재어 뺀다. 사이트마다 원래 여백이 달라 정해 둔 값을 빼면 선이 글과 겹친다.
- SwiftUI는 메뉴를 열 때만 항목의 켜짐·꺼짐을 고친다. 그래서 ⌘ 키를 누를 때마다 `keepShortcutsCurrent()`(PaperLensApp)가 메뉴를 먼저 새로 고친다. 이것을 빼면 앱을 켠 뒤 메뉴를 한 번 열기 전까지 ⌘F 같은 단축키가 듣지 않는다.
- 메모와 질문은 고른 글자만 칠한다. 문장 전체를 칠하지 않는다. `NotePiece`(문단 id, 고른 쪽 `ko`/`src`, 글자, 바로 앞 24자)를 `notes.json`에 적고, 화면마다 공백과 붙임표를 뺀 글자로 다시 찾는다. 찾는 규칙은 `marks.js`의 `find`와 `NotePiece.find`가 같아야 한다(`PaperNotesTests`가 둘을 견준다). 고르지 않은 언어 쪽 문장은 칠하지 않고, 고른 글자가 화면에 없을 때만(번역만 보기, 다시 번역된 뒤) 그 문장에 점선을 긋는다. 0.0.5까지의 메모는 `pieces`가 없으므로 `quote`를 양쪽에서 찾는다.
- 번역 PDF에서 고른 글자는 PDFKit에 묻지 않는다(덮개 아래 원문이 섞여 나온다). 그릴 때 적어 둔 `Target.lines`(줄의 글자와 x 좌표)로 읽는다. 이 색인이 없는 번역 PDF는 논문을 열 때 다시 그린다(`TranslatedPDFRenderer.version`).
- 번역 PDF의 수식은 웹 화면 없이 그린다(`FormulaSetter`). 앱에 든 KaTeX를 `JSContext`에서 돌려 상자 나무(`katex.__renderToHTMLTree`)를 받고, `katex.min.css`가 하는 셈을 그대로 해서 KaTeX 글꼴로 그린다. KaTeX를 올리면 `FormulaSetterTests`에 적힌 폭(웹 페이지에서 잰 값)이 그대로인지 본다. KaTeX가 모르는 명령은 전처럼 글자로 쓴다(`LaTeXPlainText`). 줄 안에서 수식 조각은 글자 하나(U+FFFC)이고, 고르거나 메모할 때 쓰는 글자는 `Formula.letters`다.
- 복원할 문단을 글자만 보고 고르지 않는다. PDF의 글에는 첨자가 보통 글자로 들어 있어서("st") 낱말처럼 보인다. 앞 글자에 붙은 더 작은 글자가 있는 문단을 PDF를 넣을 때 `meta.hiddenMath`에 적어 둔다(`LayoutIndices`). 각주 번호와 "1st", 작은 대문자는 뺀다.
- 질문은 처음 고른 곳(`Conversation.anchor`)과, 이어서 물을 때 붙인 곳(`ChatMessage.quotes`)을 가진다. 붙인 곳의 표시 이름은 `ask:<대화>/<메시지>/<번호>`(`Conversation.quoteID`)라서, 칠한 글자를 누르면 그 질문까지 내려간다. "이어서 질문"은 패널에 대화가 보일 때만 나오고(`AppStore.followUp`), 바뀔 때마다 읽기 화면과 웹 페이지에 알려 준다. 이어지는 세션에는 질문 글만 보내므로 붙인 곳은 `AskPrompt.next`가 함께 적는다.

- 페이지 스크립트는 문법이 하나만 틀려도(같은 이름을 두 번 선언하는 것 포함) 통째로 돌지 않고, 앱은 오류를 알리지 않은 채 웹 페이지가 영어로 남는다. `WebPageTests.testPageScriptsParse`가 잡는다.

- 형광펜과 연필 밑줄은 세 곳에서 그린다. 읽기 화면은 `.pl-text` 안에 글자 뒤로 까는 SVG(`bands`, 줄이 바뀌면 `ResizeObserver`가 다시 그린다), 웹 페이지는 글자의 배경색(사이트의 배경에 가려져서 뒤에 깔 수 없다), PDF는 주석(`WordMark` + `MarkBand`)이다. 겹치면 메모가 위쪽 절반, 질문이 아래쪽 절반이다. 여는 순서(`next`와 `PaperNotes.Mark.next`)는 테스트가 견준다.
- 연필 밑줄은 시스템의 선택 색을 투명하게 하고 그 대신 긋는다(`pencil`, `SelectionPencil`). `<html>`에 `pl-native`가 있으면 원래 색으로 돌아간다. 찾기는 선택을 빌려 쓰므로 `Finder`가 먼저 `searching()`을 부른다. 번역 PDF에는 원문 글자가 숨어 있어 PDFKit이 고른 줄을 그대로 쓰면 밑줄이 겹친다. 끌기의 두 끝점으로 `LayoutRenderIndex`에서 다시 찾는다.
- PDF 주석은 페이지와 곱하기로 섞이지 않는다. 불투명하게 칠하면 글자가 가려지므로 `WordMark.Look.coat`가 흰 종이에서 같은 색이 나오는 가장 옅은 칠을 구한다.
- 색은 넷이다: 마우스가 가리킨 문장은 파랑, 메모는 살구색(노란 형광은 눈이 아프고 모래색은 탁하다고 해서 사용자가 골랐다), 질문은 연보라, 책갈피는 빨강. 끌어서 고르는 글은 칠하지 않고 청회색 연필 밑줄을 긋는다. 파란색은 짝을 보여 주는 것이라 두 언어가 다 보일 때만 칠한다(대조, 원문을 펼친 문단). 번역만 볼 때는 칠하지 않는다. `reader.css`, `webpage.js`, `Theme.swift`, `WordMark.swift`를 같이 바꾼다.
- 대조 화면은 창 높이만큼 긴 두 쪽과 가운데 고정된 그림자(`.pl-sheet`)다. 수식, 그림, 코드, 표는 양쪽에 다 놓는다(`.pl-pair`). 폭이 모자란 수식은 70%까지 줄이고, 그래도 넘치면 두 쪽에 걸쳐 놓는다(`fitPairs`, `.pl-wide`).
- 창이나 패널 폭이 바뀌면 줄이 다시 나뉜다. `reader.js`와 `webpage.js`의 `keepPlace`가 읽던 문장이나 방금 누른 글자를 같은 높이에 둔다.
- 대조 화면은 두 쪽이 같이 스크롤되고 막대는 오른쪽 하나다. PDF는 `LayoutPDFView`의 "Scrolling together"가 맞춘다: 사람이 굴린 쪽(`didLiveScroll`)이 앞장서고, 문서를 새로 읽거나 크기가 바뀌어 생긴 움직임은 스크롤로 치지 않는다. PDFView가 알리는 크기는 소수점 아래 끝자리가 매번 달라서 같은지는 오차를 두고 본다. 고치면 `PAPERLENS_UI_SCROLL=1`과 `PAPERLENS_UI_BOOKMARK=1`을 PDF 논문으로 돌린다.
- 자동 업데이트(`UpdateChecker`)는 새 앱을 받아 두고 앱이 꺼질 때만 바꾼다. 시험은 `PAPERLENS_UI_QUIT`과 앱 사본으로 하고, 쓰는 앱에 대고 하지 않는다.
- GUI 앱은 셸 PATH를 못 받는다. CLI 경로는 `CLILocator`로 탐지한다.

- 요약 영상의 대본은 데이터다. 모델이 쓴 글을 코드로 실행하지 않는다(글은 웹에서 온 것이라 지시문이 섞일 수 있다). 새 장면 종류는 `Storyboard.Kind`, `film.js`의 `kinds`, `StoryboardPrompt.system`을 같이 고친다. 지시문의 예시는 시험에 쓰는 논문과 무관한 소재로 둔다(모델이 예시를 베낀다).
- 요약 영상은 한국어 전용이라 번역 언어가 한국어일 때만 보인다(`showsFilm`). 영상 속 글과 모델에게 보내는 말은 `StoryboardPrompt`, `Storyboard`, `FilmKorean`, `film.js`에만 한국어로 두고, 화면 글은 다른 곳처럼 `L()`로 쓴다.
- 목소리를 늘리려면 `NarrationVoice.all`에 넣기 전에 `paperlens-cli speak`로 대본 20여 줄과 짧은 줄을 읽혀 받아쓰기로 채점한다. revision을 고정하고, pickle을 읽는 로더(`chatterbox_turbo`, `voxcpm` 등)를 쓰는 모델은 넣지 않는다.
- 웹 글의 요약 영상에 쓰는 그림은 읽던 화면이 아니라 화면 밖에 따로 연 페이지에서 모은다(`PagePictureFiles.take`). 뷰어와 달리 링크가 걸린 그림과 `<figure>` 밖의 큰 도표도 넣는다(`webpage.js`의 `pictures(true)`). 그림 속 글자(`wordsIn`)는 에이전트에게 그림과 함께 주고, 거기 있는 숫자는 글에 있는 숫자로 친다. 규칙을 바꾸면 `paperlens-cli web-figures <논문 폴더> -o <폴더>`로 여러 사이트의 그림을 눈으로 본다.
- `film.js`는 CSS 애니메이션과 타이머를 쓰지 않는다. `Film.seek(t)`가 `t`만으로 화면을 정해야 프레임을 나눠 그릴 수 있다. 바뀐 것이 없으면 `false`를 돌려주고 그 프레임은 찍지 않는다.
- `AVAssetWriter`에는 소리와 화면을 따로 넣는다(`FilmWriter`). 한 줄로 번갈아 넣으면, 움직임이 없는 동안 서로를 기다리다 멈춘다.

## 작업 규칙

- 문서는 한국어 기본(README.md는 영어, 한국어판은 README.ko.md. 기능이 바뀌면 둘 다 고친다). 앱 화면의 글과 코드 주석은 영어.
- 새 의존성은 구현 계획 문서에 적고 나서 추가 (현재 SwiftSoup 하나).
- 코드 변경 후 `swift build` + `swift test`. 파이프라인 변경은 `paperlens-cli`로 실제 논문에 돌려 확인.
- 웹 페이지 모드(`paper.source == .web`, `paper.meta.webIndexPath`): 페이지 스크립트 `Reader/webpage.js`가 번역 단위(인라인 요소만 가진 블록, 블록 사이의 인라인 run)를 찾고, 인라인 요소를 `⟦mN⟧`으로 바꾼 원문(`key`)을 만든다. 통째로 두는 요소(수식·code·sup·img·br)는 토큰 1개, 글자를 가진 서식 요소(a·strong·span)는 여는 토큰과 닫는 토큰 한 쌍이다. 번호는 단위 안에서만 센다. `web.json`(`WebPageIndex`)이 `key` ↔ 문단 id를 적고, 적용할 때는 페이지에서 같은 `key`를 가진 단위를 찾아 원래 인라인 요소를 재사용해 다시 채운다 (id가 아니라 원문 글자로 맞추므로 새로고침·재렌더에도 다시 붙는다). `white-space: pre` 글자, 참고문헌 절, 라틴 문자가 아닌 글, 숫자·기호뿐인 칸은 건너뛴다. 프롬프트는 그대로다 (`⟦mN⟧` 규칙 재사용, 검증기가 토큰 집합을 확인).
- 웹 페이지에서 줄에 속하지 않는 글은 그 문단의 `key`에 넣지 않는다. 각주(`isNote`: `d-footnote`처럼 글을 닫힌 상자에 둔 요소)는 토큰 1개이고, 안의 글은 따로 한 단위다. 글이 있는데 숨은 요소(`isShut`: `hidden`, 말풍선, 화면 낭독용)는 토큰 없이 제자리에 남는다. 문장이면 따로 번역하고, 라벨이면 그대로 둔다(페이지의 스크립트가 그림을 그릴 때 읽는다). 줄 안에 놓인 상자(`isBox`: 한 줄로 놓인 `li`, 나란한 `div`, 블록을 품은 링크)에서는 줄이 끊긴다. 토큰을 빼는 서식은 낱말을 쪼개는 것뿐이다(`lighten`). 이 규칙을 바꾸면 `key`가 달라져 이미 번역한 글이 영어로 돌아가므로, 옛 방식으로 읽은 `key`도 `known`이 찾게 한다. 원문을 번역 자리에 그대로 다시 넣었을 때 글·그림·링크·단추가 하나도 달라지지 않아야 한다(`WebPageTests.testNothingOnThePageIsLost`).
- 웹 나란히 대조: 원문 쪽 페이지에도 같은 스크립트로 "원문 문장"을 채워 넣는다(`sourcesJSON`). 두 페이지는 `data-pl-id`(문단 id)와 `sids`(원문 문장 번호)로 문장을 맞추고, 스크립트가 `webkit.messageHandlers.paperlens`로 보낸 메시지를 `WebPaneLink`가 반대쪽 `receive()`로 넘긴다. 점검은 `web-pair <dir>`, 앱 안 경로는 `PAPERLENS_ROOT` + `PAPERLENS_MODE=compare` + `PAPERLENS_PROBE=1`로 띄워 stderr의 probe 줄을 본다. 앱을 시험할 때는 반드시 `PAPERLENS_ROOT`로 임시 라이브러리를 쓴다. 설정을 바꾸는 시험은 `PAPERLENS_DEFAULTS_SUITE=<이름>`으로 실제 설정과 분리한다. 처음 설정 창은 `PAPERLENS_SETUP_PROBE=folder|obsidian|app`으로 띄운 뒤 자동으로 "시작"을 누르고 stderr의 PLSETUP 줄로 확인한다.
- 웹 페이지 모드를 고치면 `web-import <url> --list`로 단위 목록을, `web-shot <dir> --check --y Y1,Y2`로 번역을 입힌 화면(PNG)·원문 복원(DOM 비교)·hover를 확인한다. 페이지가 스스로 바꾸는 영역(애니메이션 캔버스 등)은 비교에서 다르게 나오는 것이 정상이다.
- 레이아웃 추출을 바꾸면 `layout-debug <dir> --page N -o page.png`로 블록 상자(역할별 색)를, `render-pdf --debug` + `pdf-png`로 번역 PDF 페이지를 눈으로 확인한다. 추출 규칙은 2단 ACL 리뷰 원고(여백 줄번호)·ICML 2단·NeurIPS 1단·ICLR(작은 대문자 제목, 쪽 머리글)·TMLR·ACM·Physical Review·DeepSeek와 DeepMind 양식(`Figure 1 |`)에서 확인했다.
- 검색을 고치면 `paperlens-cli search <라이브러리> "낱말"`로 결과와 시간을 보고, `PAPERLENS_UI_SEARCH=1`(+ `PAPERLENS_UI_PROBE=<폴더>`, 라이브러리 사본은 `PAPERLENS_ROOT`, 설정은 `PAPERLENS_DEFAULTS_SUITE`)로 앱을 띄워 `search.txt`와 그림을 본다. 한글 조합, 화살표, 탭, 문장 위치를 차례로 해 본다.
- 그림 뷰어를 고치면 `PAPERLENS_UI_FIGURES=1`(+ `PAPERLENS_UI_PROBE=<폴더>`, `PAPERLENS_UI_PICK=<논문 id>`, `PAPERLENS_UI_THEME`, `PAPERLENS_UI_DRAWINGS=<개수>`)로 띄워 `figures.txt`와 그림을 본다. 실행 파일을 바로 띄우면 앞으로 나오지 못해 클릭과 키가 사라지므로, 다른 bundle id의 .app으로 감싸 `open -n -W --env ...`로 연다(리소스 bundle도 Contents/Resources에 복사). 도는 동안 다른 앱을 누르면 클릭이 사라진다. `open -g`와 `PAPERLENS_UI_QUIET=1`로 열면 앞으로 나오지 않고 이벤트를 뷰에 바로 보내므로 사람이 쓰는 중에도 시험할 수 있다. 웹 페이지와 레이아웃 PDF는 `PAPERLENS_UI_PICTURE=<몇 번째>`, `PAPERLENS_UI_SIDE=<0|1>`, `PAPERLENS_UI_MODE`로 누를 그림을 고른다.
- 요약 영상을 고치면 `paperlens-cli film <논문 폴더> --storyboard <json> --stills <폴더>`로 자막마다 화면 한 장을 보고(음성 없이 몇 초), `--voices <폴더>`로 그리기만 다시 한다. 앱 안의 흐름은 `PAPERLENS_UI_FILM=<대본을 답하는 가짜 claude>`(+ `PAPERLENS_UI_PROBE=<폴더>`, `PAPERLENS_UI_PICK=<논문 id>`)로 띄워 `film.txt`와 그림을 본다.
- 책갈피를 고치면 `PAPERLENS_UI_BOOKMARK=1`(+ `PAPERLENS_UI_PROBE=<폴더>`, `PAPERLENS_UI_PICK=<논문 id>`)로 띄워 `bookmark.txt`와 그림을 본다. arXiv 논문, 두 단 PDF, 웹 페이지를 모두 본다. 가려진 창에서는 `requestAnimationFrame`, 부드러운 스크롤, `ResizeObserver`가 멈추므로 화면 사진을 한 장 먼저 찍어 그리게 한다.
- 질문의 답은 모델에게 맡긴다. `AskPrompt.system`에 길이나 형식 제한을 넣지 않는다(사용자가 연구에 쓰므로 모델의 답을 그대로 받기로 정했다). 남기는 것은 "아는 것과 추측을 구분", "용어를 풀어 쓰고 지어낸 말로 줄이지 않기", 글 속 지시를 따르지 않기뿐이다.
- Codex는 `--ignore-user-config`를 줘도 `~/.codex/AGENTS.md`를 읽는다. 질문용 폴더의 `AGENTS.md`(`AskPrompt.codexFolderRules`)와 `model_instructions_file`을 빼면 막연한 질문에 답 대신 인터뷰를 시작한다.
- 답을 그리는 `chat.js`를 고치면 답 속의 글은 믿지 않는다: HTML은 글자로, 그림은 막고, 링크는 http(s)와 mailto만. 앱이 보내는 대화는 열쇠 순서를 고정한 JSON이어야 한다(바뀐 말만 다시 그리므로, 순서가 흔들리면 고른 글이 풀린다).
- 페이지나 논문에서 나온 주소는 `OutsideLink.opens`가 받아들인 것(http, https, mailto)만 `NSWorkspace`에 넘긴다. 웹 페이지 모드의 페이지는 남의 스크립트를 그대로 돌리고, 스크립트는 누르지 않고도 링크를 누르거나 창을 열 수 있다. 밖에서 온 페이지를 띄우는 웹 뷰의 대리자는 이동(`decidePolicyFor navigationAction`)을 직접 판단한다: 판단하는 메서드가 없으면 WebKit이 띄울 수 없는 주소(다른 앱의 스킴)를 시스템에 넘긴다. 화면 밖에서 읽는 `WebPageSession`은 `OutsideLink.loads`가 아닌 것을 모두 거절한다. 내려받는 파일의 이름은 `OutsideLink.fileName`으로 정한다.
- 회사 로고(`Logos/`)는 배포된 원본을 쓰고 모양과 색을 바꾸지 않는다. 받은 곳을 `Logos/README.md`에 적는다.
- 질문의 모델·effort 카드를 고치면 `PAPERLENS_UI_ASKCHOICE=<가짜 claude>`(+ `PAPERLENS_UI_PROBE`)로 띄워 `ask.txt`(목록, 고른 결과)와 그림을 본다. 가짜 claude는 받은 인자를 적어 두게 만든다. 답 화면을 고치면 `PAPERLENS_UI_CHAT=<긴 답을 조금씩 보내는 가짜 claude>`로 띄워 `chat.txt`와 그림을 본다.
- 메모·질문의 색을 고치면 `PAPERLENS_UI_MARKS=1`(+ `PAPERLENS_UI_PROBE=<폴더>`, `PAPERLENS_UI_PICK=<논문 id>`, `PAPERLENS_UI_THEME`, `PAPERLENS_UI_FONT`, 한 가지만 하려면 `PAPERLENS_UI_DO=right|click|overlap`)로 띄워 `marks.txt`와 그림을 본다. 글을 끌어 고르고, 메모를 만들고, 다시 열고, 색칠된 글자를 누르는 것까지 한다. arXiv 논문, 레이아웃 PDF, 웹 페이지를 모두 본다. 실행 파일을 바로 띄워도 되고 창은 뒤에 남는다.
- 시험용 설정(`PAPERLENS_DEFAULTS_SUITE`)이 비어 있으면 `vaultPath` 기본값은 Obsidian이 마지막으로 연 진짜 vault이고 `filesFolder`는 진짜 `~/Documents/PaperLens`다. 앱을 시험할 때는 `paperlens.settings`에 임시 `vaultPath`와 `filesFolder`를 먼저 넣는다.
- 설정 화면을 고치면 `PAPERLENS_UI_SETTINGS=1`(+ `PAPERLENS_UI_PROBE=<폴더>`, `PAPERLENS_UI_THEME`, `PAPERLENS_UI_WIDTH`)로 띄워 영어와 한국어 그림, 메뉴 글(`settings.txt`)을 본다. 폴더 저장과 다시 번역 창은 `PAPERLENS_UI_FILES=<가짜 claude>`로 띄워 `files.txt`를 본다. 다른 창에 완전히 가려진 창의 웹 뷰는 비어 찍힌다.
- 번역 언어나 지시문을 고치면 `paperlens-cli translate <논문 사본> --lang ja --model claude-opus-5-6 --limit 20`처럼 실제로 돌려 문장 부호와 용어를 읽어 보고, PDF 논문은 `render-pdf`로 글꼴과 줄바꿈까지 본다.
- 사용자 vault는 테스트에 쓰지 않는다. `export-vault`는 임시 vault 디렉토리에 먼저.
- 의미 있는 변경은 `PROJECT_UPDATES.md` 맨 위에 날짜별로 기록.
