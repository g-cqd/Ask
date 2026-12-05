internal import AemiMarkdown
internal import TerminalKitMarkdown
internal import TerminalKitStyle

/// Markdown colour for the draft: maps `AemiMarkdown.MarkdownSourceHighlighter` byte spans onto character offsets and
/// `TerminalKitStyle.Style` values so editing, cursor movement, and copy are untouched.
enum InputMarkdown {
    static let markerStyle = Style(dim: true)

    struct Span: Equatable {
        /// Character offsets into the draft, the unit the editor's cursor uses.
        var characters: Range<Int>
        var style: Style
    }

    /// The styled stretches of `text`, in order; empty for plain prose.
    /// - Complexity: O(*n*) in the draft's bytes: one highlight pass and one UTF-8 character offset mapping.
    static func spans(of text: String) -> [Span] {
        let bytes = Array(text.utf8)
        let sourceSpans = MarkdownSourceHighlighter.spans(
            of: bytes,
            extensions: ScreenComposer.markdownExtensions
        )
        guard !sourceSpans.isEmpty else { return [] }
        let theme = MarkdownTheme.standard
        let utf8 = text.utf8
        var byteToChar = [Int](repeating: 0, count: utf8.count + 1)
        var charIndex = 0
        var charStart = text.startIndex
        while charStart < text.endIndex {
            let next = text.index(after: charStart)
            let lower = utf8.distance(from: utf8.startIndex, to: charStart)
            let upper = utf8.distance(from: utf8.startIndex, to: next)
            for b in lower ..< upper { byteToChar[b] = charIndex }
            charIndex += 1
            charStart = next
        }
        byteToChar[utf8.count] = charIndex

        var result: [Span] = []
        result.reserveCapacity(sourceSpans.count)
        for span in sourceSpans {
            guard let style = map(span.style, theme: theme) else { continue }
            let lo = byteToChar[span.bytes.lowerBound]
            let hi = byteToChar[span.bytes.upperBound]
            guard lo < hi else { continue }
            if var last = result.last, last.style == style, last.characters.upperBound == lo {
                last.characters = last.characters.lowerBound ..< hi
                result[result.count - 1] = last
            } else {
                result.append(Span(characters: lo ..< hi, style: style))
            }
        }
        return result
    }

    private static func map(_ source: MarkdownSourceStyle, theme: MarkdownTheme) -> Style? {
        var style: Style?
        func add(_ next: Style) {
            guard var current = style else {
                style = next
                return
            }
            if next.bold { current.bold = true }
            if next.italic { current.italic = true }
            if next.strikethrough { current.strikethrough = true }
            if next.underline != current.underline, next.underline != Style().underline {
                current.underline = next.underline
            }
            if next.fg != Style().fg { current.fg = next.fg }
            style = current
        }

        switch source.kind {
            case .code: add(theme.code)
            case .codeLabel: add(theme.codeLabel)
            case .linkTarget: add(theme.linkTarget)
            case .html: add(theme.html)
            case .marker: add(Self.markerStyle)
            case .text: break
        }
        if source.traits.contains(.link) { add(theme.link) }
        if source.traits.contains(.strong) { add(theme.strong) }
        if source.traits.contains(.emphasis) { add(theme.emphasis) }
        if source.traits.contains(.strikethrough) { add(theme.strikethrough) }
        if source.headingLevel > 0 {
            let index = Swift.min(Swift.max(source.headingLevel, 1), theme.headings.count) - 1
            add(theme.headings[index])
        }
        return style
    }
}
