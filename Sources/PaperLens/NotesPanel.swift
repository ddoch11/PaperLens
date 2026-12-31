import SwiftUI
import PaperLensCore

/// Right panel: the memos of the selected paper, questions to an agent, and the summary video.
struct NotesPanel: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var panel: PanelModel

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            PillTabs(items: [.init(value: PanelModel.Tab.memo, title: title(L("Notes"), panel.notes.memos.count)),
                             .init(value: PanelModel.Tab.ask, title: title(L("Agent"), panel.notes.conversations.count))]
                             + (store.showsFilm ? [.init(value: PanelModel.Tab.film, title: L("Video"))] : []),
                     selection: panel.tab, raised: true) { panel.tab = $0 }
                .padding(.leading, 18)
                .padding(.top, 4)
                .padding(.bottom, 10)
            if panel.paperID == nil {
                placeholder(L("Pick a paper to see its notes and questions here"))
            } else if panel.tab == .memo {
                MemoList(panel: panel)
            } else if panel.tab == .film {
                FilmPanel(films: store.films)
            } else {
                AskView(accounts: store.accounts, panel: panel)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func title(_ name: String, _ count: Int) -> String { count == 0 ? name : "\(name) \(count)" }

    private func placeholder(_ text: String) -> some View {
        Text(text).font(.system(size: 12.5)).foregroundStyle(PL.muted).multilineTextAlignment(.center)
            .padding(24).frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// The selected words a memo belongs to; a click shows them in the text.
struct QuoteView: View {
    let anchor: NoteAnchor
    let color: Color
    let open: () -> Void
    @State private var over = false

    var body: some View {
        Button(action: open) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 1.5).fill(color).frame(width: 3)
                VStack(alignment: .leading, spacing: 3) {
                    Text(anchor.words)
                        .font(.system(size: 12.5)).lineSpacing(3)
                        .foregroundStyle(over ? PL.text2 : PL.muted).lineLimit(3)
                        .multilineTextAlignment(.leading)
                    if anchor.missing == true {
                        Text(L("The page changed and this sentence could not be found")).font(.system(size: 11.5)).foregroundStyle(PL.warn)
                    }
                }
                Spacer(minLength: 0)
            }
            .fixedSize(horizontal: false, vertical: true)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .onHover { over = $0 }
        .help(L("Show this place in the text"))
    }
}

struct MemoList: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var panel: PanelModel

    var body: some View {
        let memos = panel.notes.memosInOrder(of: panel.paperID.flatMap { store.document(for: $0)?.paper })
        VStack(spacing: 0) {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if memos.isEmpty {
                            Text(L("Drag over a sentence in the text and choose \"Note\" to write here."))
                                .font(.system(size: 12.5)).lineSpacing(3).foregroundStyle(PL.muted).padding(.top, 10)
                        }
                        ForEach(memos) { memo in
                            MemoCard(memo: memo, focused: panel.focusMemoID == memo.id, active: panel.activeMemoID == memo.id)
                                .id(memo.id)
                        }
                    }
                    .padding(.leading, 18)
                    .padding(.trailing, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 16)
                }
                .onChange(of: panel.flashMemoID) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
                .onChange(of: panel.focusMemoID) { _, id in if let id { withAnimation { proxy.scrollTo(id, anchor: .center) } } }
            }
            Button { store.addMemo(anchor: nil) } label: {
                Label(L("Note on the whole paper"), systemImage: "plus").frame(maxWidth: .infinity)
            }
            .buttonStyle(PlainCardStyle(height: 34))
            .help(L("A note not tied to a sentence"))
            .padding(.leading, 18)
            .padding(.trailing, 16)
            .padding(.top, 8)
            .padding(.bottom, 14)
        }
    }
}

struct MemoCard: View {
    @EnvironmentObject var store: AppStore
    let memo: Memo
    let focused: Bool
    /// The memo last opened: its sentence is the one marked in the text.
    let active: Bool
    @State private var text = ""
    @State private var over = false
    @State private var editing = false
    /// The field shall take the keyboard.
    @State private var begin = false
    /// A kept answer: all of it is shown; its text is being edited.
    @State private var open = false
    @State private var raw = false

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            if let anchor = memo.anchor { QuoteView(anchor: anchor, color: PL.memo) { store.openMemo(memo) } }
            if let question = memo.question {
                Text(question).font(.system(size: 13.5, weight: .semibold)).foregroundStyle(PL.text).fixedSize(horizontal: false, vertical: true)
            }
            if drawn { answer } else { field }
            HStack(spacing: 7) {
                if let agent = memo.agent.flatMap(AskAgent.init(rawValue:)) {
                    Text(L("Answer by \(agent.displayName)")).font(.system(size: 11)).foregroundStyle(PL.text2)
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(PL.pill, in: Capsule())
                }
                Text(memo.updatedAt.formatted(Date.FormatStyle(date: .abbreviated, time: .shortened, locale: UILanguage.current.locale))).font(.system(size: 11.5)).foregroundStyle(PL.subtle)
                Spacer()
                if drawn {
                    Button { raw = true; begin = true } label: { Label(L("Edit note"), systemImage: "pencil") }
                        .buttonStyle(IconStyle(size: 24)).foregroundStyle(PL.subtle).help(L("Edit note"))
                        .opacity(over || active ? 1 : 0.45)
                }
                Button { store.deleteMemo(memo.id) } label: { Label(L("Delete note"), systemImage: "trash") }
                    .buttonStyle(IconStyle(size: 24)).foregroundStyle(PL.subtle).help(L("Delete note"))
                    .opacity(over || active || editing ? 1 : 0.45)
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 11)
        .padding(.top, 13)
        .padding(.bottom, 9)
        .card(ring: active ? PL.memo : nil)
        .onTapGesture { store.openMemo(memo) }
        .onHover { over = $0 }
        .animation(.easeOut(duration: 0.15), value: active)
        .onAppear {
            text = memo.text
            if focused { begin = true; store.panel.focusMemoID = nil }
        }
        .onChange(of: memo.text) { _, new in if !editing { text = new } }
        .onChange(of: focused) { _, now in if now { begin = true; store.panel.focusMemoID = nil } }
        .onDisappear { store.updateMemo(memo.id, text: text) }
    }

    private var field: some View {
        NoteField(text: $text, prompt: L("Note"), begin: begin) { now in
            editing = now
            if now { begin = false; store.openMemo(memo) } else { store.updateMemo(memo.id, text: text); raw = false }
        }
    }

    /// A kept answer is long and has marks in it: it is shown drawn and folded, and edited as it is written.
    private var drawn: Bool { memo.agent != nil && !raw && (long || AnswerText.hasMarkup(text)) }
    private var long: Bool { text.count > 420 || text.filter { $0 == "\n" }.count > 8 }

    private var answer: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(AnswerText.readable(text)).font(.system(size: 13.5)).lineSpacing(4).foregroundStyle(PL.text)
                .lineLimit(open || !long ? nil : 9).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            if long {
                Button(open ? L("Show less") : L("Show all")) { open.toggle() }
                    .buttonStyle(.plain).font(.system(size: 12)).foregroundStyle(PL.accent)
            }
        }
    }
}

struct AskView: View {
    @EnvironmentObject var store: AppStore
    /// Says when a "로그인" button belongs under an error.
    @ObservedObject var accounts: AccountsModel
    @ObservedObject var panel: PanelModel
    @FocusState private var inputFocused: Bool
    @State private var barHeight: CGFloat = 0

    var body: some View {
        VStack(spacing: 0) {
            header(panel.conversation)
            ChatPageView(controller: store.chat, page: store.chatPage, text: panel.streamText)
            inputBar.onGeometryChange(for: CGFloat.self) { $0.size.height } action: { barHeight = $0 }
        }
        .overlay(alignment: .bottom) {
            if panel.choosing {
                AskPicker(panel: panel, accounts: accounts)
                    .padding(.leading, 14).padding(.trailing, 12).padding(.bottom, barHeight - 2)
                    .transition(.opacity.combined(with: .scale(scale: 0.98, anchor: .bottomLeading)))
            }
        }
        .animation(.easeOut(duration: 0.13), value: panel.choosing)
        .onDisappear { panel.choosing = false }
        .onChange(of: panel.focusInputToken) { _, _ in inputFocused = true }
        .onAppear { if panel.focusInputToken > 0 { inputFocused = true } }
    }

    private func header(_ conversation: Conversation?) -> some View {
        HStack(spacing: 4) {
            Menu {
                ForEach(panel.notes.conversations.reversed()) { c in
                    Button(title(of: c)) { store.showConversation(c.id) }
                }
            } label: {
                HStack(spacing: 5) {
                    Text(conversation.map(title(of:)) ?? L("New question")).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                    if !panel.notes.conversations.isEmpty { Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).foregroundStyle(PL.subtle) }
                }
                .foregroundStyle(PL.text)
                .contentShape(Rectangle())
            }
            .menuStyle(.button)
            .buttonStyle(.plain)
            .menuIndicator(.hidden)
            .disabled(panel.notes.conversations.isEmpty)
            .help(L("Other questions"))
            Spacer(minLength: 4)
            if let conversation {
                Button { store.deleteConversation(conversation.id) } label: { Label(L("Delete question"), systemImage: "trash") }
                    .buttonStyle(IconStyle(size: 28)).help(L("Delete this question and its answers"))
            }
            Button { store.startQuestion(anchor: nil) } label: { Label(L("New question"), systemImage: "square.and.pencil") }
                .buttonStyle(IconStyle(size: 28)).help(L("New question about the whole paper"))
        }
        .padding(.leading, 20)
        .padding(.trailing, 14)
        .padding(.bottom, 8)
    }

    private func title(of c: Conversation) -> String {
        let first = c.messages.first { $0.role == .user }?.text ?? L("Question")
        return String(first.prefix(40))
    }

    private var inputBar: some View {
        let empty = panel.input.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return VStack(alignment: .leading, spacing: 8) {
            if !panel.attached.isEmpty { AttachedQuotes(panel: panel) }
            TextField("", text: $panel.input,
                      prompt: Text(panel.conversation == nil ? L("Ask a question") : L("Ask a follow-up")).foregroundStyle(PL.subtle), axis: .vertical)
                .textFieldStyle(.plain)
                .font(.system(size: 13.5))
                .lineSpacing(3)
                .foregroundStyle(PL.text)
                .lineLimit(1...6)
                .focused($inputFocused)
                .onSubmit { store.sendQuestion() }
                .padding(.horizontal, 4)
            HStack {
                AskChoiceButton(panel: panel)
                Spacer(minLength: 4)
                if store.isAsking {
                    Button { store.stopAsking() } label: { Image(systemName: "stop.fill").font(.system(size: 10)).frame(width: 30) }
                        .buttonStyle(GlossyStyle(height: 30, radius: 15)).help(L("Stop answering"))
                } else {
                    Button { store.sendQuestion() } label: { Image(systemName: "arrow.up").font(.system(size: 13, weight: .semibold)).frame(width: 30) }
                        .buttonStyle(GlossyStyle(height: 30, radius: 15))
                        .disabled(empty)
                        .help(L("Send (Return)"))
                }
            }
        }
        .padding(.horizontal, 9)
        .padding(.top, 11)
        .padding(.bottom, 8)
        .nested(inner: 14, pad: 5)
        .padding(.leading, 14)
        .padding(.trailing, 12)
        .padding(.top, 6)
        .padding(.bottom, 12)
    }
}

/// What goes along with the question being typed, one line each: a click shows the place in the text.
struct AttachedQuotes: View {
    @EnvironmentObject var store: AppStore
    @ObservedObject var panel: PanelModel
    @State private var height: CGFloat = 0

    var body: some View {
        ScrollView {
            ChipRows(spacing: 6, widest: 250) {
                ForEach(Array(panel.attached.enumerated()), id: \.element) { n, anchor in
                    QuoteChip(text: anchor.words, open: { store.jump(to: anchor) }, remove: { panel.attached.removeAll { $0 == anchor } })
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { height = $0 }
        }
        .scrollBounceBehavior(.basedOnSize)
        // Four lines of them; more scroll.
        .frame(height: min(height, 118))
    }
}

struct QuoteChip: View {
    let text: String
    let open: () -> Void
    let remove: () -> Void
    @State private var over = false

    var body: some View {
        HStack(spacing: 2) {
            Button(action: open) {
                Text(text).font(.system(size: 12.5)).foregroundStyle(PL.text).lineLimit(1).truncationMode(.tail)
                    .padding(.leading, 9).padding(.vertical, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .help(L("Show this place in the text") + "\n\n" + text)
            Button(action: remove) {
                Image(systemName: "xmark").font(.system(size: 8.5, weight: .bold)).foregroundStyle(over ? PL.text2 : PL.muted)
                    .frame(width: 22, height: 24).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(L("Remove from the question"))
            .help(L("Remove from the question"))
        }
        .background(PL.ask.opacity(over ? 0.3 : 0.2), in: RoundedRectangle(cornerRadius: 8))
        .onHover { over = $0 }
    }
}

/// Side by side as long as there is room, then on the next line.
struct ChipRows: Layout {
    var spacing: CGFloat
    var widest: CGFloat

    private func places(_ views: Subviews, in width: CGFloat) -> (frames: [CGRect], size: CGSize) {
        var frames: [CGRect] = [], x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, right: CGFloat = 0
        for v in views {
            let own = v.sizeThatFits(.unspecified), w = min(own.width, widest, width)
            if x > 0, x + w > width { x = 0; y += row + spacing; row = 0 }
            frames.append(CGRect(x: x, y: y, width: w, height: own.height))
            x += w + spacing; row = max(row, own.height); right = max(right, x - spacing)
        }
        return (frames, CGSize(width: right, height: y + row))
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        places(subviews, in: proposal.width ?? .infinity).size
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        for (v, f) in zip(subviews, places(subviews, in: bounds.width).frames) {
            v.place(at: CGPoint(x: bounds.minX + f.minX, y: bounds.minY + f.minY), proposal: ProposedViewSize(f.size))
        }
    }
}
