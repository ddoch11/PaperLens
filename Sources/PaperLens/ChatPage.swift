import AppKit
import SwiftUI
import WebKit
import PaperLensCore

/// What the page of the "Agent" tab shows (chat.js).
struct ChatPage: Encodable, Equatable {
    /// Words of the paper that were added to a question.
    struct Quote: Encodable, Equatable {
        var text: String
        var missing: Bool
    }

    struct Item: Encodable, Equatable {
        var id: String
        var user: Bool
        var text: String
        /// "Opus 5.6 · high"
        var label = ""
        var error: String?
        var signIn = false
        var saved = false
        var quotes: [Quote]?
    }

    var id: String
    /// Of the answers: the language of the translation.
    var lang: String?
    var quote: String?
    var missing = false
    var hint: String?
    var messages: [Item] = []
    /// Who is answering right now.
    var busy: String?
}

/// Draws questions and answers: answers are Markdown with formulas, which SwiftUI cannot show.
/// One page for the whole panel; it is kept while the panel is closed.
@MainActor
final class ChatController: NSObject {
    let webView: WKWebView
    /// The place the conversation began with (nil), or the nth one added to a question.
    var onQuote: ((message: String, n: Int)?) -> Void = { _ in }
    var onSave: (String) -> Void = { _ in }
    var onSignIn: (String) -> Void = { _ in }
    private let handler = MessageProxy()
    private var ready = false
    private var page: ChatPage?
    private var text = ""
    private var home: (page: URL, access: URL)?

    override init() {
        let config = WKWebViewConfiguration()
        config.userContentController.add(handler, name: "paperlens")
        config.preferences.setValue(true, forKey: "developerExtrasEnabled")
        webView = WKWebView(frame: .zero, configuration: config)
        super.init()
        handler.owner = self
        webView.navigationDelegate = self
        webView.setValue(false, forKey: "drawsBackground")
    }

    func load(reader: URL) {
        home = (reader.appendingPathComponent("chat.html"), reader)
        reload()
    }

    /// Also after the app's language changed.
    func reload() {
        ready = false
        PageWords.install(in: webView)
        if let home { webView.loadFileURL(home.page, allowingReadAccessTo: home.access) }
    }

    /// `text`: the answer as far as it has arrived.
    func show(_ page: ChatPage, text: String) {
        if page != self.page {
            self.page = page
            send(page)
            self.text = ""
        }
        guard text != self.text else { return }
        self.text = text
        stream(text)
    }

    /// Scrolls to a question of the conversation that is shown, or is about to be.
    func reveal(_ messageID: String) {
        guard let data = try? JSONEncoder().encode([messageID]) else { return }
        run("Chat.reveal(...\(String(decoding: data, as: UTF8.self)))")
    }

    private func send(_ page: ChatPage) {
        // In a fixed order: the page tells by the text of a message whether it changed.
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        guard let data = try? encoder.encode(page) else { return }
        run("Chat.show(\(String(decoding: data, as: UTF8.self)))")
    }

    private func stream(_ text: String) {
        guard let data = try? JSONEncoder().encode([text]) else { return }
        run("Chat.stream(...\(String(decoding: data, as: UTF8.self)))")
    }

    private func run(_ js: String) {
        // What was missed is sent when the page is there.
        guard ready else { return }
        webView.evaluateJavaScript(js + "; true") { _, error in
            if let error { NSLog("chat js error: %@", String(describing: error)) }
        }
    }

    fileprivate func receive(_ body: Any) {
        guard let message = body as? [String: Any] else { return }
        let id = message["id"] as? String ?? ""
        switch message["type"] as? String {
        case "quote": onQuote((message["at"] as? NSNumber).map { (id, $0.intValue) })
        case "save": onSave(id)
        case "signIn": onSignIn(id)
        case "open":
            if let url = (message["url"] as? String).flatMap(URL.init(string:)), OutsideLink.opens(url) { NSWorkspace.shared.open(url) }
        default: break
        }
    }

    private final class MessageProxy: NSObject, WKScriptMessageHandler {
        weak var owner: ChatController?
        func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) {
            let body = message.body
            MainActor.assumeIsolated { owner?.receive(body) }
        }
    }
}

extension ChatController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        ready = true
        if let page { send(page) }
        if !text.isEmpty { stream(text) }
    }

    /// Nothing but the page itself is ever opened here.
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        action.request.url?.path == home?.page.path && action.request.url?.isFileURL == true ? .allow : .cancel
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) { reload() }
}

struct ChatPageView: NSViewRepresentable {
    let controller: ChatController
    let page: ChatPage
    let text: String

    func makeNSView(context: Context) -> WKWebView { controller.webView }
    func updateNSView(_ view: WKWebView, context: Context) { controller.show(page, text: text) }
}
