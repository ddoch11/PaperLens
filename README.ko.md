<p align="right"><a href="README.md">English</a> · 한국어</p>

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/head-ko-dark.svg"><img src="docs/readme/head-ko-light.svg" width="100%" alt="PaperLens. You Are Already Using It: A README That Translates Itself. 영어 문단을 누르면 번역이 열립니다."></picture></p>

<details open>
<summary><b>Abstract.</b> PaperLens turns English papers and web articles into your language on your Mac and leaves the equations, figures and tables in place. This page is its demo. It is written in English, and every paragraph opens into Korean when you click it.</summary>

> **초록.** PaperLens는 맥에서 영어 논문과 웹 글을 한국어 등 7개 언어로 바꾸고, 수식과 그림, 표는 있던 자리에 둡니다. 이 페이지가 곧 시연입니다. 영어로 쓰여 있고, 문단을 누르면 한국어가 열립니다.

</details>

<p align="center"><br><a href="https://github.com/ddoch11/PaperLens/releases/latest/download/PaperLens.dmg"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/btn-ko-dark.svg"><img src="docs/readme/btn-ko-light.svg" width="270" alt="PaperLens.dmg 받기"></picture></a></p>

## 1&ensp;Introduction

<details>
<summary>Reading a paper in a second language usually means two windows, one for the paper and one for the translator. PaperLens keeps both in one page. You read the Korean, and the English sentence behind it is always one glance away.</summary>

> 외국어 논문을 읽을 때는 보통 논문 창과 번역기 창을 따로 띄웁니다. PaperLens는 둘을 한 화면에 둡니다. 한국어로 읽다가, 그 문장의 영어 원문을 언제든 바로 볼 수 있습니다.

</details>

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/fig-ko-dark.svg"><img src="docs/readme/fig-ko-light.svg" width="100%" alt="대조 화면. 번역 뒤에서 원문이 옆으로 열려 나오고, 가리킨 문장의 짝이 함께 밝아진다."></picture></p>

<details>
<summary><b>Figure 1.</b> The original slides out from behind the translation. Point at a sentence and its pair lights up. Equations stand on both sides.</summary>

> **그림 1.** 번역 뒤에 있던 원문이 옆으로 열려 나옵니다. 문장을 가리키면 짝이 되는 문장이 함께 밝아집니다. 수식은 양쪽에 똑같이 놓입니다.

</details>

<details>
<summary>Three kinds of input are read. arXiv papers keep their structure, PDFs keep their layout, and web pages keep their links and motion (Section 4).</summary>

> 세 가지를 읽습니다. 자세한 내용은 4절에 있습니다.
>
> - **arXiv 논문**: 절, 수식, 그림, 표의 구조를 그대로 가져옵니다.
> - **PDF 파일**: 원본 배치 위에 한국어를 채운 번역 PDF를 만듭니다.
> - **웹 페이지**: 페이지를 그대로 띄우고 글자만 한국어로 바꿉니다.

</details>

<details>
<summary>The translating is done by the <code>claude</code> or <code>codex</code> command on your own Mac, under your own subscription. No API key is involved.</summary>

> 번역은 내 맥에 설치된 `claude` 또는 `codex` 명령이 하고, 각자의 구독 로그인을 씁니다. API 키는 필요 없습니다.

</details>

## 2&ensp;Installation

<details>
<summary><b>Requirements.</b> A Mac with Apple Silicon, macOS 15 or later, and either Claude Code or the Codex CLI.</summary>

> **필요한 것.**
>
> - macOS 15 이상, Apple Silicon Mac
> - 번역 엔진 하나: Claude Code(`claude`) 또는 Codex CLI(`codex`). 없으면 논문을 가져올 수는 있지만 번역이 되지 않습니다. 질문에는 Antigravity CLI(`agy`, Gemini)도 쓸 수 있습니다.
> - 로그인은 앱 안에서 합니다. 처음 설정 창이나 설정(<kbd>⌘,</kbd>)에서 쓸 AI의 카드에 있는 "로그인"을 누르면 브라우저에 로그인 페이지가 열립니다. 비밀번호는 앱에 저장되지 않습니다.

</details>

<details>
<summary><b>From the DMG.</b> Open it and drag PaperLens to Applications. If macOS blocks the first launch, choose Open Anyway in System Settings, under Privacy &amp; Security.</summary>

> **DMG로 설치.**
>
> 1. [PaperLens.dmg](https://github.com/ddoch11/PaperLens/releases/latest/download/PaperLens.dmg)를 받습니다. GitHub 계정은 필요 없습니다.
> 2. DMG를 열고 PaperLens를 Applications 폴더로 끌어 넣습니다.
> 3. Apple 서명이 없는 앱이라 처음 열 때 macOS가 한 번 막습니다. 시스템 설정의 "개인정보 보호 및 보안" 맨 아래에서 "그래도 열기"를 누르거나, 터미널에서 `xattr -dr com.apple.quarantine /Applications/PaperLens.app`을 한 번 실행합니다.

</details>

<details>
<summary><b>From source.</b> Clone the repository and run one script. An app you build yourself is not blocked.</summary>

> **소스에서 빌드.** Xcode 또는 Command Line Tools(`xcode-select --install`)가 필요합니다. 직접 빌드한 앱은 macOS가 막지 않습니다.
>
> ```bash
> git clone https://github.com/ddoch11/PaperLens.git
> cd PaperLens
> scripts/build_app.sh --install      # /Applications/PaperLens.app 설치
> ```
>
> `scripts/make_dmg.sh`는 배포용 DMG를 `build/`에 만듭니다.

</details>

<details>
<summary><b>First launch.</b> One window asks for your language, the AI that translates and a place for the files. Then press <kbd>⌘N</kbd> and paste a link.</summary>

> **처음 실행.** "PaperLens 시작하기" 창이 뜹니다. 모두 나중에 설정(<kbd>⌘,</kbd>)에서 바꿀 수 있습니다.
>
> 1. 앱 언어(영어, 한국어)와 번역 언어를 고릅니다.
> 2. 번역에 쓸 AI(Claude 또는 Codex)를 고릅니다. 설치와 로그인 여부가 카드에 바로 표시됩니다.
> 3. 논문 파일을 둘 곳을 고릅니다(6절).
> 4. <kbd>⌘N</kbd>을 누르고 arXiv 링크나 번호, 웹 페이지 링크, PDF 링크나 파일을 넣습니다.
>
> 이 창은 PaperLens 메뉴의 "처음 설정 다시 열기..."로 다시 열 수 있습니다.

</details>

<details>
<summary><b>Updates.</b> The app tells you when a new version is out and replaces itself.</summary>

> **업데이트.** 새 버전이 있으면 앱을 열 때 알림이 뜹니다. "지금 업데이트"를 누르면 앱이 새 버전을 받아 스스로 바뀐 뒤 다시 열리고, 라이브러리와 번역은 그대로 남습니다. PaperLens 메뉴의 "업데이트 확인..."으로 직접 확인할 수도 있습니다.
>
> 묻지 않고 바꾸려면 설정 왼쪽 아래의 "자동 업데이트"를 켭니다. 새 버전을 미리 받아 두었다가 PaperLens를 끌 때 설치합니다. 지금 버전은 그 메뉴 항목 옆과 설정 화면 왼쪽 아래에 나옵니다.
>
> - 2.0.x를 쓰고 있다면 DMG를 한 번 직접 받아야 합니다. 2026년 12월 26일에 번호를 0.0.5부터 새로 매겨서, 2.0.x 앱은 새 버전을 알아채지 못합니다.
> - 새 버전을 내는 쪽은 `scripts/release.sh <버전> "<바뀐 점>"` 한 줄입니다.

</details>

<details>
<summary><b>Languages.</b> English is translated into Korean, Japanese, Chinese, Spanish, French or German. All but Korean are in beta.</summary>

> **언어.** 영어로 쓴 글을 한국어, 일본어, 중국어 간체, 중국어 번체, 스페인어, 프랑스어, 독일어로 번역합니다. 한국어 말고는 시험 중(Beta)입니다.
>
> - 설정(<kbd>⌘,</kbd>) 맨 위의 "번역 언어"에서 바꿉니다. 그 뒤에 번역을 시작하는 논문부터 적용되고, 이미 번역한 논문은 그대로입니다.
> - 번역한 논문을 다른 언어로 바꾸려면 "논문" 메뉴의 "다시 번역..."에서 언어를 고릅니다. 지금 번역을 덮어쓰고 사용량이 다시 듭니다.
> - 질문의 답도 그 논문의 번역 언어로 나옵니다.
> - 앱 화면의 언어는 영어와 한국어입니다. 설정의 "앱 언어"에서 바꿉니다. "숨기기"나 "복사"처럼 macOS가 넣는 메뉴는 앱을 다시 켜면 따라 바뀝니다.

</details>

## 3&ensp;Reading

<p><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/line-ko-dark.svg"><img src="docs/readme/line-ko-light.svg" width="100%" alt="여기까지 읽음"></picture></p>

<details>
<summary><b>Bookmark.</b> The red line above is one. Click between two paragraphs and it lands there, and the paper opens at that line next time.</summary>

> **책갈피.** 바로 위의 빨간 선이 책갈피입니다. 문단과 문단 사이에 마우스를 올리면 점선이 보이고, 누르면 "여기까지 읽음" 선이 그어집니다. 읽은 글은 조금 흐려지고, 논문을 다시 열면 그 자리에서 시작합니다. 논문마다 하나이고, 다른 곳을 누르면 옮겨 오며, 선을 누르면 지워집니다.
>
> - <kbd>⌘D</kbd>: 지금 보는 곳에 긋거나 지웁니다. PDF에서는 마우스가 놓인 문단에 긋습니다.
> - <kbd>⇧⌘D</kbd>: 선이 있는 곳으로 갑니다.
> - 왼쪽 목록에는 어디까지 읽었는지가 "49% · 절 이름"과 막대로 나옵니다.
> - PDF는 문단 사이가 좁아 글자가 옆 여백에 나옵니다.

</details>

<details>
<summary><b>Side by side.</b> <kbd>⇧⌘O</kbd> opens the original next to the translation. Both scroll together.</summary>

> **대조.** 위쪽 보기 전환이나 <kbd>⇧⌘O</kbd>로 번역 화면과 대조 화면을 오갑니다. 번역이 왼쪽, 원문이 오른쪽이고 같이 스크롤됩니다.
>
> - arXiv 논문은 <kbd>⇧⌘P</kbd>로 원본 PDF 패널을 엽니다. 문단을 누르면 PDF의 그 자리로 이동합니다.
> - PDF 파일은 <kbd>⇧⌘L</kbd>로 번역 PDF와 원본 PDF를 나란히 봅니다.
> - 본문 글꼴(명조, 고딕)과 글자 크기, 어두운 화면은 위 막대의 "가가" 단추나 설정의 "화면"에서 바꿉니다.

</details>

<details>
<summary><b>Memos and questions.</b> Drag over any words, in either language, and write a memo or ask about them. Only the words you picked are coloured.</summary>

> **메모와 질문.** 번역이든 원문이든 글을 끌어서 고르면 "메모"와 "질문"이 나옵니다. 끌어서 고른 글에는 연필 밑줄이 그어지고, 메모는 살구색, 질문은 연보라색 형광펜으로 고른 글자에만 칠해집니다. 색이 든 글자를 누르면 그 메모가 열리고(같은 글자에 여럿이면 누를 때마다 다음 것), 오른쪽 패널에서 메모를 누르면 본문의 그 자리로 갑니다. 질문은 Claude, Codex, Gemini 가운데 하나에게 하고, 질문 칸 아래에서 모델과 effort(얼마나 오래 생각할지)를 고릅니다. 답의 길이와 형식은 모델이 정하고, 표와 수식도 그대로 그려집니다. 목록에는 로그인한 계정으로 쓸 수 있다고 각 CLI가 알려 준 모델이 나옵니다.

</details>

<details>
<summary><b>Figures.</b> Click a figure and it fills the window, with its translated caption below.</summary>

> **그림 크게 보기.** 그림을 누르면 창이 어두워지면서 크게 뜹니다. 아래에 번역된 설명이 나오고 "원문 보기"로 영어 설명도 봅니다.
>
> - 확대와 축소: 트랙패드에서 두 손가락 벌리기, 두 번 누르기, <kbd>⌘+</kbd>, <kbd>⌘-</kbd>. <kbd>⌘0</kbd>은 화면에 맞춤. 확대한 그림은 끌어서 옮깁니다.
> - 앞뒤 그림: 왼쪽, 오른쪽 화살표 키 또는 두 손가락으로 옆으로 쓸기.
> - 복사는 <kbd>⌘C</kbd>, 저장은 <kbd>⌘S</kbd>. 선으로 그린 그림은 PNG나 PDF로, arXiv 논문은 SVG로도 저장합니다. 오른쪽 클릭 메뉴에서 설명만 복사할 수도 있습니다.
> - "따로 띄우기"는 그림만 작은 창으로 띄워 글과 나란히 봅니다. 여러 개 띄울 수 있습니다.
> - 닫기: esc, <kbd>⌘W</kbd>, 또는 그림 바깥 누르기.
> - PDF에서는 번역본과 원본 어느 쪽의 그림을 눌러도 됩니다. "Figure N" 설명이 붙은 그림만 찾습니다.
> - 웹 페이지에서 누르면 스스로 반응하는 그림(누르면 바뀌는 도표 등)은 원래 동작을 그대로 둡니다. 그런 그림은 오른쪽 클릭하고 "그림 크게 보기"를 고릅니다.

</details>

<details>
<summary><b>Search.</b> <kbd>⇧⌘F</kbd> looks through every paper, your memos and your questions. <kbd>⌘F</kbd> stays in the paper you are reading.</summary>

> **찾기.** 모든 논문에서 찾을 때는 왼쪽 목록 맨 위의 검색 칸(<kbd>⇧⌘F</kbd>)을 씁니다. 먼저 어디서 찾을지 고릅니다.
>
> - "내용"(기본): 번역문과 원문, 내가 쓴 메모, 질문과 답. 나온 곳이 많은 논문부터 보이고, 메모나 질문에 있는 논문이 맨 앞입니다. "본문 12곳"을 누르면 나온 문장이 모두 펼쳐집니다.
> - "제목": 영어와 한국어 제목, 저자, arXiv 번호.
>
> 결과를 누르면 그 논문의 그 문장으로 가서 표시합니다. 위아래 화살표와 Return으로도 고르고, esc로 지웁니다. 한글은 쓰는 도중에도 찾습니다("언런"까지만 써도 "언러닝"이 나옵니다). 낱말 여러 개는 한 문단에 모두 있으면 순서와 상관없이 찾습니다. arXiv 논문의 표 안과 참고문헌, 코드는 찾지 않습니다.
>
> 지금 보는 논문에서는 <kbd>⌘F</kbd>로 찾기 막대를 열고 Return 또는 <kbd>⌘G</kbd>로 다음, <kbd>⇧⌘G</kbd>로 이전 결과로 갑니다. 읽기 화면, 웹 페이지, PDF 대조에서 동작하고, 대조 화면에서는 양쪽을 함께 찾습니다.

</details>

<details>
<summary><b>Summary video.</b> A button makes a narrated video that explains the paper, in Korean. It is offered when you translate into Korean.</summary>

> **요약 영상.** 위 막대의 ▶ 버튼을 누릅니다. 고른 AI(Claude 또는 Codex)가 대본을 쓰고, 이 Mac의 웹 화면이 그리고, Hugging Face의 음성 모델이 읽습니다. [`uv`](https://docs.astral.sh/uv/)가 필요하고, 처음 한 번 음성 도구(약 0.5GB)와 음성 모델(3.1GB, ZONOS3는 1.4GB)을 받습니다. 영상은 글 옆 패널에서 재생합니다.

</details>

## 4&ensp;Inputs

<details>
<summary><b>arXiv.</b> A link or a number is enough, also a DOI, Hugging Face or alphaXiv link. Sections, equations, figures and tables come from the HTML edition, and you can start reading while the rest is still being translated.</summary>

> **arXiv 논문.** <kbd>⌘N</kbd>을 누르고 링크나 번호를 넣습니다. DOI, Hugging Face, alphaXiv 주소도 됩니다. arXiv HTML에서 절, 수식, 그림, 표를 그대로 가져옵니다. 가져오기가 끝나면 번역이 자동으로 시작되고, 번역된 문단부터 읽을 수 있습니다.

</details>

<details>
<summary><b>PDF.</b> Drop a file on the sidebar. Korean is set into the places where the English stood, and the two PDFs are linked sentence by sentence.</summary>

> **PDF 파일.** 사이드바에 떨어뜨리거나 <kbd>⌘N</kbd>의 "PDF 파일 선택..."으로 넣습니다. 원본 PDF의 글 자리에 한국어를 채운 `translated.pdf`를 만들고, 원본과 문장끼리 연결합니다. 번역이 끝나면 "PDF 대조" 화면이 열립니다. 번역하는 동안에도 25초마다 번역 PDF를 새로 만들고, 논문 메뉴의 "번역 PDF 다시 만들기"로 직접 갱신할 수도 있습니다. 새 버전이 PDF를 더 잘 읽게 되면 "PDF 다시 읽기"(<kbd>⇧⌘R</kbd>)로 이미 넣은 논문에도 적용할 수 있고, 바뀐 문단만 다시 번역합니다.

</details>

<details>
<summary><b>Web pages.</b> The page itself stays, with its layout, links and hover effects. Only the words change.</summary>

> **웹 페이지.** arXiv가 아닌 웹 링크를 넣으면 원본 페이지를 그대로 띄우고 글자만 한국어로 바꿉니다. 번역 문장에 마우스를 올리면 원문이 뜨고, 보기 전환의 "원문"을 누르면 번역을 걷어 낸 원래 페이지가 됩니다. "대조"는 번역 페이지와 원문 페이지를 나란히 놓고 스크롤과 문장 강조를 서로 맞춥니다.
>
> - `.pdf`로 끝나는 링크는 내려받아 PDF로 가져옵니다.
> - 그림과 캔버스 안의 글자, 코드, 참고문헌은 번역하지 않습니다.
> - 사이트 글이 바뀌면 논문 메뉴의 "웹 페이지 다시 읽기"(<kbd>⇧⌘R</kbd>)로 바뀐 문단만 다시 번역합니다.
> - 페이지를 매번 사이트에서 불러오므로 인터넷 연결이 필요하고, 폴더나 Obsidian에 저장하는 기능은 아직 없습니다.

</details>

## 5&ensp;Long Runs

<details>
<summary>Add as many papers as you like at once. They wait in line, and when a usage limit is reached the app sleeps until it lifts and goes on by itself.</summary>

> 논문은 한꺼번에 여러 편 넣어도 됩니다. 먼저 시작한 논문부터 차례로, 모두 합쳐 9개까지 동시에 호출합니다. 사용 한도를 다 쓰면 풀리는 시각까지, 서버가 붐비면 잠시 기다렸다가 스스로 이어서 합니다(앱을 켜 두어야 합니다). 언제 이어지는지는 위 막대에 나오고, "지금 시도"로 바로 불러 볼 수 있습니다.
>
> - 번역하지 못한 문단에는 이유가 함께 나옵니다. 위 막대의 "실패 이유"에서 모아 보고 다시 번역합니다. 지난 실패와 기다림은 라이브러리 폴더의 `failures.log`에 남습니다.
> - 번역에 쓸 AI, 모델, effort(얼마나 오래 생각할지)는 설정(<kbd>⌘,</kbd>)의 "번역"에서, 논문 하나당 동시 호출 수와 호출 제한 시간은 "고급"에서 바꿉니다. 모델 목록은 설치된 CLI(`claude`, `codex`, `agy`)에 직접 물어본 것이라 CLI를 업데이트하면 따라 바뀝니다. "항상 최신"의 `opus` 같은 이름을 고르면 새 버전이 나와도 다시 고를 필요가 없습니다.
> - 라이브러리와 번역은 `~/Library/Application Support/PaperLens/`에 저장됩니다.

</details>

## 6&ensp;Your Files

<details>
<summary><b>A plain folder.</b> Each finished translation is copied to Documents/PaperLens, in folders that follow the sidebar.</summary>

> **일반 폴더.** 번역이 끝나면 고른 폴더(처음에는 `~/Documents/PaperLens`)에 논문 제목으로 폴더를 만들고 사본을 넣습니다.
>
> - `Translation.md`: 번역문. 수식은 LaTeX, 그림은 옆의 `figures/`를 가리킵니다.
> - `paper.pdf`: 원본 PDF. PDF로 넣은 논문이면 원본 모양의 번역 PDF인 `Translation.pdf`도 들어갑니다.
>
> 앱 왼쪽 목록의 폴더 구조를 그대로 따릅니다. 앱에서 논문을 옮기거나 폴더 이름을 바꾸면 실제 폴더에서도 바뀝니다. 앱에서 논문을 지워도 사본은 남습니다.

</details>

<details>
<summary><b>Obsidian.</b> Give the app a vault and each finished translation is filed there with a note of its own. A note you have already written only gains the links.</summary>

> **Obsidian.** 설정의 "파일"에서 Obsidian을 고르고 vault를 정하면 번역이 끝날 때 자동으로 저장합니다. vault에는 두 가지가 생깁니다.
>
> - `11_Translations/<논문 제목>/`: translation.json, 번역.md, figures/, paper.pdf. 레이아웃을 유지한 PDF라면 translated.pdf와 색인도 들어갑니다.
> - `10_INBOX/<논문 제목>.md`: `번역:`과 `PDF:` 링크가 든 노트.
>
> 같은 arXiv 번호의 노트가 이미 있으면 본문은 건드리지 않고 frontmatter에 링크만 더합니다. 폴더 이름(위 이름은 기본값)과 노트 템플릿은 설정에서 바꿉니다. 없는 폴더는 처음 저장할 때 만듭니다.

</details>

<details>
<summary><b>Only in PaperLens.</b> Nothing is written outside the app.</summary>

> **앱 안에만.** 앱 밖에는 아무것도 만들지 않습니다. 어느 쪽을 골라도 원본은 `~/Library/Application Support/PaperLens/`에 있습니다.

</details>

## Appendix A&ensp;Command Line

<details>
<summary>Importing, translating and exporting also run in a terminal.</summary>

> 가져오기, 번역, 내보내기는 터미널에서도 돌릴 수 있습니다.
>
> ```bash
> swift run paperlens-cli import 2404.16130 -o out/2404.16130     # arXiv HTML -> translation.json (+figures)
> swift run paperlens-cli import paper.pdf -o out/paper           # PDF: arXiv 스탬프 있으면 HTML 경로, 없으면 구조 폴백
> swift run paperlens-cli layout-import paper.pdf -o out/paper    # PDF 레이아웃 유지 모드: layout.json + translation.json
> swift run paperlens-cli layout-debug out/paper --page 0 -o p0.png   # 블록 추출 결과 확인 (역할별 색 상자)
> swift run paperlens-cli render-pdf out/paper                    # 번역된 문단으로 translated.pdf + layout-index.json 생성
> swift run paperlens-cli translate out/2404.16130 --provider codex-cli --limit 10
> swift run paperlens-cli show out/2404.16130                     # 원문/번역 문장 대응 확인
> swift run paperlens-cli render out/2404.16130                   # preview.html 생성 (브라우저로 확인)
> swift run paperlens-cli export-vault out/2404.16130 --vault /path/to/vault
> swift run paperlens-cli health                                  # CLI 설치·인증 상태
> ```

</details>

## References

[1] [Rules of the code and how it is put together](./CLAUDE.md), 코드 구조와 규칙<br>
[2] [What changed, day by day](./PROJECT_UPDATES.md), 변경 기록<br>
[3] The earlier Next.js version, `legacy-web` 브랜치 (GitHub에는 올리지 않음)<br>
[4] 방향과 설계의 정본은 vault의 `35_Projects/PaperLens/PaperLens v2 방향성.md`, 데이터 계약은 `PaperLens v2 구현 계획.md`
