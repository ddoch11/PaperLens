import SwiftUI
import UniformTypeIdentifiers
import PaperLensCore

struct ContentView: View {
    @EnvironmentObject var store: AppStore

    @AppStorage("paperlens.sidebarWidth", store: AppSettings.defaults) private var sidebarWidth = 272.0
    /// One width for all tabs of the panel: changing the tab moves nothing.
    @AppStorage("paperlens.panelWidth", store: AppSettings.defaults) private var chosenPanelWidth = 368.0
    /// Set only when opening the panel folded the sidebar, so closing the panel brings it back.
    @State private var sidebarFoldedByPanel = false
    @State private var tabWidth: CGFloat = 200
    @State private var fullScreen = false
    @Environment(\.accessibilityReduceMotion) private var still

    var body: some View {
        GeometryReader { g in
            let width = g.size.width
            let side = store.sidebarVisible, panel = store.panelVisible
            let left = side ? CGFloat(sidebarWidth) : PL.gap
            // The text keeps 480 points, however wide the panel was made in a larger window.
            let widest = min(900, max(290, Double(width - left) - 480)), panelWidth = min(chosenPanelWidth, widest)
            let right = panel ? CGFloat(panelWidth) : PL.gap
            // With the sidebar folded the tab stands right of the window buttons and the sidebar button.
            let lights: CGFloat = fullScreen ? 0 : 78
            let tabLeft = side ? left : lights + 92
            let sheet = SheetShape(left: left, tabLeft: tabLeft, tabWidth: tabWidth, right: right)
            let sheetWidth = max(80, width - left - right)

            ZStack(alignment: .topLeading) {
                PL.chrome
                WindowDragArea().frame(height: PL.barHeight)

                sheet.fill(PL.sheet).shadow(color: .black.opacity(0.05), radius: 5, y: 2).allowsHitTesting(false)

                LibrarySidebar(search: store.search)
                    .id(store.settings.uiLanguage)
                    .frame(width: sidebarWidth, height: max(0, g.size.height - PL.barHeight))
                    .offset(x: side ? 0 : -sidebarWidth, y: PL.barHeight)
                    .opacity(side ? 1 : 0)
                    .allowsHitTesting(side)
                    .accessibilityHidden(!side)

                DetailView()
                    .overlay(alignment: .top) { if store.selectedIsWeb { Rectangle().fill(PL.rim).frame(height: 1) } }
                    .overlay(alignment: .topTrailing) { if store.findVisible { FindBar() } }
                    .frame(width: sheetWidth, height: max(0, g.size.height - PL.barHeight - PL.gap))
                    .clipShape(UnevenRoundedRectangle(topLeadingRadius: side ? 0 : PL.sheetRadius, bottomLeadingRadius: PL.sheetRadius,
                                                      bottomTrailingRadius: PL.sheetRadius, topTrailingRadius: PL.sheetRadius))
                    .offset(x: left, y: PL.barHeight)

                sheet.stroke(PL.rim, lineWidth: 1).allowsHitTesting(false)

                if panel {
                    NotesPanel(panel: store.panel)
                        .id(store.settings.uiLanguage)
                        .frame(width: panelWidth, height: max(0, g.size.height - PL.barHeight))
                        .offset(x: width - panelWidth, y: PL.barHeight)
                        .transition(.move(edge: .trailing).combined(with: .opacity))
                }

                if side {
                    ColumnHandle(width: $sidebarWidth, range: 220...400, edge: .trailing)
                        .frame(height: max(0, g.size.height - PL.barHeight))
                        .offset(x: sidebarWidth - 10, y: PL.barHeight)
                }
                if panel {
                    ColumnHandle(width: Binding(get: { panelWidth }, set: { chosenPanelWidth = $0 }), range: 290...widest, edge: .leading)
                        .frame(height: max(0, g.size.height - PL.barHeight))
                        .offset(x: width - panelWidth, y: PL.barHeight)
                }

                SidebarButton()
                    .offset(x: side ? sidebarWidth - 46 : lights + 14, y: (PL.barHeight - 32) / 2)

                HStack(spacing: 0) {
                    TabStrip()
                        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { tabWidth = $0 }
                    StatusStrip(accounts: store.accounts, showsTitle: !side)
                        .padding(.leading, 40 + 8)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    ActionStrip(showsAdd: !side)
                }
                .padding(.leading, tabLeft)
                .padding(.trailing, 14)
                .frame(width: width, height: PL.barHeight)

                FigureOverlay(viewer: store.figures, fullScreen: fullScreen)
                FilmOverlay(films: store.films, fullScreen: fullScreen)
            }
            .animation(still ? nil : PL.fold, value: side)
            .animation(still ? nil : PL.fold, value: panel)
            .onChange(of: panel) { makeRoom(width) }
            .onChange(of: store.readerMode) { makeRoom(width) }
        }
        // Dates, and symbols with letters in them.
        .environment(\.locale, UILanguage.current.locale)
        .ignoresSafeArea()
        .frame(minWidth: 940, minHeight: 560)
        .background(WindowSetup(fullScreen: $fullScreen) { store.mainWindow = $0 })
        .sheet(isPresented: $store.showAddSheet) { AddPaperSheet() }
        .background { Color.clear.sheet(isPresented: $store.showSetup) { SetupView().environmentObject(store) } }
        .navigationTitle(store.selectedEntry?.title ?? "PaperLens")
    }

    /// The panel next to a document (or next to two) needs the room the sidebar takes on a narrow window.
    private func makeRoom(_ width: CGFloat) {
        let sideBySide = store.readerMode == .compare || store.readerMode == .layoutPDF
        if store.panelVisible, store.sidebarVisible, width - sidebarWidth - chosenPanelWidth < (sideBySide ? 860 : 560) {
            sidebarFoldedByPanel = true
            store.sidebarVisible = false
        } else if !store.panelVisible, sidebarFoldedByPanel {
            sidebarFoldedByPanel = false
            store.sidebarVisible = true
        }
    }
}

// MARK: - Top bar

struct SidebarButton: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        Button { store.sidebarVisible.toggle() } label: { Label(L("Library"), systemImage: "sidebar.left") }
            .buttonStyle(IconStyle())
            .help(store.sidebarVisible ? L("Hide the library (⌃⌘S)") : L("Show the library (⌃⌘S)"))
    }
}

/// What stands in the tab: the ways to read the selected paper.
struct TabStrip: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        Group {
            if store.selectedID == nil {
                Text("PaperLens").font(.system(size: 13, weight: .semibold)).foregroundStyle(PL.text).padding(.horizontal, 12)
            } else {
                PillTabs(items: modes, selection: store.readerMode) { store.setMode($0) }
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 9)
        .frame(height: PL.barHeight)
    }

    private var modes: [PillTabs<ReaderMode>.Item] {
        var out: [PillTabs<ReaderMode>.Item] = [.init(value: .translation, title: L("Translation")), .init(value: .compare, title: L("Compare"))]
        if store.selectedIsWeb { out.append(.init(value: .original, title: L("Original"))) }
        if store.selectedHasLayout { out.append(.init(value: .layoutPDF, title: L("Compare PDFs"))) }
        return out
    }
}

/// How far the translation is, with the button that fits the moment. Passing messages take its place.
struct StatusStrip: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var accounts: AccountsModel
    let showsTitle: Bool

    var body: some View {
        let entry = store.selectedEntry
        // A translation stopped because nobody is signed in to the engine: say so until that is settled.
        let account = store.engineAccount
        let signedOut = accounts.refused.contains(account) && !store.isTranslatingSelected
        let pause = store.isTranslatingSelected ? store.callPause : nil
        let stopped = entry.map { store.rowNote($0) != nil && !store.isTranslatingSelected } ?? false
        HStack(spacing: 9) {
            if let entry { Circle().fill(signedOut || stopped || pause != nil ? PL.warn : color(entry)).frame(width: 7, height: 7) }
            if let pause {
                Text(AppStore.waitText(pause)).foregroundStyle(PL.warn).monospacedDigit().layoutPriority(1).help(pause.detail)
            } else if let message = store.statusMessage {
                Text(message).foregroundStyle(PL.text2).help(message)
            } else if signedOut {
                Text(L("Sign in to \(account.displayName) to go on")).foregroundStyle(PL.warn).layoutPriority(1)
            } else if let entry {
                Text(store.rowNote(entry) ?? text(entry)).monospacedDigit().layoutPriority(1).help(entry.progressText)
            }
            if signedOut {
                Button(L("Sign in")) { store.openAccounts(signIn: account) }
                    .buttonStyle(PlainCardStyle(height: 26)).fixedSize()
                    .help(L("Sign in to \(account.displayName) with your browser"))
            }
            if let entry {
                if store.renderingIDs.contains(entry.id) {
                    ProgressView().controlSize(.mini)
                    if store.statusMessage == nil { Text(L("Making the translated PDF")).layoutPriority(1) }
                }
                if pause != nil {
                    Button(L("Try now")) { store.tryCallsNow() }
                        .buttonStyle(PlainCardStyle(height: 26)).fixedSize()
                        .help(L("Call right away instead of waiting"))
                }
                if store.isTranslatingSelected {
                    Button(L("Cancel translation")) { store.cancelSelected() }
                        .buttonStyle(PlainCardStyle(height: 26)).fixedSize()
                } else if entry.status == .ready, entry.done < entry.total || entry.total == 0 {
                    Button(entry.done == 0 ? L("Translate") : L("Continue")) { store.translateSelected() }
                        .buttonStyle(PlainCardStyle(height: 26)).fixedSize()
                        .help(L("Start or continue the translation (⇧⌘T)"))
                }
                if !store.isTranslatingSelected, !signedOut, entry.failed > 0 || stopped { FailureReasonsButton(id: entry.id) }
                if showsTitle, store.statusMessage == nil, pause == nil {
                    Text(entry.title).foregroundStyle(PL.subtle).truncationMode(.tail).padding(.leading, 4).help(entry.title)
                }
            }
        }
        .font(.system(size: 12.5))
        .foregroundStyle(PL.muted)
        .lineLimit(1)
        .animation(.easeOut(duration: 0.15), value: store.statusMessage)
        .gesture(WindowDragGesture())
    }

    private func text(_ e: LibraryEntry) -> String {
        if case .failed = e.status { return L("Couldn't add the paper") }
        if e.status == .ready, e.total > 0, e.done == e.total { return L("Translated \(e.done)/\(e.total)") }
        return e.progressText
    }

    private func color(_ e: LibraryEntry) -> Color {
        switch e.status {
        case .failed: return PL.bad
        case .importing, .translating: return PL.accent
        case .ready: return e.failed > 0 ? PL.warn : e.total > 0 && e.done == e.total ? PL.good : PL.subtle
        }
    }
}

struct ActionStrip: View {
    @EnvironmentObject var store: AppStore
    let showsAdd: Bool

    var body: some View {
        HStack(spacing: 4) {
            if showsAdd {
                Button { store.showAddSheet = true } label: { Label(L("Add paper"), systemImage: "plus") }
                    .help(L("Add paper (⌘N)"))
            }
            Button { store.openSettings() } label: { Label(L("Settings"), systemImage: "gearshape") }
                .help(L("Settings (⌘,)"))
            ViewMenu()
            if store.selectedPDFURL != nil, store.readerMode != .layoutPDF {
                Button { store.pdfPanelVisible.toggle() } label: { Label(L("Original PDF"), systemImage: "doc.richtext") }
                    .buttonStyle(IconStyle(on: store.pdfPanelVisible))
                    .help(L("Show the original PDF beside the text (⇧⌘P)"))
            }
            Button { store.saveSelected() } label: { Label(store.saveLabel, systemImage: "folder") }
                .disabled(store.selectedID == nil || store.settings.keepFiles == "app")
                .help(store.settings.keepFiles == "app" ? L("Files are kept only in PaperLens. Choose a folder or Obsidian in the settings.") : store.saveLabel + " (⇧⌘E)")
            if store.showsFilm { FilmButton(films: store.films) }
            Button { store.togglePanel() } label: { Label(L("Notes and agent"), systemImage: "sidebar.right") }
                .buttonStyle(IconStyle(on: store.panelVisible))
                .help(L("Notes and agent (⌥⌘0)"))
        }
        .buttonStyle(IconStyle())
        .fixedSize()
    }
}

/// Text size and light or dark.
struct ViewMenu: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        // Web pages and PDFs keep their own text size.
        let fixed = store.selectedID == nil || store.selectedIsWeb || store.readerMode == .layoutPDF
        Menu {
            Section(L("Text size \(store.settings.fontSize)")) {
                Button(L("Larger")) { store.adjustFontSize(1) }.disabled(fixed)
                Button(L("Smaller")) { store.adjustFontSize(-1) }.disabled(fixed)
            }
            Picker(L("Theme"), selection: Binding(get: { store.settings.theme }, set: { store.settings.theme = $0; store.applyTheme() })) {
                Text(L("System")).tag("auto")
                Text(L("Light")).tag("light")
                Text(L("Dark")).tag("dark")
            }
            .pickerStyle(.inline)
            Picker(L("Typeface"), selection: Binding(get: { store.settings.readerFont }, set: { store.setReaderFont($0) })) {
                Text(L("Serif")).tag("serif")
                Text(L("Sans")).tag("sans")
            }
            .pickerStyle(.inline)
            .disabled(fixed)
        } label: {
            Label(L("Text and theme"), systemImage: "textformat.size")
        }
        .menuStyle(.button)
        .menuIndicator(.hidden)
        .buttonStyle(IconStyle())
        .help(L("Text size (⌘+, ⌘-), theme, typeface"))
    }
}

struct DetailView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        if store.selectedID == nil {
            EmptyStateView()
        } else if let id = store.selectedID, store.isWeb(id) {
            if let index = store.webIndex(for: id), let url = URL(string: index.url) {
                WebPaperView(entryID: id, url: url, index: index)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                VStack(spacing: 10) {
                    if case .failed = store.selectedEntry?.status {} else { ProgressView() }
                    Text(store.selectedEntry?.progressText ?? "").foregroundStyle(PL.muted).multilineTextAlignment(.center).padding(.horizontal, 40)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        } else if store.readerMode == .layoutPDF, let id = store.selectedID, let original = store.selectedPDFURL,
                  let translated = store.translatedPDFURL(for: id) {
            LayoutPDFView(paper: id, originalURL: original, translatedURL: translated, index: store.layoutIndexes[id] ?? store.layoutIndex(for: id),
                          reloadToken: store.layoutReloadToken, model: store.layoutModel(for: id), marks: store.marks(for: id), jump: store.layoutJump,
                          title: store.document(for: id)?.paper.title.id ?? "", bookmark: store.bookmarkLine(for: id))
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            HSplitView {
                ReaderView(controller: store.reader)
                    .frame(minWidth: 480, maxWidth: .infinity, maxHeight: .infinity)
                if store.pdfPanelVisible, let url = store.selectedPDFURL {
                    PDFPanel(url: url, jump: store.pdfJump)
                        .frame(minWidth: 340, idealWidth: 520, maxWidth: .infinity, maxHeight: .infinity)
                }
            }
        }
    }
}

struct EmptyStateView: View {
    @EnvironmentObject var store: AppStore

    var body: some View {
        VStack(spacing: 0) {
            Text(L("Add a paper to read"))
                .font(.system(size: 26, weight: .semibold)).tracking(-0.7)
                .foregroundStyle(PL.text)
            Text(L("Translates arXiv papers, web pages and PDFs, and shows them beside the original."))
                .font(.system(size: 14)).foregroundStyle(PL.muted)
                .padding(.top, 8)
            VStack(alignment: .leading, spacing: 14) {
                kind("doc.text", L("arXiv link or ID"), L("Rebuilt paragraph by paragraph from the paper's structure"))
                kind("globe", L("Web page link"), L("The page as it is, with only the words translated"))
                kind("doc.richtext", L("PDF file"), L("A translated PDF that keeps the original layout"))
            }
            .padding(18)
            .frame(width: 360, alignment: .leading)
            .card()
            .padding(.vertical, 24)
            Button { store.showAddSheet = true } label: {
                Label(L("Add paper"), systemImage: "plus").padding(.horizontal, 18)
            }
            .buttonStyle(GlossyStyle(height: 38, radius: 11))
            .keyboardShortcut(.defaultAction)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(PL.sheet)
    }

    private func kind(_ icon: String, _ title: String, _ text: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(.system(size: 15)).foregroundStyle(PL.text2).frame(width: 22)
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.system(size: 13, weight: .medium)).foregroundStyle(PL.text)
                Text(text).font(.system(size: 12)).foregroundStyle(PL.muted)
            }
        }
    }
}

struct AddPaperSheet: View {
    @EnvironmentObject var store: AppStore
    @Environment(\.dismiss) private var dismiss
    @State private var input = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(L("Add paper")).font(.system(size: 17, weight: .semibold)).tracking(-0.3).foregroundStyle(PL.text)
            Text(L("Enter an arXiv link or ID, a web page link, or a PDF link or file path."))
                .font(.system(size: 12.5)).foregroundStyle(PL.muted).padding(.top, 5)
            TextField("", text: $input, prompt: Text(L("e.g. 2404.16130")).foregroundStyle(PL.subtle))
                .textFieldStyle(.plain)
                .font(.system(size: 14))
                .foregroundStyle(PL.text)
                .padding(.horizontal, 12)
                .frame(height: 40)
                .nested(inner: 11, pad: 4)
                .onSubmit(submit)
                .padding(.top, 14)
            Toggle(L("Keep the original layout of PDFs"), isOn: $store.settings.pdfLayoutMode)
                .font(.system(size: 12.5)).foregroundStyle(PL.text2)
                .padding(.top, 14)
            HStack(spacing: 8) {
                Button(L("Choose PDF files...")) { choosePDF() }.buttonStyle(PlainCardStyle())
                Spacer()
                Button(L("Cancel")) { dismiss() }.buttonStyle(PlainCardStyle()).keyboardShortcut(.cancelAction)
                Button { submit() } label: { Text(L("Add")).padding(.horizontal, 18) }
                    .buttonStyle(GlossyStyle(height: 32)).keyboardShortcut(.defaultAction)
                    .disabled(input.trimmingCharacters(in: .whitespaces).isEmpty)
            }
            .padding(.top, 20)
        }
        .frame(width: 480)
        .padding(22)
        .background(PL.chrome)
        .onAppear {
            if let clip = NSPasteboard.general.string(forType: .string), input.isEmpty,
               ArxivID(parsing: clip) != nil || clip.trimmingCharacters(in: .whitespacesAndNewlines).hasPrefix("http") {
                input = clip.trimmingCharacters(in: .whitespacesAndNewlines)
            }
        }
    }

    private func submit() {
        let text = input
        dismiss()
        store.addPaper(text)
    }

    private func choosePDF() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.pdf]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        guard panel.runModal() == .OK else { return }
        let urls = panel.urls
        dismiss()
        for url in urls { store.addPDF(url) }
    }
}
