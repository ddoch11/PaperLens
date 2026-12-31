import Foundation
import Combine
import AppKit
import PaperLensCore

enum ReaderMode: String {
    case translation
    case compare
    /// Layout-preserving papers: translated PDF beside the original, sentence click/hover linked.
    case layoutPDF
    /// Web pages: the page as it is on the site, translation taken out.
    case original
}

@MainActor
final class AppStore: ObservableObject {
    static let shared = AppStore()

    @Published var settings: AppSettings {
        didSet {
            if settings != oldValue {
                settings.save()
                providerHolder.set(settings.makeProvider(models: modelLists))
                // Another engine or model may have room: do not sit out the old one's wait.
                if (settings.providerID, settings.claudeModel, settings.codexModel) != (oldValue.providerID, oldValue.claudeModel, oldValue.codexModel) { tryCallsNow() }
                if settings.uiLanguage != oldValue.uiLanguage { languageChanged() }
                if !showsFilm, panel.tab == .film { panel.tab = .memo }
            }
        }
    }
    /// The one line the translation calls of all papers stand in (Waiting.swift).
    let calls = CallQueue(limit: AppStore.callLimit)
    private var runsStarted = 0
    /// Set while no call is made: the usage limit is reached or the servers are busy.
    @Published var callPause: CallQueue.Pause?
    /// Papers being translated that have not had their first call yet.
    @Published var inLine: Set<String> = []
    /// Why the last translation of a paper ended early.
    @Published var stopReasons: [String: String] = [:]
    let failureLog: FailureLog
    /// Thread-safe snapshot of the provider built from the current settings; runners read it per batch.
    private let providerHolder = ProviderHolder()
    @Published private(set) var library: [LibraryEntry] = [] {
        didSet { if library.map(\.id) != oldValue.map(\.id) { reconcileFolders() } }
    }
    /// Sidebar arrangement (folders.json): folders and the order of papers.
    @Published var folders = LibraryFolders()
    var foldersLoaded = false
    /// Memo and question counts per paper, for the sidebar rows.
    @Published var noteCounts: [String: NoteCount] = [:]
    @Published var bookmarks: [String: Bookmark] = [:]
    /// Right panel (memos and questions).
    @Published var panelVisible = false { didSet { if !panelVisible { films.player.pause(); stopSample() } } }
    /// The panel is on the video, which gets a width of its own.
    @Published private(set) var panelShowsFilm = false
    @Published var sidebarVisible = true
    let panel = PanelModel()
    /// What is selected in the text can be added to the conversation in the panel.
    var followUp = false
    var followWatch: AnyCancellable?
    let search = LibrarySearch()
    var notesCache: [String: PaperNotes] = [:]
    /// Bumped on every change to notes, so views holding highlights refresh.
    @Published var notesRevision = 0
    @Published var webJump: WebJump?
    @Published var layoutJump: LayoutJump?
    /// Numbers the jumps. It never starts over: a view that has done jump 1 would take another "1" for the same one.
    private var jumps = 0
    func nextJump() -> Int { jumps += 1; return jumps }
    var askTasks: [String: Task<Void, Never>] = [:]
    /// Papers whose missing figures are being downloaded (MissingImages.swift).
    var imageTasks: [String: Task<Void, Never>] = [:]
    @Published var selectedID: String? { didSet { if selectedID != oldValue { selectionChanged() } } }
    @Published var readerMode: ReaderMode = .translation
    @Published var pdfPanelVisible = false
    @Published var showAddSheet = false
    @Published var statusMessage: String?
    @Published private(set) var activeTaskIDs: Set<String> = []
    @Published var pdfJump: PDFJump?
    @Published var health: [String: ProviderHealth] = [:]
    @Published var checkingHealth = false
    /// First-run setup sheet (languages, engine, where files go). PAPERLENS_SETUP=1 forces it.
    @Published var showSetup = false
    /// The settings have a window of their own (SettingsView.swift).
    let settingsWindow = SettingsWindow()
    weak var mainWindow: NSWindow?
    @Published var settingsJump: SettingsJump?
    let accounts = AccountsModel()
    /// The models each tool offers, in the tool's own words (ModelLists.swift).
    @Published var modelLists = AppSettings.savedModelLists() {
        didSet { providerHolder.set(settings.makeProvider(models: modelLists)) }
    }
    @Published var modelProblems: [CLIAccount: String] = [:]
    @Published var readingModels: Set<CLIAccount> = []
    var modelsAsked: [CLIAccount: (at: Date, tool: String?)] = [:]
    /// Render index of each layout paper's translated PDF (sentence rectangles on both sides).
    @Published private(set) var layoutIndexes: [String: LayoutRenderIndex] = [:]
    /// Bumped whenever a translated PDF is rewritten, so the PDF view reloads it.
    @Published private(set) var layoutReloadToken = 0
    @Published private(set) var renderingIDs: Set<String> = []
    /// Asked for while one was being drawn, from an older translation: what to do after the next one.
    private var nextRenders: [String: () -> Void] = [:]
    private var layoutModels: [String: LayoutModel] = [:]
    /// Bumped whenever a web page paper gets new translated paragraphs, so the page view pushes them.
    @Published private(set) var webRevision = 0
    /// Bumped when a web page was read again, so the page views reload it.
    @Published private(set) var webReloadToken = 0
    private var webIndexes: [String: WebPageIndex] = [:]
    // ⌘F
    @Published var findVisible = false
    @Published var findQuery = ""
    @Published private(set) var findStatus: String?
    @Published private(set) var findFocusToken = 0
    private var findToken = 0
    private var findFound = false
    private var lastRenderAt: [String: Date] = [:]

    let reader = ReaderController()
    /// Pictures shown large (FigureViewer.swift).
    let figures = FigureViewer(own: false)
    /// Summary videos (SummaryVideo.swift).
    let films = FilmModel()
    let chat = ChatController()
    let rootDirectory: URL
    let papersDirectory: URL
    private(set) var readerDirectory: URL?
    private var tasks: [String: Task<Void, Never>] = [:]
    private var documents: [String: PaperDocument] = [:]
    /// Who is waiting for the outcome of an import, by paper id.
    private var addReports: [String: (isNew: Bool, report: @MainActor (AddOutcome) -> Void)] = [:]
    private var statusTimer: Timer?
    /// Where papers were left. Not published: nothing on the screen shows it.
    private var places = ReadingPlaces()
    private var placesTimer: Timer?

    struct PDFJump: Equatable {
        /// Sentence texts to find and highlight, in order. The first one is scrolled into view.
        var texts: [String]
        /// 0-based page index the paragraph came from (PDF-fallback papers), searched first.
        var pageHint: Int?
        var token: Int
    }

    private init() {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // PAPERLENS_ROOT: run against a throwaway library (tests, reproductions) instead of the real one.
        if let override = ProcessInfo.processInfo.environment["PAPERLENS_ROOT"], !override.isEmpty {
            rootDirectory = URL(fileURLWithPath: override, isDirectory: true)
        } else {
            rootDirectory = support.appendingPathComponent("PaperLens", isDirectory: true)
        }
        papersDirectory = rootDirectory.appendingPathComponent("papers", isDirectory: true)
        failureLog = FailureLog(directory: rootDirectory)
        settings = AppSettings.load()
        settings.applyLanguage()
        providerHolder.set(settings.makeProvider(models: modelLists))
        showSetup = !settings.setupDone || ProcessInfo.processInfo.environment["PAPERLENS_SETUP"] == "1"
        if ProcessInfo.processInfo.environment["PAPERLENS_SETUP_PROBE"] != nil {
            NSLog("PLSETUP init showSetup=%d vault=%@ model=%@ font=%d", showSetup ? 1 : 0, settings.vaultPath, settings.claudeModel, settings.fontSize)
        }
        refreshModels()
        followPauses()
        search.papers = { [weak self] in self?.searchPapers() ?? [] }
        try? FileManager.default.createDirectory(at: papersDirectory, withIntermediateDirectories: true)
        loadLibrary()
        loadFolders()
        loadNoteCounts()
        places = ReadingPlaces(in: rootDirectory)
        NotificationCenter.default.addObserver(forName: .NSCalendarDayChanged, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.dayChanged() }
        }
        // Picture files the viewer had made the last time.
        try? FileManager.default.removeItem(at: rootDirectory.appendingPathComponent("viewer", isDirectory: true))
        // Pieces of a summary video that was not finished.
        try? FileManager.default.removeItem(at: rootDirectory.appendingPathComponent("video-work", isDirectory: true))
        do {
            readerDirectory = try ReaderBundle.install(into: rootDirectory)
        } catch {
            statusMessage = L("Couldn't set up the reader: \(error.localizedDescription)")
        }
        reader.delegate = self
        panel.onTab = { [weak self] in self?.panelShowsFilm = $0 == .film }
        if let readerDirectory {
            reader.loadPage(readerDirectory: readerDirectory, readAccess: rootDirectory)
            connectChat()
            watchConversation()
            chat.load(reader: readerDirectory)
        }
        // Any paper left "translating" by a previous run is just pending now.
        for i in library.indices where library[i].status == .translating || library[i].status == .importing {
            library[i].status = .ready
        }
        refreshProgressFromDisk()
        fetchAllMissingImages()
        // PAPERLENS_MODE=compare|original|translation: open the first paper in that mode (reproductions).
        // PAPERLENS_REREAD=1: then read that web page again.
        let env = ProcessInfo.processInfo.environment
        if let mode = env["PAPERLENS_MODE"].flatMap(ReaderMode.init(rawValue:)) {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in
                self?.selectedID = self?.library.first?.id
                self?.setMode(mode)
            }
            if let query = env["PAPERLENS_FIND"], !query.isEmpty {
                // PAPERLENS_FIND=word: search twice (reproductions); the outcome goes to the log.
                for delay in [14.0, 16.0, 18.0] {
                    DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
                        guard let self else { return }
                        if delay == 18.0 { NSLog("PaperLens find '%@': %@", query, self.findFound ? "found" : (self.findStatus ?? "no answer")); return }
                        self.findQuery = query
                        self.find()
                    }
                }
            }
            if env["PAPERLENS_REREAD"] == "1" {
                DispatchQueue.main.asyncAfter(deadline: .now() + 12) { [weak self] in self?.rereadSelected() }
            }
        }
        // PAPERLENS_ADD="a,b": add these inputs right after launch, as if typed into the add sheet.
        if let inputs = ProcessInfo.processInfo.environment["PAPERLENS_ADD"], !inputs.isEmpty {
            let list = inputs.split(separator: ",").map(String.init)
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) { [weak self] in list.forEach { self?.addPaper($0) } }
        }
    }

    // MARK: - Library persistence

    private var libraryURL: URL { rootDirectory.appendingPathComponent(LibraryEntry.fileName) }

    private func loadLibrary() {
        library = LibraryEntry.loadAll(from: rootDirectory).sorted { $0.addedAt > $1.addedAt }
    }

    private func saveLibrary() {
        if let data = try? JSONCoding.encoder.encode(library) { try? data.write(to: libraryURL, options: .atomic) }
    }

    func entry(_ id: String) -> LibraryEntry? { library.first { $0.id == id } }

    func update(_ id: String, _ change: (inout LibraryEntry) -> Void) {
        guard let i = library.firstIndex(where: { $0.id == id }) else { return }
        change(&library[i])
        saveLibrary()
    }

    func directory(for entry: LibraryEntry) -> URL {
        papersDirectory.appendingPathComponent(entry.directoryName, isDirectory: true)
    }

    func document(for id: String) -> PaperDocument? {
        if let cached = documents[id] { return cached }
        guard let entry = entry(id), let doc = try? PaperDocument.load(from: directory(for: entry)) else { return nil }
        documents[id] = doc
        return doc
    }

    private func refreshProgressFromDisk() {
        for entry in library {
            guard let doc = document(for: entry.id) else { continue }
            let p = doc.progress
            update(entry.id) { $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
        }
    }

    // MARK: - Selection and reader

    var selectedEntry: LibraryEntry? { selectedID.flatMap(entry) }
    var isTranslatingSelected: Bool { selectedID.map { activeTaskIDs.contains($0) } ?? false }

    var selectedPDFURL: URL? {
        guard let entry = selectedEntry, let doc = document(for: entry.id), let pdf = doc.paper.meta.pdfPath else { return nil }
        let url = directory(for: entry).appendingPathComponent(pdf)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    private func selectionChanged() {
        figures.close()
        showSelected()
    }

    /// The app's words changed: the pages take the new ones and show what they showed.
    private func languageChanged() {
        settings.applyLanguage()
        statusMessage = nil
        search.refresh()
        figures.languageChanged()
        chat.reload()
        webReloadToken += 1
        if let readerDirectory { reader.loadPage(readerDirectory: readerDirectory, readAccess: rootDirectory) }
        showSelected()
    }

    private func showSelected() {
        // A jump belongs to the paper it was made in.
        pdfJump = nil
        webJump = nil
        layoutJump = nil
        showNotes(of: selectedID)
        guard let id = selectedID, let entry = entry(id), let doc = document(for: id) else { return }
        update(id) { $0.addedAt = $0.addedAt } // no-op keeps ordering stable
        if isWeb(id) {
            // The live page is shown by WebPageView; "compare" means the original page here.
            if readerMode == .layoutPDF { readerMode = .translation }
            pdfPanelVisible = false
            return
        }
        if readerMode == .original { readerMode = .translation }
        if hasLayout(id) {
            if translatedPDFURL(for: id) != nil { readerMode = .layoutPDF }
            else if readerMode == .layoutPDF { readerMode = .translation }
            // The PDF was rendered from an older translation: redo it now.
            // So was one by an older app, which does not know where each word stands.
            let index = layoutIndex(for: id)
            if doc.progress.done > 0, index?.translationStamp != doc.translationStamp || index?.version != TranslatedPDFRenderer.version, tasks[id] == nil {
                renderTranslatedPDF(id)
            }
        } else if readerMode == .layoutPDF {
            readerMode = .translation
        }
        reader.load(document: doc, basePath: directory(for: entry), mode: readerJSMode,
                    fontSize: settings.fontSize, theme: settings.theme, font: settings.readerFont, crumb: crumb(of: id), marks: marksJSON(for: id), bookmark: bookmarkLine(for: id), place: place(toOpen: id))
        if imageTasks[id] != nil { reader.setImagesComing(true) }
        if selectedPDFURL == nil { pdfPanelVisible = false }
    }

    /// "folder / kind" above the title in the reader.
    func crumb(of id: String) -> [String] {
        [folders.folder(containing: id)?.name, entry(id)?.arxivId == nil ? "PDF" : "arXiv"].compactMap { $0 }
    }

    /// The web reader only knows translation/compare.
    private var readerJSMode: String { readerMode == .compare ? "compare" : "translation" }

    func toggleMode() {
        readerMode = readerMode == .compare ? .translation : .compare
        if selectedIsWeb { return }
        reader.setMode(readerJSMode)
    }

    func setMode(_ mode: ReaderMode) {
        guard mode != readerMode else { return }
        if mode == .layoutPDF, selectedID.map({ translatedPDFURL(for: $0) }) == nil { flash(L("There is no translated PDF yet. It is made when the translation finishes.")); return }
        readerMode = mode
        if selectedIsWeb { return }
        reader.setMode(readerJSMode)
    }

    // MARK: - Where a paper was left

    /// A page or a PDF was scrolled.
    func leave(_ id: String, _ view: ReadingPlaces.View = .page, at place: ReadingPlace) {
        guard entry(id) != nil else { return }
        places[id, view] = place
        placesTimer?.invalidate()
        placesTimer = Timer.scheduledTimer(withTimeInterval: 2, repeats: false) { [weak self] _ in MainActor.assumeIsolated { self?.savePlaces() } }
    }

    func savePlaces() { places.save(in: rootDirectory) }

    /// Where a paper opens, unless something in it was asked for. A bookmark was put there on purpose: it comes first.
    func place(toOpen id: String, _ view: ReadingPlaces.View = .page) -> ReadingPlace? { bookmarks[id] == nil ? places[id, view] : nil }

    // MARK: - Find (⌘F)

    func openFind() {
        guard selectedID != nil else { return }
        figures.close()
        findVisible = true
        findFocusToken += 1
    }

    func closeFind() {
        findVisible = false
        findStatus = nil
        post(FindRequest(query: "", backwards: false, target: findTarget, token: findToken))
    }

    /// What is on screen decides who searches: the reader, the web page panes or the PDF views.
    private var findTarget: FindRequest.Target {
        guard let id = selectedID else { return .reader }
        if isWeb(id) { return .web }
        if readerMode == .layoutPDF, translatedPDFURL(for: id) != nil { return .pdf }
        return .reader
    }

    func find(backwards: Bool = false) {
        let query = findQuery.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { findStatus = nil; return }
        if !findVisible { openFind() }
        findToken += 1
        findFound = false
        findStatus = nil
        let token = findToken
        post(FindRequest(query: query, backwards: backwards, target: findTarget, token: token))
        // Several views may answer (two panes); "not found" only when none of them found it.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self] in
            guard let self, self.findToken == token, !self.findFound else { return }
            self.findStatus = L("No results")
        }
    }

    func findReported(found: Bool, token: Int) {
        guard token == findToken, found else { return }
        findFound = true
        findStatus = nil
    }

    private func post(_ request: FindRequest) {
        NotificationCenter.default.post(name: .paperLensFind, object: nil, userInfo: ["request": request])
    }

    // MARK: - Web pages

    func isWeb(_ id: String) -> Bool {
        entry(id)?.web == true || document(for: id)?.paper.source == .web
    }

    var selectedIsWeb: Bool { selectedID.map(isWeb) ?? false }

    func webIndex(for id: String) -> WebPageIndex? {
        if let cached = webIndexes[id] { return cached }
        guard let entry = entry(id), let index = try? WebPageIndex.load(from: directory(for: entry)) else { return nil }
        webIndexes[id] = index
        return index
    }

    func rereadSelected() {
        guard let id = selectedID else { return }
        if hasLayout(id) { rereadPDF(id) } else { rereadWeb(id) }
    }

    /// Opens the page again and rebuilds its units. Translations stay with every paragraph whose text
    /// did not change; only new or edited paragraphs are left to translate.
    func rereadWeb(_ id: String) {
        guard isWeb(id), let entry = entry(id), let index = webIndex(for: id), let url = URL(string: index.url) else { return }
        if tasks[id] != nil { flash(L("A translation is running. Cancel it first.")); return }
        let dir = directory(for: entry)
        let oldKeys = Set(index.units.map(\.key))
        flash(L("Reading the page again: \(url.host ?? "")"))
        let task = Task { [weak self] in
            do {
                let (doc, newIndex) = try await WebPageImporter.importPage(url: url, into: dir)
                guard let self else { return }
                self.tasks[id] = nil
                self.activeTaskIDs.remove(id)
                self.documents[id] = doc
                self.webIndexes[id] = newIndex
                let p = doc.progress
                self.update(id) { $0.title = doc.paper.title.text; $0.status = .ready; $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
                // Paragraph ids shift when the page changed.
                let lost = self.reanchorNotes(id, in: doc)
                let newKeys = Set(newIndex.units.map(\.key))
                let added = newKeys.subtracting(oldKeys).count, removed = oldKeys.subtracting(newKeys).count
                self.webReloadToken += 1
                NSLog("PaperLens reread %@: +%d changed/new, -%d gone, %d/%d translated", id, added, removed, p.done, p.total)
                self.flashReread(added: added, removed: removed, lost: lost)
                if p.done < p.total { self.translate(id) }
            } catch {
                self?.tasks[id] = nil
                self?.activeTaskIDs.remove(id)
                self?.flash(L("Couldn't read the page again: \(error.localizedDescription)"))
            }
        }
        tasks[id] = task
        activeTaskIDs.insert(id)
    }

    /// Reads a PDF again, for what a newer version of the app does better. Translations, notes and questions stay with every paragraph
    /// whose text did not change; only the others are left to translate.
    func rereadPDF(_ id: String) {
        guard hasLayout(id), let entry = entry(id), let before = document(for: id) else { return }
        if tasks[id] != nil { flash(L("A translation is running. Cancel it first.")); return }
        let dir = directory(for: entry), pdf = dir.appendingPathComponent(before.paper.meta.pdfPath ?? "paper.pdf")
        flash(L("Reading the PDF again"))
        let task = Task { [weak self] in
            do {
                let (doc, layout) = try await Task.detached { try LayoutExtractor.importPaper(pdfURL: pdf, into: dir) }.value
                guard let self else { return }
                self.tasks[id] = nil
                self.activeTaskIDs.remove(id)
                self.documents[id] = doc
                self.layoutModels[id] = layout
                let p = doc.progress, isTranslated = before.progress.done > 0
                self.update(id) { $0.title = doc.paper.title.text; $0.status = .ready; $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
                let lost = self.reanchorNotes(id, in: doc)
                let old = Set(before.paper.translatableParagraphs().map(\.text)), new = Set(doc.paper.translatableParagraphs().map(\.text))
                NSLog("PaperLens reread %@: +%d changed/new, -%d gone, %d/%d translated", id, new.subtracting(old).count, old.subtracting(new).count, p.done, p.total)
                // The translated PDF goes by the old numbers of the paragraphs: it is drawn again before anything is translated.
                if isTranslated {
                    self.renderTranslatedPDF(id) {
                        guard p.done < p.total else { return }
                        if self.settings.restorePDFMath { self.restoreMath(id, thenTranslate: true) } else { self.translate(id) }
                    }
                }
                if self.selectedID == id { self.selectionChanged() }
                self.flashReread(added: new.subtracting(old).count, removed: old.subtracting(new).count, lost: lost)
            } catch {
                self?.tasks[id] = nil
                self?.activeTaskIDs.remove(id)
                self?.flash(L("Couldn't read the PDF again: \(error.localizedDescription)"))
            }
        }
        tasks[id] = task
        activeTaskIDs.insert(id)
    }

    private func flashReread(added: Int, removed: Int, lost: Int) {
        let summary = added == 0 && removed == 0 ? L("No paragraphs have changed") : L("\(added, "paragraph") new or changed, \(removed) gone")
        flash(lost > 0 ? summary + L(". \(lost, "note or question", "notes or questions") lost their place") : summary)
    }

    private func addWeb(_ url: URL, _ how: AddOptions) {
        let entryID = WebPageImporter.paperID(for: url)
        var entry = LibraryEntry(id: entryID, title: url.host.map { "\($0)\(url.path)" } ?? url.absoluteString, arxivId: nil,
                                 directoryName: entryID, addedAt: Date(), status: .importing)
        entry.web = true
        guard begin(entry, how) else { return }
        let dir = directory(for: entry)
        flash(L("Opening the page: \(url.host ?? "")"))
        let task = Task { [weak self] in
            do {
                let (doc, index) = try await WebPageImporter.importPage(url: url, into: dir)
                self?.webIndexes[entryID] = index
                self?.importFinished(entryID, document: doc)
            } catch {
                self?.importFailed(entryID, error: error)
            }
        }
        tasks[entry.id] = task
        activeTaskIDs.insert(entry.id)
    }

    /// A link to a PDF file: download it, then import it like a local PDF.
    private func addRemotePDF(_ url: URL, _ how: AddOptions) {
        flash(L("Downloading the PDF: \(url.lastPathComponent)"))
        Task { [weak self] in
            do {
                let (tmp, response) = try await URLSession.shared.download(from: url)
                guard (response as? HTTPURLResponse).map({ (200..<300).contains($0.statusCode) }) ?? true else {
                    throw URLError(.badServerResponse)
                }
                let name = url.lastPathComponent.isEmpty ? "paper.pdf" : url.lastPathComponent
                let folder = FileManager.default.temporaryDirectory.appendingPathComponent("paperlens-download-\(UUID().uuidString)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appendingPathComponent(name)
                try FileManager.default.moveItem(at: tmp, to: target)
                self?.addPDF(target, how)
            } catch {
                self?.flash(L("Couldn't download the PDF: \(error.localizedDescription)"))
                how.report?(.failed(L("Couldn't download the PDF: \(error.localizedDescription)")))
            }
        }
    }

    // MARK: - Layout-preserving papers

    func hasLayout(_ id: String) -> Bool {
        entry(id)?.layout == true || document(for: id)?.paper.meta.layoutPath != nil
    }

    var selectedHasLayout: Bool { selectedID.map(hasLayout) ?? false }

    func translatedPDFURL(for id: String) -> URL? {
        guard let entry = entry(id) else { return nil }
        let url = directory(for: entry).appendingPathComponent(TranslatedPDFRenderer.pdfFileName)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    func layoutModel(for id: String) -> LayoutModel? {
        if let cached = layoutModels[id] { return cached }
        guard let entry = entry(id), let model = try? LayoutModel.load(from: directory(for: entry)) else { return nil }
        layoutModels[id] = model
        return model
    }

    func layoutIndex(for id: String) -> LayoutRenderIndex? {
        if let cached = layoutIndexes[id] { return cached }
        guard let entry = entry(id), let index = try? LayoutRenderIndex.load(from: directory(for: entry)) else { return nil }
        layoutIndexes[id] = index
        return index
    }

    func renderSelected() {
        guard let id = selectedID else { return }
        renderTranslatedPDF(id)
    }

    /// Rewrites translated.pdf and the sentence index from the current translation (background).
    func renderTranslatedPDF(_ id: String, then: (() -> Void)? = nil) {
        if renderingIDs.contains(id) {
            let before = nextRenders[id]
            nextRenders[id] = { before?(); then?() }
            return
        }
        guard let entry = entry(id), let doc = document(for: id),
              let layout = layoutModel(for: id), let pdfPath = doc.paper.meta.pdfPath else { then?(); return }
        let dir = directory(for: entry)
        let pdfURL = dir.appendingPathComponent(pdfPath)
        renderingIDs.insert(id)
        lastRenderAt[id] = Date()
        Task { [weak self] in
            let outcome: Result<TranslatedPDFRenderer.Result, Error> = await Task.detached {
                Result { try TranslatedPDFRenderer.render(document: doc, layout: layout, pdfURL: pdfURL, directory: dir) }
            }.value
            await MainActor.run { self?.renderFinished(id, outcome: outcome, then: then) }
        }
    }

    private func renderFinished(_ id: String, outcome: Result<TranslatedPDFRenderer.Result, Error>, then: (() -> Void)?) {
        renderingIDs.remove(id)
        switch outcome {
        case .success(let r):
            if let entry = entry(id) { layoutIndexes[id] = try? LayoutRenderIndex.load(from: directory(for: entry)) }
            layoutReloadToken += 1
            flash(L("Translated PDF updated: \(r.rendered.count, "paragraph")") + (r.overflow.isEmpty ? "" : L(", \(r.overflow.count) too long to fit")))
            if selectedID == id, hasLayout(id), readerMode != .layoutPDF, tasks[id] == nil { readerMode = .layoutPDF }
        case .failure(let error):
            flash(L("Couldn't make the translated PDF: \(error.localizedDescription)"))
        }
        then?()
        if let next = nextRenders.removeValue(forKey: id) { renderTranslatedPDF(id, then: next) }
    }

    func adjustFontSize(_ delta: Int) { setFontSize(settings.fontSize + delta) }

    func setFontSize(_ size: Int) {
        let size = min(28, max(12, size))
        guard size != settings.fontSize else { return }
        settings.fontSize = size
        reader.setFontSize(size)
    }

    /// Of the reader page; web pages and PDFs keep their own letters.
    func setReaderFont(_ font: String) {
        settings.readerFont = font
        reader.setFont(font)
    }

    /// Light or dark for the whole app: windows, web pages and the reader page.
    func applyTheme() {
        NSApp.appearance = settings.theme == "auto" ? nil : NSAppearance(named: settings.theme == "dark" ? .darkAqua : .aqua)
        reader.setTheme(settings.theme)
    }

    // MARK: - Adding papers

    /// How a paper is added: by a person in the app (shown at once), or for the `paperlens` command
    /// (what the person is reading stays on screen, and the outcome is reported).
    struct AddOptions {
        var select = true
        /// Id of the sidebar folder to put the paper in.
        var folder: String?
        var report: (@MainActor (AddOutcome) -> Void)?
    }

    enum AddOutcome {
        case importing(String), added(String), exists(String), failed(String)
    }

    /// Puts a new paper in the library, or takes up again one whose import failed before.
    /// False when the paper is already there.
    private func begin(_ entry: LibraryEntry, _ how: AddOptions) -> Bool {
        var isNew = false
        if let i = library.firstIndex(where: { $0.id == entry.id }) {
            guard case .failed = library[i].status, tasks[entry.id] == nil else {
                if how.select { show(entry.id) }
                flash(L("Already in your library"))
                // A paper already sorted into a folder stays where the person put it.
                if let folder = how.folder, folders.folder(containing: entry.id) == nil {
                    changeFolders { $0.movePaper(entry.id, toFolder: folder) }
                }
                how.report?(.exists(entry.id))
                return false
            }
            library[i].status = .importing
        } else {
            isNew = true
            library.insert(entry, at: 0)
        }
        saveLibrary()
        if let folder = how.folder { changeFolders { $0.movePaper(entry.id, toFolder: folder) } }
        if how.select { show(entry.id) }
        if let report = how.report {
            addReports[entry.id] = (isNew, report)
            report(.importing(entry.id))
        }
        return true
    }

    /// Selects a paper where it stands in the list, which search results may be covering.
    private func show(_ id: String) {
        search.text = ""
        selectedID = id
    }

    func addPaper(_ input: String, _ how: AddOptions = AddOptions()) {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        if trimmed.lowercased().hasSuffix(".pdf"), FileManager.default.fileExists(atPath: trimmed) {
            addPDF(URL(fileURLWithPath: trimmed), how)
            return
        }
        let web = URL(string: trimmed).flatMap { ["http", "https"].contains($0.scheme?.lowercased() ?? "") && $0.host != nil ? $0 : nil }
        let isArxivHost = web?.host?.lowercased().hasSuffix("arxiv.org") ?? false
        if let web, !isArxivHost {
            // Any other link: a PDF file is downloaded, a page is translated in place.
            if web.pathExtension.lowercased() == "pdf" { addRemotePDF(web, how) } else { addWeb(web, how) }
            return
        }
        guard let id = ArxivID(parsing: trimmed) else {
            flash(L("Not an arXiv ID or link: \(trimmed)"))
            how.report?(.failed(L("Not an arXiv ID, a link or a PDF file: \(trimmed)")))
            return
        }
        addArxiv(id, localPDF: nil, how)
    }

    private func addArxiv(_ id: ArxivID, localPDF: URL?, _ how: AddOptions) {
        let entry = LibraryEntry(id: id.base, title: id.description, arxivId: id.base, directoryName: id.slug,
                                 addedAt: Date(), status: .importing)
        guard begin(entry, how) else { return }
        let dir = directory(for: entry)
        var options = ArxivHTMLImporter.Options()
        options.downloadPDF = settings.downloadPDF && localPDF == nil
        options.onMissingImages = { failed in Task { @MainActor [weak self] in self?.logMissingImages(entry.id, failed) } }
        let task = Task { [weak self] in
            do {
                var doc = try await ArxivHTMLImporter().importPaper(id: id, into: dir, options: options) { line in
                    Task { @MainActor [weak self] in self?.statusMessage = line }
                }
                if let localPDF, doc.paper.meta.pdfPath == nil {
                    let target = dir.appendingPathComponent("paper.pdf")
                    try? FileManager.default.removeItem(at: target)
                    if (try? FileManager.default.copyItem(at: localPDF, to: target)) != nil {
                        doc.paper.meta.pdfPath = "paper.pdf"
                        try? doc.save(to: dir)
                    }
                }
                await MainActor.run { self?.importFinished(entry.id, document: doc) }
            } catch {
                await MainActor.run { self?.importFailed(entry.id, error: error) }
            }
        }
        tasks[entry.id] = task
        activeTaskIDs.insert(entry.id)
    }

    func addPDF(_ url: URL, _ how: AddOptions = AddOptions()) {
        let useLayout = settings.pdfLayoutMode
        // arXiv stamp on the first page -> HTML import (better structure), keep the PDF for the panel.
        if !useLayout, let id = PDFImporter.detectArxivID(at: url) ?? ArxivID(parsing: url.lastPathComponent) {
            addArxiv(id, localPDF: url, how)
            return
        }
        let hash = Hashing.sha256((try? Data(contentsOf: url)) ?? Data())
        let entryID = (useLayout ? "pdfl-" : "pdf-") + String(hash.prefix(12))
        var entry = LibraryEntry(id: entryID, title: url.deletingPathExtension().lastPathComponent, arxivId: nil,
                                 directoryName: entryID, addedAt: Date(), status: .importing)
        entry.layout = useLayout
        guard begin(entry, how) else { return }
        let dir = directory(for: entry)
        let task = Task { [weak self] in
            do {
                let doc: PaperDocument
                if useLayout {
                    doc = try await Task.detached { try LayoutExtractor.importPaper(pdfURL: url, into: dir).0 }.value
                } else {
                    doc = try await Task.detached { try PDFImporter.importPaper(pdfURL: url, into: dir) }.value
                }
                await MainActor.run { self?.importFinished(entry.id, document: doc) }
            } catch {
                await MainActor.run { self?.importFailed(entry.id, error: error) }
            }
        }
        tasks[entry.id] = task
        activeTaskIDs.insert(entry.id)
    }

    private func importFinished(_ id: String, document: PaperDocument) {
        tasks[id] = nil
        activeTaskIDs.remove(id)
        documents[id] = document
        let p = document.progress
        update(id) {
            $0.title = document.paper.title.text
            $0.arxivId = document.paper.arxivId ?? $0.arxivId
            $0.status = .ready
            $0.done = p.done; $0.total = p.total; $0.failed = p.failed
        }
        layoutModels[id] = nil
        // Turned away several times already: once more when the rush is over.
        if hasMissingImages(id) { fetchMissingImages(id, after: 300) }
        flash(L("Added: \(document.paper.title.text)"))
        if selectedID == id { selectionChanged() }
        if settings.autoTranslate {
            if document.paper.source == .pdf, settings.restorePDFMath { restoreMath(id, thenTranslate: true) } else { translate(id) }
        }
        addReports.removeValue(forKey: id)?.report(.added(id))
    }

    // MARK: - PDF math restoration

    var selectedIsPDFSource: Bool {
        selectedID.flatMap(document(for:))?.paper.source == .pdf
    }

    /// Structural PDF import (headings/figures heuristics apply); layout papers keep the PDF as is.
    var selectedIsStructuredPDF: Bool { selectedIsPDFSource && !selectedHasLayout }

    /// Demotes body lines that the PDF import mistook for section headings.
    func repairHeadingsSelected() {
        guard let id = selectedID, tasks[id] == nil, let entry = entry(id), var doc = document(for: id) else { return }
        let n = PDFImporter.repairFalseHeadings(in: &doc.paper)
        guard n > 0 else { flash(L("No headings to turn back")); return }
        do {
            try doc.save(to: directory(for: entry))
            documents[id] = doc
            flash(L("Turned \(n, "wrong heading") back into text"))
            if selectedID == id { selectionChanged() }
        } catch {
            flash(L("Couldn't save the paper: \(error.localizedDescription)"))
        }
    }

    /// Cuts figure/table images out of the PDF at caption positions (PDF-fallback papers).
    func extractFiguresSelected() {
        guard let id = selectedID, tasks[id] == nil, let entry = entry(id), var doc = document(for: id),
              let pdfPath = doc.paper.meta.pdfPath else { return }
        let dir = directory(for: entry)
        do {
            let result = try PDFFigureExtractor.extract(document: &doc, pdfURL: dir.appendingPathComponent(pdfPath), directory: dir)
            try doc.save(to: dir)
            documents[id] = doc
            flash(L("Figures cut out: \(result.extracted.count)") + (result.skipped.isEmpty ? "" : L(", skipped: \(result.skipped.count)")))
            if selectedID == id { selectionChanged() }
        } catch {
            flash(L("Couldn't cut out the figures: \(error.localizedDescription)"))
        }
    }

    func restoreMathSelected() {
        guard let id = selectedID else { return }
        restoreMath(id, thenTranslate: true)
    }

    /// Rebuilds garbled PDF math as LaTeX through the current engine, then (optionally) translates.
    func restoreMath(_ id: String, thenTranslate: Bool) {
        guard tasks[id] == nil, let entry = entry(id), let doc = document(for: id) else { return }
        let candidates = MathRestorer.candidates(in: doc).count
        guard candidates > 0 else {
            flash(L("No paragraphs need their formulas repaired"))
            if thenTranslate { translate(id) }
            return
        }
        let dir = directory(for: entry)
        let holder = providerHolder
        var options = RestorationOptions()
        options.concurrency = max(1, settings.concurrency)
        runsStarted += 1
        options.place = runsStarted
        update(id) { $0.status = .translating }
        flash(L("Repairing formulas in \(candidates, "paragraph")"))
        let runner = MathRestorationRunner(document: doc, directory: dir, queue: calls, providerFactory: { holder.get() })
        stopReasons[id] = nil
        inLine.insert(id)
        let task = Task { [weak self] in
            do {
                let result = try await runner.run(options: options) { event in
                    Task { @MainActor [weak self] in
                        switch event {
                        case .batchStarted: self?.inLine.remove(id)
                        case .batchFinished(let applied, let rejected, _):
                            self?.statusMessage = L("Formulas repaired in \(applied.count, "paragraph")") + (rejected.isEmpty ? "" : L(", \(rejected.count) rejected"))
                        case .batchFailed(let ids, let error):
                            self?.noteFailedCall(id, paragraphs: ids.count, error)
                            self?.flash(L("Couldn't repair the formulas: \(error)"))
                        default: break
                        }
                    }
                }
                await MainActor.run { self?.restorationFinished(id, document: result, thenTranslate: thenTranslate) }
            } catch {
                await MainActor.run {
                    self?.tasks[id] = nil
                    self?.activeTaskIDs.remove(id)
                    self?.inLine.remove(id)
                    self?.update(id) { $0.status = .ready }
                    if let self, self.noteMissingLogin(error, account: self.engineAccount) { return }
                    self?.noteStop(id, error)
                    self?.flash(L("Formula repair stopped: \(error.localizedDescription)"))
                }
            }
        }
        tasks[id] = task
        activeTaskIDs.insert(id)
    }

    private func restorationFinished(_ id: String, document: PaperDocument, thenTranslate: Bool) {
        tasks[id] = nil
        activeTaskIDs.remove(id)
        inLine.remove(id)
        documents[id] = document
        let restored = document.paper.meta.restoredMath?.count ?? 0
        update(id) { $0.status = .ready; let p = document.progress; $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
        flash(L("Formula repair finished: \(restored, "paragraph") so far"))
        if selectedID == id { selectionChanged() }
        if thenTranslate { translate(id) }
    }

    private func importFailed(_ id: String, error: Error) {
        tasks[id] = nil
        activeTaskIDs.remove(id)
        update(id) { $0.status = .failed(error.localizedDescription) }
        flash(L("Couldn't add the paper: \(error.localizedDescription)"))
        // The command tells its user about the failure: do not leave a dead row in the list as well.
        if let waiting = addReports.removeValue(forKey: id) {
            if waiting.isNew, selectedID != id { remove(id) }
            waiting.report(.failed(error.localizedDescription))
        }
    }

    // MARK: - Translation

    func translateSelected() { if let id = selectedID { translate(id) } }
    func cancelSelected() { if let id = selectedID { cancel(id) } }
    func retryFailedSelected() { if let id = selectedID { retryFailed(id) } }
    func retryFailed(_ id: String) {
        guard let doc = document(for: id) else { return }
        let failed = Set(doc.translation.paragraphs.values.filter { $0.status == .failed }.map(\.paragraphId))
        guard !failed.isEmpty else { flash(L("No paragraphs have failed")); return }
        translate(id, only: failed)
    }

    /// "claude · Opus 5.5" or "codex · <model> · low" for the toolbar: the model behind a moving name, when known.
    var engineLabel: String {
        if settings.providerID == "codex-cli" {
            let list = modelLists[.gpt]
            let model = settings.codexModel.isEmpty ? (list?.defaultModel ?? L("default")) : settings.codexModel
            return "codex · \(model)" + (settings.codexEffort(models: list).map { " · \($0)" } ?? "")
        }
        let model = settings.claudeModel
        return "claude · " + (model.isEmpty ? L("default") : modelLists[.claude]?.option(model)?.current ?? model)
    }

    /// Discards the existing translation and redoes the whole paper with the current engine and model.
    func retranslateSelected() {
        guard let id = selectedID, let entry = entry(id), let doc = document(for: id) else { return }
        if tasks[id] != nil { flash(L("A translation is running. Cancel it first.")); return }
        let now = translationLanguage(of: doc)
        let choice = NSPopUpButton(frame: NSRect(x: 0, y: 0, width: 230, height: 26), pullsDown: false)
        for l in TargetLanguage.allCases { choice.addItem(withTitle: l.menuName) }
        choice.selectItem(at: TargetLanguage.allCases.firstIndex(of: now) ?? 0)
        choice.setAccessibilityLabel(L("Translation language"))
        let alert = NSAlert()
        alert.messageText = L("Translate this paper again?")
        alert.informativeText = L("\(entry.title)\n\nThis replaces the translation there is now, paragraph by paragraph, using \(engineLabel), and counts toward your usage limit again. Notes stay. Highlights on translated words may no longer show, because the words change.")
        alert.accessoryView = choice
        alert.addButton(withTitle: L("Translate again"))
        alert.addButton(withTitle: L("Cancel"))
        guard alert.runModal() == .alertFirstButtonReturn, TargetLanguage.allCases.indices.contains(choice.indexOfSelectedItem) else { return }
        translate(id, force: true, language: TargetLanguage.allCases[choice.indexOfSelectedItem])
    }

    /// A paper stays in the language it has; one with nothing translated yet takes the one in the settings.
    func translationLanguage(of doc: PaperDocument) -> TargetLanguage {
        doc.translation.paragraphs.values.contains { $0.status == .done } ? doc.translation.language : settings.language
    }

    /// - language: nil = the paper's own (`translationLanguage`).
    func translate(_ id: String, only: Set<String>? = nil, force: Bool = false, language: TargetLanguage? = nil) {
        guard tasks[id] == nil, let entry = entry(id), let doc = document(for: id) else { return }
        let dir = directory(for: entry)
        let holder = providerHolder
        var options = TranslationOptions()
        options.concurrency = max(1, settings.concurrency)
        options.onlyParagraphIDs = only
        options.force = force
        options.language = language ?? translationLanguage(of: doc)
        // A single paragraph is one somebody is waiting for: ahead of all papers.
        runsStarted += 1
        options.place = only?.count == 1 ? 0 : runsStarted
        if doc.paper.source == .web { options.maxParagraphsPerBatch = TranslationOptions.webParagraphsPerBatch }
        accounts.refused.remove(engineAccount)
        stopReasons[id] = nil
        inLine.insert(id)
        update(id) { $0.status = .translating }
        let runner = TranslationRunner(document: doc, directory: dir, queue: calls, providerFactory: { holder.get() })
        let task = Task { [weak self] in
            do {
                let result = try await runner.run(options: options) { event in
                    Task { @MainActor [weak self] in self?.handle(event, for: id) }
                }
                await MainActor.run { self?.translationFinished(id, document: result) }
            } catch {
                await MainActor.run { self?.translationFailed(id, error: error) }
            }
        }
        tasks[id] = task
        activeTaskIDs.insert(id)
    }

    func cancel(_ id: String) {
        tasks[id]?.cancel()
    }

    private func handle(_ event: TranslationEvent, for id: String) {
        switch event {
        case .started(let total, let batches):
            if total == 0 { flash(L("Nothing left to translate")) } else { flash(L("Translating \(total, "paragraph") in \(batches, "batch", "batches")")) }
        case .languageChanged(let language):
            // Comes with the first results in the new language: what there was is gone.
            documents[id]?.translation = Translation(targetLanguage: language.rawValue)
            if isWeb(id) { webReloadToken += 1 } else if selectedID == id { showSelected() }
        case .paragraphUpdated(let t):
            documents[id]?.translation.paragraphs[t.paragraphId] = t
            if let p = documents[id]?.progress {
                update(id) { $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
            }
            if isWeb(id) { webRevision += 1 } else if selectedID == id { reader.updateParagraphs([t]) }
            figures.refresh(id, [t])
        case .batchFailed(let ids, let error):
            noteFailedCall(id, paragraphs: ids.count, error)
            flash(L("Call failed: \(error)"))
        case .log(let line):
            statusMessage = line
        case .batchFinished:
            if hasLayout(id), Date().timeIntervalSince(lastRenderAt[id] ?? .distantPast) > 25 { renderTranslatedPDF(id) }
        case .batchStarted:
            inLine.remove(id)
        case .finished:
            break
        }
    }

    private func noteFailedCall(_ id: String, paragraphs: Int, _ error: String) {
        failureLog.add(L("Call failed"), engineLabel, entry(id)?.title ?? id, L("\(paragraphs, "paragraph")"), error)
    }

    /// Keeps the reason a run ended early, unless the person ended it.
    private func noteStop(_ id: String, _ error: Error) {
        if error is CancellationError || (error as? TranslationError)?.code == "CANCELLED" { return }
        stopReasons[id] = error.localizedDescription
        failureLog.add(L("Translation stopped"), engineLabel, entry(id)?.title ?? id, error.localizedDescription)
    }

    private func translationFinished(_ id: String, document: PaperDocument) {
        tasks[id] = nil
        activeTaskIDs.remove(id)
        inLine.remove(id)
        documents[id] = document
        let p = document.progress
        update(id) { $0.status = .ready; $0.done = p.done; $0.total = p.total; $0.failed = p.failed }
        flash(p.failed > 0 ? L("Translation ended: \(p.done)/\(p.total) (\(p.failed) failed)") : L("Translated: \(p.done)/\(p.total)"))
        if isWeb(id) { webRevision += 1 }
        let save = settings.autoExport && savesFiles && p.done == p.total && p.total > 0 && !isWeb(id)
        if hasLayout(id) {
            renderTranslatedPDF(id) { [weak self] in if save { self?.saveFiles(id) } }
        } else if save {
            saveFiles(id)
        }
    }

    private func translationFailed(_ id: String, error: Error) {
        tasks[id] = nil
        activeTaskIDs.remove(id)
        inLine.remove(id)
        update(id) { $0.status = .ready }
        // Not there any more when the paper was deleted while it was being translated.
        if let entry = entry(id), let doc = try? PaperDocument.load(from: directory(for: entry)) { documents[id] = doc }
        // The status line says so itself, with the button to sign in.
        if noteMissingLogin(error, account: engineAccount) { statusMessage = nil; return }
        noteStop(id, error)
        flash(error is CancellationError || (error as? TranslationError)?.code == "CANCELLED" ? L("Translation canceled") : L("Translation stopped: \(error.localizedDescription)"))
    }

    // MARK: - Misc

    func revealSelected() {
        guard let entry = selectedEntry else { return }
        // The copy made for people, when there is one; else the app's own files.
        let copy = entry.filesPath.flatMap { path in settings.plainFolder?.appendingPathComponent(path) }
        NSWorkspace.shared.activateFileViewerSelecting([copy.flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil } ?? directory(for: entry)])
    }

    func remove(_ id: String) {
        cancel(id)
        guard let entry = entry(id) else { return }
        try? FileManager.default.removeItem(at: directory(for: entry))
        documents[id] = nil
        layoutModels[id] = nil
        layoutIndexes[id] = nil
        webIndexes[id] = nil
        notesCache[id] = nil
        noteCounts[id] = nil
        bookmarks[id] = nil
        places[id, .page] = nil
        places[id, .pdf] = nil
        askTasks[id]?.cancel()
        films.forget(id)
        imageTasks.removeValue(forKey: id)?.cancel()
        addReports.removeValue(forKey: id)?.report(.failed(L("Deleted in the app while it was being added")))
        library.removeAll { $0.id == id }
        saveLibrary()
        if selectedID == id { selectedID = library.first?.id }
    }

    func checkHealth() {
        checkingHealth = true
        let providers: [any TranslationProvider] = [
            ClaudeCLIProvider(model: settings.claudeModel, executableOverride: settings.cliPath(.claude)),
            CodexCLIProvider(model: nil, executableOverride: settings.cliPath(.gpt)),
        ]
        Task { [weak self] in
            var result: [String: ProviderHealth] = [:]
            for p in providers { result[p.id] = await p.healthCheck() }
            await MainActor.run { self?.health = result; self?.checkingHealth = false }
        }
    }

    func flash(_ message: String) {
        statusMessage = message
        statusTimer?.invalidate()
        statusTimer = Timer.scheduledTimer(withTimeInterval: 6, repeats: false) { [weak self] _ in
            Task { @MainActor in self?.statusMessage = nil }
        }
    }
}

// MARK: - Reader events

extension AppStore: ReaderControllerDelegate {
    func readerDidBecomeReady() {}

    func readerDidClickParagraph(_ paragraphID: String, group: String?, sentenceID: String?) {
        guard let doc = selectedID.flatMap(document(for:)), let p = doc.paper.paragraph(id: paragraphID) else { return }
        guard pdfPanelVisible, selectedPDFURL != nil else { return }
        let sentences = Self.clickedSourceSentences(paragraph: p, translation: doc.translation.paragraphs[paragraphID],
                                                    group: group, sentenceID: sentenceID)
        let texts = sentences.map { $0.text.replacingOccurrences(of: "⟦m\\d+⟧", with: " ", options: .regularExpression) }
            .map { TextNormalizer.collapseWhitespace($0) }
            .filter { !$0.isEmpty }
        guard !texts.isEmpty else { return }
        var hint: Int? = nil
        if let sid = p.sourceId, sid.hasPrefix("page:") { hint = Int(sid.dropFirst(5)) }
        pdfJump = PDFJump(texts: texts, pageHint: hint, token: nextJump())
    }

    /// Maps a clicked reader element (a source sentence, a translated sentence group, or the paragraph)
    /// back to the source sentences it covers.
    static func clickedSourceSentences(paragraph p: Paragraph, translation t: TranslatedParagraph?,
                                       group: String?, sentenceID: String?) -> [Sentence] {
        if let sentenceID, let s = p.sentences.first(where: { $0.id == sentenceID }) { return [s] }
        guard let group, let colon = group.lastIndex(of: ":") else { return Array(p.sentences.prefix(1)) }
        let key = group[group.index(after: colon)...]
        if key == "*" { return p.sentences }
        if key.hasPrefix("u"), let i = Int(key.dropFirst()), i < p.sentences.count { return [p.sentences[i]] }
        guard let t, let k = Int(key), k < t.sentences.count else { return Array(p.sentences.prefix(1)) }
        // Expand through shared source ids (n:m groups).
        var ids = Set(t.sentences[k].src)
        var changed = true
        while changed {
            changed = false
            for s in t.sentences where !ids.isDisjoint(with: s.src) && !ids.isSuperset(of: s.src) {
                ids.formUnion(s.src); changed = true
            }
        }
        let picked = p.sentences.filter { ids.contains($0.id) }
        return picked.isEmpty ? Array(p.sentences.prefix(1)) : picked
    }

    func readerDidRequestRetry(_ paragraphID: String) {
        guard let id = selectedID else { return }
        translate(id, only: [paragraphID])
    }

    func readerDidScroll(_ paper: String, to place: ReadingPlace) { leave(paper, at: place) }

    func readerDidAskForImages() { if let id = selectedID { fetchMissingImages(id, asked: true) } }

    func readerDidAnnotate(action: String, paragraphID: String, sentenceIDs: [String], quote: String, pieces: [NotePiece]) {
        annotate(action: action, paragraphID: paragraphID, sentenceIDs: sentenceIDs, quote: quote, pieces: pieces)
    }

    func readerDidClickMarks(_ marks: [String]) { openMarks(marks) }

    func readerDidBookmark(_ paragraphID: String?) { setBookmark(paragraphID) }
}


/// Lets background translation batches read the provider that matches the latest settings.
final class ProviderHolder: @unchecked Sendable {
    private let lock = NSLock()
    private var provider: (any TranslationProvider)?

    func set(_ p: any TranslationProvider) {
        lock.lock(); provider = p; lock.unlock()
    }

    func get() -> any TranslationProvider {
        lock.lock(); defer { lock.unlock() }
        return provider ?? ClaudeCLIProvider()
    }
}
