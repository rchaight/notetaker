@testable import EditorKit
import Foundation
import MarkdownKit
import Testing

struct LinkHitTestTests {
    private func url(at needle: String, offset: Int = 1, in text: String) -> URL? {
        let index = (text as NSString).range(of: needle).location + offset
        return LinkHitTest.url(at: index, in: text, styled: MarkdownStyler.styleRanges(in: text))
    }

    @Test func markdownLinkTextOpensItsDestination() {
        let text = "read [the docs](https://example.com/docs) today"
        #expect(url(at: "the docs", in: text)?.absoluteString == "https://example.com/docs")
    }

    @Test func markdownLinkDestinationPartAlsoCounts() {
        let text = "read [the docs](https://example.com/docs) today"
        #expect(url(at: "example.com", in: text)?.absoluteString == "https://example.com/docs")
        #expect(url(at: "[the", offset: 0, in: text)?.absoluteString == "https://example.com/docs")
    }

    @Test func autolinkOpens() {
        let text = "see <https://example.org/a?b=1> please"
        #expect(url(at: "example.org", in: text)?.absoluteString == "https://example.org/a?b=1")
    }

    @Test func bareURLOpens() {
        let text = "Agenda at https://example.net/agenda for Friday"
        #expect(url(at: "example.net", in: text)?.absoluteString == "https://example.net/agenda")
    }

    @Test func mailtoOpens() {
        let text = "write [me](mailto:someone@example.com)"
        #expect(url(at: "me]", offset: 0, in: text)?.absoluteString == "mailto:someone@example.com")
    }

    @Test func plainTextIsNotALink() {
        let text = "read [the docs](https://example.com/docs) today"
        #expect(url(at: "today", in: text) == nil)
        #expect(url(at: "read", in: text) == nil)
    }

    @Test func codeIsNeverALink() {
        let inline = "run `curl https://example.com/x` now"
        #expect(url(at: "example.com", in: inline) == nil)
        let block = "```\nhttps://example.com/y\n```\n"
        #expect(url(at: "example.com", in: block) == nil)
    }

    @Test func unsafeOrRelativeDestinationsDoNotOpen() {
        #expect(url(at: "app", in: "[app](file:///Applications/Calculator.app)") == nil)
        #expect(url(at: "js", in: "[js](javascript:alert(1))") == nil)
        #expect(url(at: "note", in: "[note](Folder/Other%20Note.md)") == nil)
        #expect(url(at: "custom", in: "[custom](someapp://do-something)") == nil)
    }

    @Test func schemeLessWordsAreNotLinks() {
        #expect(url(at: "README", in: "see README.md for setup") == nil)
        #expect(url(at: "example", in: "ask example.com about it") == nil)
        #expect(url(at: "www", in: "go to www.example.com today")?.absoluteString.hasSuffix("www.example.com") == true)
    }

    @Test func bareEmailOpensAsMailto() {
        #expect(url(at: "someone", in: "mail someone@example.com today")?.scheme == "mailto")
    }

    @Test func wwwDestinationGetsHTTPS() {
        #expect(LinkHitTest.openable("www.example.com")?.absoluteString == "https://www.example.com")
        #expect(LinkHitTest.openable("  https://example.com  ")?.absoluteString == "https://example.com")
        #expect(LinkHitTest.openable("https://") == nil)
    }

    @Test func outOfRangeIndexIsNil() {
        let text = "https://example.com"
        let styled = MarkdownStyler.styleRanges(in: text)
        #expect(LinkHitTest.url(at: -1, in: text, styled: styled) == nil)
        #expect(LinkHitTest.url(at: 999, in: text, styled: styled) == nil)
    }
}
