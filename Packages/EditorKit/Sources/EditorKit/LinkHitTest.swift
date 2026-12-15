import Foundation
import MarkdownKit

/// Which web link, if any, a character index falls inside, for the editor's
/// right-click "Open Link" (Source and Live alike).
///
/// Markdown links and `<autolinks>` come from the style parse the editor
/// already holds; a bare URL is found with `NSDataDetector` in the clicked
/// paragraph only. Code is literal text, so nothing inside an inline code
/// span or a code block counts as a link. Only `http`, `https` and `mailto`
/// open: a note's text must not launch apps or local files from a menu item.
public enum LinkHitTest {
    public static let openableSchemes: Set<String> = ["http", "https", "mailto"]

    /// `styled` must be the style ranges of `text` itself (the editor's
    /// last parse), in the same UTF-16 coordinates as `index`.
    public static func url(at index: Int, in text: String, styled: [StyledRange]) -> URL? {
        let ns = text as NSString
        guard index >= 0, index <= ns.length else { return nil }
        let inCode = styled.contains { styledRange in
            guard NSLocationInRange(index, styledRange.range) else { return false }
            if case .inlineCode = styledRange.kind {
                return true
            }
            if case .codeBlock = styledRange.kind {
                return true
            }
            return false
        }
        if inCode {
            return nil
        }
        let links: [(range: NSRange, destination: String?)] = styled.compactMap { styledRange in
            guard case let .link(destination) = styledRange.kind,
                  NSLocationInRange(index, styledRange.range) else { return nil }
            return (range: styledRange.range, destination: destination)
        }
        // A markdown link decides on its own: a relative or unsupported
        // destination is "no link", not a reason to look for a bare URL
        // in its text.
        if let link = links.min(by: { $0.range.length < $1.range.length }) {
            return link.destination.flatMap(openable)
        }
        return bareURL(at: index, in: ns)
    }

    /// The URL to open for a link destination, or nil when it is relative,
    /// malformed or not an openable scheme. `www.…` gets `https://`.
    static func openable(_ destination: String) -> URL? {
        let trimmed = destination.trimmingCharacters(in: .whitespacesAndNewlines)
        let candidate = trimmed.lowercased().hasPrefix("www.") ? "https://" + trimmed : trimmed
        guard let url = URL(string: candidate),
              let scheme = url.scheme?.lowercased(),
              openableSchemes.contains(scheme)
        else { return nil }
        if scheme != "mailto", url.host?.isEmpty ?? true {
            return nil
        }
        return url
    }

    private static func bareURL(at index: Int, in ns: NSString) -> URL? {
        let paragraph = ns.paragraphRange(for: NSRange(location: index, length: 0))
        guard let detector = try? NSDataDetector(
            types: NSTextCheckingResult.CheckingType.link.rawValue
        ) else { return nil }
        for match in detector.matches(in: ns as String, range: paragraph)
            where NSLocationInRange(index, match.range) {
            return match.url.flatMap { openable($0.absoluteString) }
        }
        return nil
    }
}
