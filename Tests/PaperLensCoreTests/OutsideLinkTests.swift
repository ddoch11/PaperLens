import XCTest
@testable import PaperLensCore

final class OutsideLinkTests: XCTestCase {
    func testOnlyWebAndMailAddressesAreOpened() {
        for link in ["https://arxiv.org/abs/1706.03762", "http://example.com/a?b=c#d", "HTTPS://EXAMPLE.COM/", "mailto:someone@example.com"] {
            XCTAssertTrue(OutsideLink.opens(URL(string: link)!), link)
        }
        // What a page's script can ask for as well: another app by its scheme, a local file, a script.
        for link in ["some-app://new?name=x", "file:///System/Applications/Calculator.app", "FILE:///etc/hosts",
                     "javascript:alert(1)", "data:text/html,x", "about:blank", "ftp://example.com/a.pdf", "tel:123", "/a/b", "a.html"] {
            XCTAssertFalse(OutsideLink.opens(URL(string: link)!), link)
        }
    }

    /// The view that reads a page for import turns down what it cannot load itself; WebKit would hand it to the system.
    func testAPageViewLoadsOnlyWhatItCanShow() {
        for link in ["https://example.com/a", "http://example.com/a", "file:///tmp/page.html", "about:blank", "about:srcdoc", "data:text/html,x", "blob:https://example.com/1"] {
            XCTAssertTrue(OutsideLink.loads(URL(string: link)!), link)
        }
        for link in ["some-app://new?name=x", "mailto:someone@example.com", "tel:123", "itms-apps://example.com/app", "x-apple.systempreferences:"] {
            XCTAssertFalse(OutsideLink.loads(URL(string: link)!), link)
        }
    }

    func testADownloadedFileStaysInItsFolder() {
        let folder = URL(fileURLWithPath: "/tmp/paperlens-download-1", isDirectory: true)
        let names = [
            "https://example.com/papers/plain.pdf": "plain.pdf",
            "https://example.com/papers/Attention%20Is%20All.pdf": "Attention Is All.pdf",
            "https://example.com/a/..%2F..%2Fescaped.pdf": "escaped.pdf",
            "https://example.com/a/%2e%2e%2f%2e%2e%2f.hidden.pdf": "paper.pdf",
            "https://example.com/a/..%2F..%2F..%2F": "paper.pdf",
            "https://example.com/a/..": "paper.pdf",
            "https://example.com/": "paper.pdf",
            "https://example.com": "paper.pdf",
        ]
        for (link, name) in names {
            let got = OutsideLink.fileName(of: URL(string: link)!, or: "paper.pdf")
            XCTAssertEqual(got, name, link)
            XCTAssertEqual(folder.appendingPathComponent(got).standardizedFileURL.deletingLastPathComponent().path, folder.path, link)
        }
    }
}
