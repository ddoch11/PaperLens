import Foundation
import AppKit
import Combine
import PaperLensCore

struct NoteCount: Hashable {
    var memos = 0
    var questions = 0
    var isEmpty: Bool { memos == 0 && questions == 0 }
}

/// State of the right panel. Kept apart from `AppStore` so an answer streaming in redraws the panel
/// only, not the sidebar or the reader.
@MainActor
final class PanelModel: ObservableObject {
    enum Tab: Hashable { case memo, ask, film }

    @Published var tab: Tab = .memo { didSet { if tab != oldValue { onTab(tab) } } }
    var onTab: (Tab) -> Void = { _ in }
    @Published var paperID: String?
    @Published var notes = PaperNotes()
    /// The conversation on screen; nil = a new question that has not been sent yet.
    @Published var conversationID: String?
    /// The sentence a new question is about (nil = the whole paper).
    @Published var draftAnchor: NoteAnchor?
    @Published var input = ""
    /// Places in the paper that go along with what is being typed.
    @Published var attached: [NoteAnchor] = []
    /// The conversation an agent is answering right now, and what has arrived so far.
    @Published var busyConversationID: String?
    @Published var streamText = ""
    /// The model and effort that are answering.
    var busyWith = ""
    /// The memo whose text field should take the keyboard.
    @Published var focusMemoID: String?
    @Published var focusInputToken = 0
    /// The card with models and effort is open, over the button at `chipFrame` (in the window).
    @Published var choosing = false
    var chipFrame = CGRect.zero
    /// Briefly outlined in the memo list (clicked in the text).
    @Published var flashMemoID: String?
    /// The memo opened last: outlined in the list while its words are marked in the text.
    @Published var activeMemoID: String?

    var conversation: Conversation? { conversationID.flatMap { id in notes.conversations.first { $0.id == id } } }
}

// MARK: - Folders

extension AppStore {
    func loadFolders() {
        folders = LibraryFolders.load(from: rootDirectory)
        foldersLoaded = true
        reconcileFolders()
    }

    func reconcileFolders() {
        // The library is read first at launch: matching it against the still empty arrangement would
        // overwrite folders.json and lose every folder.
        guard foldersLoaded else { return }
        var f = folders
        f.reconcile(with: library.map(\.id))
        if f != folders { folders = f; saveFolders() }
    }

    private func saveFolders() { try? folders.save(to: rootDirectory) }

    func changeFolders(_ change: (inout LibraryFolders) -> Void) {
        var f = folders
        change(&f)
        guard f != folders else { return }
        let old = folders
        folders = f
        saveFolders()
        moveFiles(from: old)
        if let id = selectedID, !isWeb(id) { reader.setCrumb(crumb(of: id)) }
    }

    /// Asks for a name, then makes a folder at the top (holding `papers`, if any).
    func newFolder(with papers: [String] = []) {
        guard let name = Self.askName(title: L("New Folder"), value: "", button: L("Create")) else { return }
        search.text = ""
        changeFolders { $0.addFolder(name: name, papers: papers) }
    }

    func renameFolder(_ id: String) {
        guard let folder = folders.folder(id), let name = Self.askName(title: L("Rename Folder"), value: folder.name, button: L("Rename")) else { return }
        changeFolders { $0.rename(id, to: name) }
    }

    private static func askName(title: String, value: String, button: String) -> String? {
        let alert = NSAlert()
        alert.messageText = title
        let field = NSTextField(frame: NSRect(x: 0, y: 0, width: 260, height: 24))
        field.stringValue = value
        field.placeholderString = L("Folder name")
        alert.accessoryView = field
        alert.addButton(withTitle: button)
        alert.addButton(withTitle: L("Cancel"))
        alert.window.initialFirstResponder = field
        guard alert.runModal() == .alertFirstButtonReturn else { return nil }
        let name = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? nil : name
    }

    /// Deleting a paper also deletes what was made of it, and nothing brings that back: ask first when there is any.
    func confirmRemove(_ id: String) {
        guard let entry = entry(id) else { return }
        let count = noteCounts[id] ?? NoteCount()
        let film = films.job?.paper == id || FileManager.default.fileExists(atPath: SummaryFilm.file(in: directory(for: entry)).path)
        let made = [entry.done > 0 ? L("translation of \(entry.done, "paragraph")") : nil, film ? L("summary video") : nil,
                    count.memos > 0 ? L("\(count.memos, "note")") : nil, count.questions > 0 ? L("\(count.questions, "question")") : nil]
            // The window is narrow: a line ends between two of them, not inside one.
            .compactMap { $0?.replacingOccurrences(of: " ", with: "\u{A0}") }
        if !made.isEmpty {
            let alert = NSAlert()
            alert.alertStyle = .warning
            alert.messageText = L("Delete \"\(entry.title)\"?")
            alert.informativeText = L("This will be deleted too: \(made.joined(separator: ", "))") + (savedCopy(of: entry) == nil ? "" : "\n" + L("The copy in your folder stays."))
            alert.addButton(withTitle: L("Delete"))
            alert.addButton(withTitle: L("Cancel"))
            guard alert.runModal() == .alertFirstButtonReturn else { return }
        }
        remove(id)
    }
}

// MARK: - Memos and questions

extension AppStore {
    func notes(for id: String) -> PaperNotes {
        if let cached = notesCache[id] { return cached }
        guard let entry = entry(id) else { return PaperNotes() }
        let notes = PaperNotes.load(from: directory(for: entry))
        notesCache[id] = notes
        return notes
    }

    func loadNoteCounts() {
        for entry in library {
            let n = notes(for: entry.id), count = NoteCount(memos: n.memos.count, questions: n.conversations.count)
            if !count.isEmpty { noteCounts[entry.id] = count }
            if let b = n.bookmark { bookmarks[entry.id] = b }
        }
    }

    func marks(for id: String) -> [PaperNotes.Mark] {
        guard let doc = document(for: id) else { return [] }
        return notes(for: id).marks(in: doc.paper)
    }

    func marksJSON(for id: String) -> String { PaperNotes.marksJSON(marks(for: id)) }

    /// Every change to a paper's notes goes through here: file, sidebar counts, highlights, panel.
    func changeNotes(_ id: String, _ change: (inout PaperNotes) -> Void) {
        guard let entry = entry(id) else { return }
        var n = notes(for: id)
        change(&n)
        notesCache[id] = n
        do { try n.save(to: directory(for: entry)) } catch { flash(L("Couldn't save the note: \(error.localizedDescription)")) }
        let count = NoteCount(memos: n.memos.count, questions: n.conversations.count)
        if noteCounts[id] != (count.isEmpty ? nil : count) { noteCounts[id] = count.isEmpty ? nil : count }
        if bookmarks[id] != n.bookmark {
            bookmarks[id] = n.bookmark
            if selectedID == id, !isWeb(id) { reader.setBookmark(bookmarkLine(for: id)) }
        }
        if panel.paperID == id { panel.notes = n }
        if selectedID == id, !isWeb(id) { reader.setMarks(marksJSON(for: id)) }
        notesRevision += 1
    }

    func showNotes(of id: String?) {
        guard panel.paperID != id else { return }
        panel.paperID = id
        panel.notes = id.map(notes(for:)) ?? PaperNotes()
        panel.conversationID = panel.notes.conversations.last?.id
        panel.draftAnchor = nil
        panel.activeMemoID = nil
        panel.input = ""
        panel.attached = []
        panel.streamText = ""
        panel.busyConversationID = id.flatMap { askTasks[$0] != nil ? panel.busyConversationID : nil }
    }

    func togglePanel() { panelVisible.toggle() }

    // MARK: Bookmark ("여기까지 읽음")

    private func readingOrder(of id: String) -> ReadingOrder? {
        document(for: id).map { ReadingOrder(paper: $0.paper, web: isWeb(id) ? webIndex(for: id) : nil, layout: layoutModel(for: id)) }
    }

    func bookmarkLine(for id: String) -> BookmarkLine? {
        bookmarks[id].map { BookmarkLine(id: $0.anchor.paragraphID, when: $0.when(), finished: $0.percent == 100) }
    }

    /// Draws the line under a paragraph of the open paper, or takes it away (nil).
    func setBookmark(_ paragraphID: String?, heading: String? = nil, words: String = "") {
        guard let id = selectedID, let doc = document(for: id) else { return }
        guard let paragraphID else { changeNotes(id) { $0.bookmark = nil }; return }
        guard let order = readingOrder(of: id), let b = Bookmark(doc, order: order, paragraphID: paragraphID, heading: heading, words: words) else { return }
        changeNotes(id) { $0.bookmark = b }
    }

    /// ⌘D: the view that is open knows what is on screen. It answers with `setBookmark`.
    func bookmarkHere() { tellBookmark(.here) }

    func goToBookmark() { if let id = selectedID, bookmarks[id] != nil { tellBookmark(.show) } }

    private func tellBookmark(_ request: BookmarkRequest) {
        guard let id = selectedID else { return }
        if isWeb(id) || readerMode == .layoutPDF { NotificationCenter.default.post(name: .paperLensBookmark, object: nil, userInfo: ["request": request]); return }
        request == .here ? reader.bookmarkHere() : reader.showBookmark()
    }

    /// Past midnight "오늘" is "어제".
    func dayChanged() {
        guard let id = selectedID, bookmarks[id] != nil else { return }
        reader.setBookmark(bookmarkLine(for: id))
        notesRevision += 1
    }

    /// After a page was read again: every place that was kept is looked for in the new text. Answers how many
    /// memos and questions have none.
    func reanchorNotes(_ id: String, in doc: PaperDocument) -> Int {
        guard !notes(for: id).isEmpty, let order = readingOrder(of: id) else { return 0 }
        var lost = 0
        changeNotes(id) {
            lost = $0.reanchor(in: doc.paper)
            $0.reanchorBookmark(in: doc, order: order)
        }
        return lost
    }

    // MARK: Memos

    func addMemo(anchor: NoteAnchor?) {
        guard let id = selectedID else { return }
        let memo = Memo(anchor: anchor, text: "")
        changeNotes(id) { $0.memos.append(memo) }
        panel.tab = .memo
        panelVisible = true
        panel.focusMemoID = memo.id
    }

    /// A memo was clicked in the panel: outline it and show its words.
    func openMemo(_ memo: Memo) {
        panel.activeMemoID = memo.id
        jump(to: memo.anchor, note: "memo:" + memo.id)
    }

    func updateMemo(_ memoID: String, text: String) {
        // A card hands its words over when it loses the keyboard, and by then another paper may be open.
        guard let id = notesCache.first(where: { $0.value.memos.contains { $0.id == memoID } })?.key, notes(for: id).memos.first(where: { $0.id == memoID })?.text != text else { return }
        changeNotes(id) { n in
            guard let i = n.memos.firstIndex(where: { $0.id == memoID }) else { return }
            n.memos[i].text = text
            n.memos[i].updatedAt = Date()
        }
    }

    func deleteMemo(_ memoID: String) {
        guard let id = panel.paperID else { return }
        changeNotes(id) { $0.memos.removeAll { $0.id == memoID } }
    }

    /// Shows the place a memo or a question belongs to. `note` = "memo:<id>" / "ask:<id>": its own words are marked;
    /// nil (a place that was searched for): the whole sentences.
    func jump(to anchor: NoteAnchor?, note: String? = nil) {
        guard let anchor, anchor.missing != true, let id = selectedID else { return }
        if isWeb(id) {
            guard let p = document(for: id)?.paper.paragraph(id: anchor.paragraphID) else { return }
            let wanted = Set(anchor.sentenceIDs)
            if readerMode == .original { setMode(.translation) }
            webJump = WebJump(paragraphID: anchor.paragraphID, indexes: p.sentences.enumerated().filter { wanted.contains($0.element.id) }.map(\.offset),
                              note: note, token: nextJump())
            return
        }
        if readerMode == .layoutPDF {
            layoutJump = LayoutJump(paragraphID: anchor.paragraphID, sentenceIDs: anchor.sentenceIDs, note: note, token: nextJump())
            return
        }
        reader.scrollToSentence(anchor.paragraphID, anchor.sentenceIDs, note: note)
    }

    // MARK: Questions

    /// While a conversation is on the screen, or a question about something picked, what is selected next can be
    /// added to it: the menus at a selection have to know (`followUp`).
    func watchConversation() {
        followWatch = Publishers.CombineLatest4($panelVisible, panel.$tab, panel.$conversationID, panel.$draftAnchor)
            .map { visible, tab, conversation, draft in visible && tab == .ask && (conversation != nil || draft != nil) }
            .removeDuplicates()
            .sink { [weak self] on in
                guard let self else { return }
                self.followUp = on
                self.reader.setFollowUp(on)
                NotificationCenter.default.post(name: .paperLensFollowUp, object: nil)
            }
    }

    /// The conversation on screen as its page draws it.
    var chatPage: ChatPage {
        let c = panel.conversation, anchor = c?.anchor ?? panel.draftAnchor
        var page = ChatPage(id: c?.id ?? "new " + (panel.paperID ?? ""), quote: anchor?.words, missing: anchor?.missing == true)
        page.lang = selectedID.flatMap { document(for: $0) }.map { translationLanguage(of: $0).rawValue }
        page.messages = (c?.messages ?? []).map { m in
            let agent = AskAgent(rawValue: m.agent)
            var item = ChatPage.Item(id: m.id, user: m.role == .user, text: m.text, error: m.error)
            item.quotes = m.quotes?.map { ChatPage.Quote(text: $0.words, missing: $0.missing == true) }
            guard m.role == .assistant else { return item }
            item.label = m.model.map { [$0, m.effort].compactMap { $0 }.joined(separator: " · ") } ?? L("Answer by \(agent?.displayName ?? m.agent)")
            item.signIn = m.error != nil && m.id == c?.messages.last?.id && agent.map { accounts.refused.contains($0.account) } == true
            item.saved = panel.notes.memos.contains { $0.messageID == m.id }
            return item
        }
        if let id = c?.id, panel.busyConversationID == id { page.busy = L("Answering · ") + panel.busyWith }
        if c == nil { page.hint = anchor == nil ? L("Type a question below and get an answer based on the paper.") : L("Ask about the sentences you picked below.") }
        return page
    }

    /// What the buttons of that page do.
    func connectChat() {
        chat.onQuote = { [weak self] added in
            guard let self else { return }
            if let added {
                guard let c = self.panel.conversation, let quotes = c.messages.first(where: { $0.id == added.message })?.quotes, quotes.indices.contains(added.n) else { return }
                self.jump(to: quotes[added.n], note: "ask:" + Conversation.quoteID(c.id, message: added.message, added.n))
            } else if let anchor = self.panel.conversation?.anchor ?? self.panel.draftAnchor {
                self.jump(to: anchor, note: self.panel.conversation.map { "ask:" + $0.id })
            }
        }
        chat.onSave = { [weak self] in self?.saveAnswerAsMemo($0) }
        chat.onSignIn = { [weak self] id in
            guard let self, let m = self.panel.conversation?.messages.first(where: { $0.id == id }), let account = AskAgent(rawValue: m.agent)?.account else { return }
            self.openAccounts(signIn: account)
        }
    }

    var askAgent: AskAgent {
        get { AskAgent(rawValue: settings.askAgent) ?? .claude }
        set { settings.askAgent = newValue.rawValue }
    }

    /// A new question about a selection (or the whole paper when `anchor` is nil); nothing is stored until it is sent.
    func startQuestion(anchor: NoteAnchor?) {
        panel.conversationID = nil
        panel.draftAnchor = anchor
        panel.attached = []
        panel.tab = .ask
        panelVisible = true
        panel.focusInputToken += 1
    }

    /// Adds a selection to the question that is being typed in the conversation on screen.
    func attach(_ anchor: NoteAnchor) {
        guard followUp else { startQuestion(anchor: anchor); return }
        if !panel.attached.contains(anchor) { panel.attached.append(anchor) }
        panel.focusInputToken += 1
    }

    func showConversation(_ conversationID: String) {
        panel.conversationID = conversationID
        panel.draftAnchor = nil
        panel.tab = .ask
        panelVisible = true
    }

    func deleteConversation(_ conversationID: String) {
        guard let id = panel.paperID else { return }
        if panel.busyConversationID == conversationID { stopAsking() }
        changeNotes(id) { $0.conversations.removeAll { $0.id == conversationID } }
        if panel.conversationID == conversationID { panel.conversationID = panel.notes.conversations.last?.id }
    }

    var isAsking: Bool { panel.paperID.map { askTasks[$0] != nil } ?? false }

    func sendQuestion() {
        let question = panel.input.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty, let id = panel.paperID, askTasks[id] == nil, let doc = document(for: id) else { return }
        let agent = askAgent, quotes = panel.attached
        // The conversation as the agent should see it: without the question being asked now.
        let before = panel.conversation ?? Conversation(anchor: panel.draftAnchor)
        let conversationID = before.id
        changeNotes(id) { n in
            if !n.conversations.contains(where: { $0.id == conversationID }) { n.conversations.append(before) }
            guard let i = n.conversations.firstIndex(where: { $0.id == conversationID }) else { return }
            n.conversations[i].messages.append(ChatMessage(role: .user, text: question, agent: agent.rawValue, quotes: quotes.isEmpty ? nil : quotes))
        }
        panel.conversationID = conversationID
        panel.draftAnchor = nil
        panel.input = ""
        panel.attached = []
        panel.streamText = ""
        panel.busyConversationID = conversationID

        accounts.refused.remove(agent.account)
        let effort = askEffortToSend(agent), name = askModelName(agent)
        // A hard-thinking model can be silent for many minutes; the reader has a stop button.
        let options = AskOptions(model: askModel(for: agent), effort: agent == .antigravity ? nil : effort,
                                 executable: settings.cliPath(agent.account), timeout: 1800, language: translationLanguage(of: doc))
        panel.busyWith = [name, effort].compactMap { $0 }.joined(separator: " · ")
        let work = rootDirectory.appendingPathComponent("ask", isDirectory: true)
        let panel = self.panel
        askTasks[id] = Task { [weak self] in
            var answer: AskAnswer?
            var failure: String?
            do {
                answer = try await AskRunner.ask(agent, conversation: before, question: question, quotes: quotes, document: doc,
                                                 options: options, workDirectory: work) { text in
                    Task { @MainActor in
                        if panel.busyConversationID == conversationID { panel.streamText = text }
                    }
                }
            } catch is CancellationError {
                failure = L("Stopped.")
            } catch {
                failure = error.localizedDescription
                // Give the question back, so it can be sent again after signing in.
                if self?.noteMissingLogin(error, account: agent.account) == true, panel.paperID == id, panel.input.isEmpty {
                    panel.input = question
                    if panel.attached.isEmpty { panel.attached = quotes }
                }
            }
            guard let self else { return }
            let partial = panel.busyConversationID == conversationID ? panel.streamText : ""
            self.askTasks[id] = nil
            self.changeNotes(id) { n in
                guard let i = n.conversations.firstIndex(where: { $0.id == conversationID }) else { return }
                if let answer {
                    n.conversations[i].messages.append(ChatMessage(role: .assistant, text: answer.text, agent: agent.rawValue,
                                                                          model: answer.model.map(ModelCatalog.readableName) ?? name, effort: effort))
                    n.conversations[i].sessionAgent = agent.rawValue
                    n.conversations[i].sessionID = answer.sessionID
                } else {
                    n.conversations[i].messages.append(ChatMessage(role: .assistant, text: partial, agent: agent.rawValue, model: name, effort: effort, error: failure))
                }
            }
            if panel.busyConversationID == conversationID {
                panel.busyConversationID = nil
                panel.streamText = ""
            }
            if ProcessInfo.processInfo.environment["PAPERLENS_PANEL_PROBE"] != nil {
                NSLog("PLPANEL answer agent=%@ ok=%d chars=%d error=%@", agent.rawValue, answer == nil ? 0 : 1, answer?.text.count ?? partial.count, failure ?? "-")
            }
        }
    }

    func stopAsking() {
        guard let id = panel.paperID else { return }
        askTasks[id]?.cancel()
    }

    private func nonEmpty(_ s: String) -> String? { s.isEmpty ? nil : s }

    /// The model to name in the call. Codex runs without the user's config, so its default model has to be passed along.
    private func askModel(for agent: AskAgent) -> String? {
        nonEmpty(askModel(of: agent)) ?? (agent == .codex ? ModelCatalog.codexDefaultModel() : nil)
    }

    func saveAnswerAsMemo(_ messageID: String) {
        guard let id = panel.paperID, let conversation = panel.conversation,
              let i = conversation.messages.firstIndex(where: { $0.id == messageID }) else { return }
        let message = conversation.messages[i]
        guard !notes(for: id).memos.contains(where: { $0.messageID == messageID }) else { return }
        let question = conversation.messages[..<i].last { $0.role == .user }?.text
        let memo = Memo(anchor: conversation.anchor(ofAnswer: messageID), text: message.text, agent: message.agent, question: question, messageID: messageID)
        changeNotes(id) { $0.memos.append(memo) }
    }

    // MARK: From the reader

    /// `pieces`: the selected words, which are the ones coloured in the text.
    func annotate(action: String, paragraphID: String, sentenceIDs: [String], quote: String, pieces: [NotePiece] = []) {
        guard let id = selectedID, let doc = document(for: id),
              let anchor = NoteAnchor(paper: doc.paper, paragraphID: paragraphID, sentenceIDs: sentenceIDs, quote: quote, pieces: pieces) else { return }
        switch action {
        case "ask": startQuestion(anchor: anchor)
        case "follow": attach(anchor)
        default: addMemo(anchor: anchor)
        }
    }

    /// From a web page: sentences come as 0-based positions in the paragraph.
    func annotateWeb(action: String, paragraphID: String, indexes: [Int], quote: String, pieces: [NotePiece]) {
        guard let id = selectedID, let p = document(for: id)?.paper.paragraph(id: paragraphID) else { return }
        annotate(action: action, paragraphID: paragraphID, sentenceIDs: indexes.filter { p.sentences.indices.contains($0) }.map { p.sentences[$0].id }, quote: quote, pieces: pieces)
    }

    /// Coloured words were clicked: shows their memo or their question ("memo:<id>", "ask:<id>"), and the very question
    /// of a conversation they were added to. Where several lie on
    /// the same words the page says which one it is (`PaperNotes.Mark.next`).
    func openMarks(_ marks: [String]) {
        guard let mark = marks.first, let colon = mark.firstIndex(of: ":") else { return }
        let kind = mark[..<colon], id = String(mark[mark.index(after: colon)...])
        if kind == "memo" {
            panel.tab = .memo
            panelVisible = true
            panel.flashMemoID = id
            panel.activeMemoID = id
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { [panel] in if panel.flashMemoID == id { panel.flashMemoID = nil } }
        } else if kind == "ask" {
            let (conversation, message) = Conversation.parts(ofQuoteID: id)
            showConversation(conversation)
            if let message { chat.reveal(message) }
        }
    }
}

/// The bookmark as the views draw it.
struct BookmarkLine: Equatable {
    /// The paragraph above the line.
    var id: String
    /// "어제 23:10"
    var when: String
    /// The paper was read to its end: it opens at the top as usual.
    var finished: Bool

    /// `{id, when}` for the page scripts.
    static func json(_ line: BookmarkLine?) -> String {
        guard let line, let data = try? JSONSerialization.data(withJSONObject: ["id": line.id, "when": line.when]) else { return "null" }
        return String(decoding: data, as: UTF8.self)
    }
}

enum BookmarkRequest {
    /// Put the line at what is on screen, or take it away when it is there already.
    case here
    /// Scroll to the line.
    case show
}

extension Notification.Name {
    /// To the web page or PDF that is open: `userInfo["request"]` is a `BookmarkRequest`.
    static let paperLensBookmark = Notification.Name("paperLensBookmark")
    /// `AppStore.followUp` changed.
    static let paperLensFollowUp = Notification.Name("paperLensFollowUp")
}
