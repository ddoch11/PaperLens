import Foundation
import WebKit
import SwiftUI
import PaperLensCore

@MainActor
protocol ReaderControllerDelegate: AnyObject {
    func readerDidBecomeReady()
    func readerDidClickParagraph(_ paragraphID: String, group: String?, sentenceID: String?)
    func readerDidRequestRetry(_ paragraphID: String)
    func readerTopParagraphChanged(_ paragraphID: String)
    /// A click on a picture: `path` is its file in the paper's folder.
    func readerDidOpenImage(figure: String, path: String)
    /// "Download again" on a figure whose file is missing.
    func readerDidAskForImages()
    /// The reader chose "Note" or "Ask" for a selection.
    func readerDidAnnotate(action: String, paragraphID: String, sentenceIDs: [String], quote: String, pieces: [NotePiece])
    /// A click on coloured words; `marks` are "memo:<id>" / "ask:<id>".
    func readerDidClickMarks(_ marks: [String])
    /// "Read up to here" under a paragraph; nil takes the line away.
    func readerDidBookmark(_ paragraphID: String?)
}

/// Owns the WKWebView that hosts reader.html and talks to window.PaperLens.
@MainActor
final class ReaderController: NSObject, ObservableObject {
    let webView: WKWebView
    weak var delegate: ReaderControllerDelegate?
    private var pageLoaded = false
    private var pendingLoad: String?
    private var marksJSON = "[]"
    private var followUp = false
    private var bookmark: BookmarkLine?
    private let handler = MessageProxy()

    override init() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(handler, name: "paperlens")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        handler.owner = self
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
        NotificationCenter.default.addObserver(forName: .paperLensFind, object: nil, queue: .main) { [weak self] note in
            guard let request = note.userInfo?["request"] as? FindRequest, request.target == .reader else { return }
            MainActor.assumeIsolated { Finder.find(request, in: self?.webView) }
        }
    }

    func loadPage(readerDirectory: URL, readAccess: URL) {
        pageLoaded = false
        PageWords.install(in: webView)
        webView.loadFileURL(readerDirectory.appendingPathComponent("reader.html"), allowingReadAccessTo: readAccess)
    }

    // MARK: JS API

    func load(document: PaperDocument, basePath: URL, mode: String, fontSize: Int, theme: String, font: String, crumb: [String] = [], marks: String = "[]",
              bookmark: BookmarkLine? = nil) {
        marksJSON = marks
        self.bookmark = bookmark
        guard let data = try? JSONCoding.encoder.encode(document) else { return }
        let json = String(decoding: data, as: UTF8.self)
        var base = basePath.absoluteString
        if !base.hasSuffix("/") { base += "/" }
        let options = "{ basePath: \(jsString(base)), mode: \(jsString(mode)), embedded: true, fontSize: \(fontSize), theme: \(jsString(theme)), font: \(jsString(font)), crumb: \(jsArray(crumb)) }"
        let js = "window.PaperLens.load(\(json), \(options)); window.PaperLens.setMarks(\(marksJSON)); window.PaperLens.setFollowUp(\(followUp));"
            // A paper opens where it was left.
            + " window.PaperLens.setBookmark(\(BookmarkLine.json(bookmark)), \(bookmark?.finished == false));"
        if pageLoaded { run(js) } else { pendingLoad = js }
    }

    func updateParagraphs(_ items: [TranslatedParagraph]) {
        var dict: [String: TranslatedParagraph] = [:]
        for t in items { dict[t.paragraphId] = t }
        guard let data = try? JSONCoding.encoder.encode(dict) else { return }
        run("window.PaperLens.updateParagraphs(\(String(decoding: data, as: UTF8.self)));")
    }

    func setMode(_ mode: String) { run("window.PaperLens.setMode(\(jsString(mode)));") }
    func setFontSize(_ px: Int) { run("window.PaperLens.setFontSize(\(px));") }
    func setFont(_ font: String) { run("window.PaperLens.setFont(\(jsString(font)));") }
    func setTheme(_ theme: String) { run("window.PaperLens.setTheme(\(jsString(theme)));") }
    func setImagesComing(_ on: Bool) { run("window.PaperLens.setImagesComing(\(on));") }
    func setMarks(_ json: String) { marksJSON = json; run("window.PaperLens.setMarks(\(json));") }
    /// A conversation is open in the panel: the menu at a selection offers to add it there.
    func setFollowUp(_ on: Bool) { followUp = on; run("window.PaperLens.setFollowUp(\(on));") }
    func setBookmark(_ line: BookmarkLine?) {
        guard line != bookmark else { return }
        bookmark = line
        run("window.PaperLens.setBookmark(\(BookmarkLine.json(line)));")
    }
    func bookmarkHere() { run("window.PaperLens.bookmarkHere();") }
    func showBookmark() { run("window.PaperLens.showBookmark();") }
    func setCrumb(_ parts: [String]) { run("window.PaperLens.setCrumb(\(jsArray(parts)));") }
    /// `note` ("memo:<id>"): the words it was made on; nil = the sentences themselves.
    func scrollToSentence(_ paragraphID: String, _ sentenceIDs: [String], note: String? = nil) {
        run("window.PaperLens.scrollToSentence(\(jsString(paragraphID)), \(jsArray(sentenceIDs)), \(jsString(note ?? "")));")
    }
    func rest(_ on: Bool) { webView.rest(on) }
    func scrollToParagraph(_ id: String) { run("window.PaperLens.scrollToParagraph(\(jsString(id)));") }

    private func run(_ js: String) {
        guard pageLoaded else {
            // Something was changed before the page is there: it follows the paper that waits.
            if let waiting = pendingLoad { pendingLoad = waiting + " " + js }
            return
        }
        webView.evaluateJavaScript(js) { _, error in
            if let error { NSLog("reader js error: \(error.localizedDescription)") }
        }
    }

    private func jsArray(_ items: [String]) -> String {
        (try? JSONSerialization.data(withJSONObject: items)).map { String(decoding: $0, as: UTF8.self) } ?? "[]"
    }

    private func jsString(_ s: String) -> String {
        let data = (try? JSONSerialization.data(withJSONObject: [s])) ?? Data()
        let text = String(decoding: data, as: UTF8.self)
        return String(text.dropFirst().dropLast())
    }

    // MARK: Messages from JS

    fileprivate func receive(_ body: Any) {
        guard let dict = body as? [String: Any], let type = dict["type"] as? String else { return }
        switch type {
        case "ready": delegate?.readerDidBecomeReady()
        case "paragraphClick":
            if let id = dict["id"] as? String {
                delegate?.readerDidClickParagraph(id, group: dict["group"] as? String, sentenceID: dict["sid"] as? String)
            }
        case "retry": if let id = dict["id"] as? String { delegate?.readerDidRequestRetry(id) }
        case "topParagraph": if let id = dict["id"] as? String { delegate?.readerTopParagraphChanged(id) }
        case "annotate":
            if let id = dict["id"] as? String, let action = dict["action"] as? String {
                delegate?.readerDidAnnotate(action: action, paragraphID: id, sentenceIDs: dict["sids"] as? [String] ?? [],
                                            quote: dict["quote"] as? String ?? "", pieces: NotePiece.list(dict["pieces"]))
            }
        case "markClick": delegate?.readerDidClickMarks(dict["marks"] as? [String] ?? [])
        case "bookmark": delegate?.readerDidBookmark(dict["id"] as? String)
        case "fetchImages": delegate?.readerDidAskForImages()
        case "openImage":
            if let figure = dict["figure"] as? String, let path = dict["path"] as? String { delegate?.readerDidOpenImage(figure: figure, path: path) }
        default: break
        }
    }

    private final class MessageProxy: NSObject, WKScriptMessageHandler {
        weak var owner: ReaderController?
        func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
            let body = message.body
            Task { @MainActor [weak owner] in owner?.receive(body) }
        }
    }
}

extension ReaderController: WKNavigationDelegate {
    nonisolated func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        Task { @MainActor in
            self.pageLoaded = true
            if let js = self.pendingLoad {
                self.pendingLoad = nil
                self.run(js)
            }
        }
    }

    nonisolated func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                             decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url, url.lastPathComponent != "reader.html" else { decisionHandler(.allow); return }
        // Nothing but its own page is shown here: after anything else no paper could be shown any more.
        // Links open in the default browser. What is dropped on the page becomes a paper, as in the list.
        let clicked = navigationAction.navigationType == .linkActivated
        Task { @MainActor in
            if !clicked { AppStore.shared.addPaper(url.isFileURL ? url.path : url.absoluteString) } else if !url.isFileURL { NSWorkspace.shared.open(url) }
        }
        decisionHandler(.cancel)
    }
}

/// The app's words for a page of its own, in the language of the moment. Before every load of the page.
@MainActor
enum PageWords {
    static func install(in view: WKWebView) {
        let source = UILanguage.pageScript + " document.documentElement.lang = '\(UILanguage.current.rawValue)';"
        let scripts = view.configuration.userContentController
        scripts.removeAllUserScripts()
        scripts.addUserScript(WKUserScript(source: source, injectionTime: .atDocumentStart, forMainFrameOnly: true))
    }
}

struct ReaderView: NSViewRepresentable {
    let controller: ReaderController

    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ nsView: WKWebView, context: Context) {}
}
