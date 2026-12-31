<p align="right">English · <a href="README.ko.md">한국어</a></p>

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/head-dark.svg"><img src="docs/readme/head-light.svg" width="100%" alt="PaperLens. You Are Already Using It: A README That Translates Itself. Click the abstract and read it in seven languages."></picture></p>

<details>
<summary><b>Abstract.</b> PaperLens turns English papers and web articles into your language on your Mac and leaves the equations, figures and tables in place. This paragraph is its demo: click it, and it opens in seven languages.</summary>

> **한국어.** PaperLens는 맥에서 영어 논문과 웹 글을 여러분의 언어로 바꾸고, 수식과 그림, 표는 있던 자리에 둡니다. 이 문단이 곧 시연입니다. 누르면 7개 언어로 열립니다.
>
> **日本語.** PaperLensは、英語の論文やウェブ記事をMac上であなたの言語に翻訳し、数式、図、表は元の位置に残します。この段落がそのデモです。クリックすると7つの言語で開きます。
>
> **简体中文.** PaperLens 在你的 Mac 上把英文论文和网页文章译成你的语言，公式、图和表格都留在原处。这一段就是演示：点一下，就会以七种语言展开。
>
> **繁體中文.** PaperLens 在你的 Mac 上把英文論文和網頁文章譯成你的語言，公式、圖和表格都留在原處。這一段就是示範：點一下，就會以七種語言展開。
>
> **Español.** PaperLens traduce a tu idioma artículos científicos y páginas web en inglés, en tu Mac, y deja las ecuaciones, las figuras y las tablas en su sitio. Este párrafo es la demostración: haz clic y se abre en siete idiomas.
>
> **Français.** PaperLens traduit dans votre langue, sur votre Mac, les articles scientifiques et les pages web en anglais, et laisse les équations, les figures et les tableaux à leur place. Ce paragraphe en est la démonstration : cliquez, et il s'ouvre en sept langues.
>
> **Deutsch.** PaperLens übersetzt englische Fachartikel und Webseiten auf deinem Mac in deine Sprache und lässt Formeln, Abbildungen und Tabellen an ihrem Platz. Dieser Absatz ist die Vorführung: Ein Klick, und er öffnet sich in sieben Sprachen.

</details>

<p align="center"><br><a href="https://github.com/ddoch11/PaperLens/releases/latest/download/PaperLens.dmg"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/btn-dark.svg"><img src="docs/readme/btn-light.svg" width="270" alt="Download PaperLens.dmg"></picture></a></p>

## 1&ensp;Introduction

Reading a paper in a second language usually means two windows, one for the paper and one for the translator. PaperLens keeps both in one page. You read the translation, and the English sentence behind it is always one glance away.

<p align="center"><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/fig-dark.svg"><img src="docs/readme/fig-light.svg" width="100%" alt="The Compare view. The original slides out from behind the translation, and the sentence under the pointer lights up together with its pair."></picture></p>

**Figure 1.** The original slides out from behind the translation, here in Korean. Point at a sentence and its pair lights up. Equations stand on both sides.

Three kinds of input are read (Section 4).

- **arXiv papers** keep their structure: sections, equations, figures and tables.
- **PDF files** keep their layout: the translation is set into the places where the English stood.
- **Web pages** stay as they are, with their links and motion. Only the words change.

The translating is done by the `claude` or `codex` command on your own Mac, under your own subscription. No API key is involved.

## 2&ensp;Installation

<details>
<summary><b>Requirements.</b> A Mac with Apple Silicon, macOS 15 or later, and either Claude Code or the Codex CLI.</summary>

> - One of the two translates: Claude Code (`claude`) or the Codex CLI (`codex`). Without either, papers can be added but not translated. Questions can also go to the Antigravity CLI (`agy`, Gemini).
> - You sign in from the app. Press "Sign in" on the card of the AI you want, in the setup window or in the settings (<kbd>⌘,</kbd>), and the sign-in page opens in your browser. PaperLens never sees or stores your password.

</details>

<details>
<summary><b>From the DMG.</b> Open it and drag PaperLens to Applications. macOS blocks the first launch once.</summary>

> 1. Download [PaperLens.dmg](https://github.com/ddoch11/PaperLens/releases/latest/download/PaperLens.dmg).
> 2. Open it and drag PaperLens to the Applications folder.
> 3. The app is not signed by Apple, so macOS blocks it the first time. Open System Settings, go to Privacy & Security, scroll to the bottom and press "Open Anyway". Or run `xattr -dr com.apple.quarantine /Applications/PaperLens.app` once in Terminal.

</details>

<details>
<summary><b>From source.</b> Clone the repository and run one script. An app you build yourself is not blocked.</summary>

> You need Xcode or the Command Line Tools (`xcode-select --install`).
>
> ```bash
> git clone https://github.com/ddoch11/PaperLens.git
> cd PaperLens
> scripts/build_app.sh --install      # installs /Applications/PaperLens.app
> ```
>
> `scripts/make_dmg.sh` makes the DMG in `build/`.

</details>

<details>
<summary><b>First launch.</b> One window asks for your language, the AI that translates and a place for the files. Then press <kbd>⌘N</kbd> and paste a link.</summary>

> Everything in it can be changed later in the settings (<kbd>⌘,</kbd>).
>
> 1. Pick the language of the app (English or Korean) and the language to translate into.
> 2. Pick who translates, Claude or Codex. Each card shows whether it is installed and signed in.
> 3. Pick where paper files are kept (Section 6).
> 4. Press <kbd>⌘N</kbd> and give it an arXiv link or ID, a web page link, a PDF link or a PDF file.
>
> "Show Setup Again..." in the PaperLens menu brings the window back.

</details>

<details>
<summary><b>Languages.</b> English is translated into Korean, Japanese, Chinese, Spanish, French or German. All but Korean are in beta.</summary>

> - Chinese comes in Simplified and Traditional.
> - "Translation language" is the first line of the settings (<kbd>⌘,</kbd>). A change applies to papers you translate from then on. Papers that are translated already stay as they are.
> - To turn a translated paper into another language, choose "Translate Again..." in the Paper menu and pick the language there. It replaces the translation and counts toward your usage limit again.
> - Answers to your questions come in the language of the paper's translation.
> - The app itself speaks English and Korean. After a change, the menu items that macOS adds, such as Hide and Copy, follow when the app is opened again.
> - Papers in other languages than English are not translated.

</details>

<details>
<summary><b>Updates.</b> The app tells you when a new version is out and replaces itself.</summary>

> A new version is announced when you open the app. "Update Now" downloads it, replaces the app and opens it again. Your library and translations stay. "Check for Updates..." in the PaperLens menu looks right away.
>
> To never be asked, tick "Update automatically" at the lower left of the settings. New versions are then downloaded while you read and put in place when you quit PaperLens. The version you have is written next to that menu item and at the lower left of the settings.
>
> If you still have a version called 2.0.x, download the DMG once by hand. The numbers started again at 0.0.5 on December 26, 2026, so 2.0.x does not notice newer versions.

</details>

## 3&ensp;Reading

<p><picture><source media="(prefers-color-scheme: dark)" srcset="docs/readme/line-dark.svg"><img src="docs/readme/line-light.svg" width="100%" alt="Read up to here"></picture></p>

<details>
<summary><b>Bookmark.</b> The red line above is one. Click between two paragraphs and it lands there, and the paper opens at that line next time.</summary>

> A dotted line shows between two paragraphs when the pointer is there. Click, and it becomes the "Read up to here" line. What you have read fades a little. Each paper has one line: click somewhere else to move it, or click the line to take it away. A paper without a line opens where you left it.
>
> - <kbd>⌘D</kbd> draws or removes it where you are. In a PDF it goes to the paragraph under the pointer.
> - <kbd>⇧⌘D</kbd> goes to the line.
> - The list on the left shows how far you are, such as "49% · Method", with a small bar.

</details>

<details>
<summary><b>Side by side.</b> <kbd>⇧⌘O</kbd> opens the original next to the translation. Both scroll together.</summary>

> The translation stands on the left and the original on the right.
>
> - arXiv papers: <kbd>⇧⌘P</kbd> opens the original PDF in a panel. Click a paragraph and the PDF goes to it.
> - PDF files: <kbd>⇧⌘L</kbd> puts the translated PDF and the original PDF next to each other.
> - Typeface, text size and dark mode are under the "aA" button at the top and in the settings under Display.

</details>

<details>
<summary><b>Notes and questions.</b> Drag over any words, in either language, and write a note or ask about them. Only the words you picked are coloured.</summary>

> - Notes are marked in apricot and questions in light purple. Click the coloured words to open what you wrote (again for the next one, when there are several). Click a note in the right panel to go to its place in the text.
> - Questions go to Claude, Codex or Gemini. The model and the effort (how long it thinks) are chosen under the question box. The lists show what each CLI says your account can use.
> - How long an answer is and how it looks is up to the model. Tables and formulas are drawn as they are.

</details>

<details>
<summary><b>Figures.</b> Click a figure and it fills the window, with its translated caption below.</summary>

> - "Show original" adds the English caption.
> - Zoom by pinching, double-clicking, <kbd>⌘+</kbd> or <kbd>⌘-</kbd>. <kbd>⌘0</kbd> fits it to the window. Drag to move around.
> - The arrow keys, or a swipe with two fingers, go to the next and the previous figure.
> - <kbd>⌘C</kbd> copies and <kbd>⌘S</kbd> saves. Line drawings are saved as PNG or PDF, and as SVG for arXiv papers. The right-click menu copies the caption alone.
> - "Own window" puts the figure in a small window beside the text. You can open several.
> - Close it with esc, <kbd>⌘W</kbd> or a click outside the figure.
> - In PDFs, figures with a "Figure N" caption are found, in the translation and in the original.
> - On web pages, figures that react to a click themselves keep doing so. Right-click them and choose "View Figure".

</details>

<details>
<summary><b>Search.</b> <kbd>⇧⌘F</kbd> looks through every paper, your notes and your questions. <kbd>⌘F</kbd> stays in the paper you are reading.</summary>

> In the search field at the top of the list, first choose where to look.
>
> - **Text**: translations, originals, your notes, questions and answers. Papers with your own notes come first, then those with the most places. "12 in the text" opens the sentences.
> - **Titles**: titles in both languages, authors and arXiv IDs.
>
> Click a result, or use the arrow keys and Return, to go to the sentence. Several words are found in any order as long as they are in one paragraph. Tables and references of arXiv papers and code are not searched.
>
> Inside a paper, Return or <kbd>⌘G</kbd> goes to the next place and <kbd>⇧⌘G</kbd> to the previous one, on both sides when you compare.

</details>

<details>
<summary><b>Summary video.</b> A button makes a narrated video that explains the paper, in Korean. It is offered when you translate into Korean.</summary>

> Press the ▶ button in the top bar. The AI you pick in the panel (Claude or Codex) writes a storyboard, a local page draws it, and a voice model from Hugging Face reads it on your Mac. It needs [`uv`](https://docs.astral.sh/uv/), and the first time it downloads about 0.5 GB of tools and the voice model (3.1 GB, or 1.4 GB for ZONOS3). The video plays in the panel beside the text.

</details>

## 4&ensp;Inputs

<details>
<summary><b>arXiv.</b> A link or an ID is enough. Sections, equations, figures and tables come from the HTML edition, and you can start reading while the rest is still being translated.</summary>

> Press <kbd>⌘N</kbd> and paste it. The translation starts by itself, and each paragraph appears as soon as it is done.

</details>

<details>
<summary><b>PDF.</b> Drop a file on the sidebar. The translation is set into the places where the English stood, and the two PDFs are linked sentence by sentence.</summary>

> "Choose PDF files..." under <kbd>⌘N</kbd> does the same. The original look is kept in a new PDF, which is drawn again every 25 seconds while the translation runs. "Make Translated PDF Again" in the Paper menu does it right away. Tables, equations and references stay in English.
>
> When a new version of the app reads PDFs better, "Read PDF Again" (<kbd>⇧⌘R</kbd>) in the Paper menu brings that to a paper you already have. It translates only the paragraphs that changed.

</details>

<details>
<summary><b>Web pages.</b> The page itself stays, with its layout, links and hover effects. Only the words change.</summary>

> Hold the pointer over a sentence to see the original. "Original" at the top takes the translation off, and "Compare" puts both pages next to each other.
>
> - A link that ends in `.pdf` is downloaded and added as a PDF.
> - Words inside pictures and canvases, code and references are not translated.
> - When the site has changed, "Read Web Page Again" (<kbd>⇧⌘R</kbd>) translates only the paragraphs that changed.
> - The page is loaded from the site each time, so you need to be online. Web pages can't be saved to a folder or to Obsidian yet.

</details>

## 5&ensp;Long Runs

<details>
<summary>Add as many papers as you like at once. They wait in line, and when a usage limit is reached the app waits until it lifts and goes on by itself.</summary>

> The paper that started first goes first, with up to nine calls at once over all papers. When your limit is used up, the app waits until it resets, and when the servers are busy it waits a moment. Leave the app open. The bar at the top says when it goes on, and "Try now" tries right away.
>
> - A paragraph that could not be translated says why. "Why it failed" at the top lists all of them and translates them again. Earlier failures and waits are in `failures.log` in the library folder.
> - The AI, the model and the effort are in the settings under Translation. The number of calls per paper and the time limit are under Advanced. The model lists come from the CLIs themselves, so they follow when you update a CLI. With a name under "Always the latest", such as `opus`, there is nothing to change when a new version comes out.

</details>

## 6&ensp;Your Files

<details>
<summary><b>A plain folder.</b> Each finished translation is copied to Documents/PaperLens, in folders that follow the sidebar.</summary>

> Every paper gets a folder named after its title.
>
> - `Translation.md`: the translation, with formulas in LaTeX and links to the pictures in `figures/`.
> - `paper.pdf`: the original PDF. For a paper you added as a PDF there is also `Translation.pdf`, with the original look.
>
> Move a paper to another folder in the app, or rename a folder, and the same happens on disk. Deleting a paper in the app leaves its copy where it is. You can choose another place in the settings under Files.

</details>

<details>
<summary><b>Obsidian.</b> Give the app a vault and each finished translation is filed there with a note of its own. A note you have already written only gains the links.</summary>

> Two things appear in the vault. Their names are in Korean where a name is needed, for now.
>
> - `11_Translations/<title>/` holds translation.json, 번역.md (the translation), figures/ and paper.pdf, and for PDFs with their original look also translated.pdf.
> - `10_INBOX/<title>.md` is a note that links to them.
>
> When there is a note with the same arXiv ID, its text is left alone and only the links are added to its properties. The folder names and the note template can be changed in the settings under Files.

</details>

<details>
<summary><b>Only in PaperLens.</b> Nothing is written outside the app.</summary>

> Whatever you choose, the originals are in `~/Library/Application Support/PaperLens/`.

</details>

## Appendix A&ensp;Command Line

<details>
<summary>Papers can be added from a terminal, or by an AI agent that uses one.</summary>

> `scripts/install_command.sh /Applications/PaperLens.app`, run in a clone of this repository, installs the `paperlens` command and teaches Claude Code and Codex when to use it.
>
> ```bash
> paperlens add 2404.16130                        # an arXiv ID, a link or a PDF file
> paperlens add 2404.16130 --folder Unlearning    # into a folder of the sidebar
> paperlens list                                  # papers and how far they are
> ```
>
> The steps behind the app also run on their own, for testing.
>
> ```bash
> swift run paperlens-cli import 2404.16130 -o out/2404.16130          # arXiv HTML to translation.json and figures
> swift run paperlens-cli layout-import paper.pdf -o out/paper         # a PDF, keeping its layout
> swift run paperlens-cli translate out/2404.16130 --lang ja --limit 10
> swift run paperlens-cli render-pdf out/paper                         # makes translated.pdf
> swift run paperlens-cli show out/2404.16130                          # sentence by sentence
> swift run paperlens-cli health                                       # are the CLIs installed and signed in?
> ```

</details>

## References

[1] [How the code is put together, and its rules](./CLAUDE.md) (in Korean)<br>
[2] [What changed, day by day](./PROJECT_UPDATES.md) (in Korean)
