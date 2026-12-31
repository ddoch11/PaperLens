import SwiftUI
import PaperLensCore
import WebKit
import PDFKit

/// ⌘F: one find bar for whatever is on screen. The store posts a request; the visible content
/// (reader web view, web page panes, PDF views) answers it and reports whether it found something.
struct FindRequest {
    enum Target: String { case reader, web, pdf }
    var query: String
    var backwards: Bool
    var target: Target
    var token: Int
}

extension Notification.Name {
    static let paperLensFind = Notification.Name("PaperLensFind")
}

@MainActor
enum Finder {
    /// Finds the next match in a web view (WebKit highlights it and scrolls to it).
    static func find(_ request: FindRequest, in webView: WKWebView?) {
        guard let webView, webView.window != nil else { return }
        guard !request.query.isEmpty else { webView.evaluateJavaScript("window.getSelection().removeAllRanges()"); return }
        // A match is a selection, too: it keeps its block of colour instead of the pencil line (marks.js).
        webView.evaluateJavaScript("(window.PaperLens||window.__paperlens||{searching(){}}).searching();true")
        let config = WKFindConfiguration()
        config.backwards = request.backwards
        config.wraps = true
        config.caseSensitive = false
        webView.find(request.query, configuration: config) { result in
            AppStore.shared.findReported(found: result.matchFound, token: request.token)
        }
    }
}

/// Keeps the matches of one PDF view so ⌘G steps through them.
@MainActor
final class PDFFindState {
    private var query = ""
    private var matches: [PDFSelection] = []
    private var position = 0
    private weak var document: PDFDocument?

    func find(_ request: FindRequest, in view: PDFView) -> Bool {
        guard let doc = view.document, !request.query.isEmpty else {
            view.highlightedSelections = nil
            view.clearSelection()
            query = ""; matches = []
            return false
        }
        if request.query != query || doc !== document {
            query = request.query
            document = doc
            matches = doc.findString(request.query, withOptions: [.caseInsensitive])
            matches.forEach { $0.color = NSColor.systemYellow.withAlphaComponent(0.45) }
            view.highlightedSelections = matches
            // Start at the first match on or after the page being read.
            let current = view.currentPage.map { doc.index(for: $0) } ?? 0
            position = matches.firstIndex { ($0.pages.first.map { doc.index(for: $0) } ?? 0) >= current } ?? 0
        } else if !matches.isEmpty {
            position = (position + (request.backwards ? matches.count - 1 : 1)) % matches.count
        }
        guard !matches.isEmpty else { return false }
        view.setCurrentSelection(matches[position], animate: true)
        view.go(to: matches[position])
        return true
    }
}

struct FindBar: View {
    @EnvironmentObject var store: AppStore
    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "magnifyingglass").font(.system(size: 13)).foregroundStyle(PL.subtle).padding(.trailing, 3)
            TextField("", text: $store.findQuery, prompt: Text(L("Find")).foregroundStyle(PL.subtle))
                .textFieldStyle(.plain)
                .font(.system(size: 13))
                .foregroundStyle(PL.text)
                .frame(width: 200)
                .focused($focused)
                .onSubmit { store.find(backwards: NSEvent.modifierFlags.contains(.shift)) }
            if let status = store.findStatus {
                Text(status).font(.system(size: 12)).foregroundStyle(PL.muted)
            }
            Button { store.find(backwards: true) } label: { Label(L("Previous"), systemImage: "chevron.up") }
                .help(L("Previous (⇧⌘G)"))
            Button { store.find(backwards: false) } label: { Label(L("Next"), systemImage: "chevron.down") }
                .help(L("Next (⌘G)"))
            Button { store.closeFind() } label: { Label(L("Close"), systemImage: "xmark") }
                .help(L("Close (esc)"))
        }
        .buttonStyle(IconStyle(size: 26))
        .padding(.leading, 12)
        .padding(.trailing, 6)
        .frame(height: 38)
        .card(radius: 12)
        .shadow(color: .black.opacity(0.12), radius: 12, y: 5)
        .padding(12)
        .onExitCommand { store.closeFind() }
        // A moment later: with accessibility on (VoiceOver), the list would keep the keyboard.
        .onAppear { DispatchQueue.main.async { focused = true } }
        .onChange(of: store.findFocusToken) { focused = true }
    }
}
