internal import TerminalKitInput
internal import TerminalKitMarkdown
internal import TerminalKitRender
internal import TerminalKitStyle
internal import Testing

@testable import AskTUI

/// Markdown colour in the input while typing (roadmap 0085 proposal 4, 0151): colour only, every character stays as typed, markers dimmed,
/// and with `ui.markdown` off the input is drawn as before.
@Suite("The draft is coloured as Markdown, and stays as typed")
struct InputMarkdownTests {
    private static let theme = MarkdownTheme.standard

    /// The style each character of `text` gets, by character offset; nil for a character drawn as plain text.
    private static func styles(_ text: String) -> [Style?] {
        var result = [Style?](repeating: nil, count: text.count)
        for span in InputMarkdown.spans(of: text) {
            for offset in span.characters { result[offset] = span.style }
        }
        return result
    }

    @Test func `emphasis, strong and code take their styles, and their markers are dimmed`() {
        let text = "a **b** _c_ `d`"
        let styles = Self.styles(text)
        #expect(styles[0] == nil, "plain text is plain")
        #expect(styles[2] == InputMarkdown.markerStyle && styles[3] == InputMarkdown.markerStyle, "the ** markers")
        #expect(styles[4]?.bold == true, "b is strong")
        #expect(styles[9]?.italic == true, "c is emphasis")
        #expect(styles[13] == Self.theme.code, "d is code")
        #expect(styles[12] == InputMarkdown.markerStyle && styles[14] == InputMarkdown.markerStyle, "the backticks")
    }

    @Test func `an ATX heading is coloured as a heading, its hashes dimmed`() {
        let styles = Self.styles("# Title")
        #expect(styles[0] == InputMarkdown.markerStyle)
        #expect(styles[2] == Self.theme.headings[0])
    }

    @Test func `a setext heading is not coloured, since its meaning comes from the line below`() {
        let styles = Self.styles("Title\n===")
        #expect(styles[0] == nil)
    }

    @Test func `a link's text is a link and its target is dimmed`() {
        let text = "[docs](https://x.y)"
        let styles = Self.styles(text)
        #expect(styles[1] == Self.theme.link)
        #expect(styles[8] == Self.theme.linkTarget)
    }

    @Test func `a fence's lines are code, the fence itself dimmed`() {
        let text = "```swift\nlet a = 1\n```"
        let styles = Self.styles(text)
        #expect(styles[0] == InputMarkdown.markerStyle)
        #expect(styles[9] == Self.theme.code, "the code line")
    }

    @Test func `plain prose has no spans, so it costs nothing to draw`() {
        #expect(InputMarkdown.spans(of: "just some words").isEmpty)
    }

    /// A long draft is parsed only around the rows shown (the cost of a keystroke is the window's, not the draft's): what it colours
    /// there must be what parsing the whole draft colours there, across fences, lists, quotes and headings.
    @Test(arguments: [0, 7, 11, 12, 21, 29, 40, 133, 268, 399, 649, 811, 1_200, 1_487])
    func `a window of a long draft is coloured as the whole draft colours it`(firstLine: Int) {
        let pieces = [
            "# Title", "Some **bold** text and `code`.", "", "- one", "- two **x**", "", "  continued item text", "",
            "```swift", "let a = \"**not bold**\"", "", "# not a heading", "```", "", "> quoted _it_", "", "plain line",
            "~~~", "inside", "~~~", "", "    indented code **no**", "", "1. first", "2. [link](https://x.y)", "",
            "- item", "", "    **deep** continuation", "    **more** continuation", ""
        ]
        let lines = (0 ..< 1_500).map { pieces[$0 % pieces.count] }
        let text = lines.joined(separator: "\n")
        #expect(text.utf8.count > InputMarkdown.wholeParseBytes, "the draft must be long enough to be parsed by window")
        let starts = lines.reduce(into: [0]) { $0.append($0.last! + $1.count + 1) }
        let visible = starts[firstLine] ..< starts[Swift.min(firstLine + 12, lines.count)]
        let full = InputMarkdown.spans(of: text).flatMap { span in span.characters.map { ($0, span.style) } }
            .filter { visible.contains($0.0) }
        let windowed = InputMarkdown.spans(of: text, visible: visible)
            .flatMap { span in span.characters.map { ($0, span.style) } }
            .filter { visible.contains($0.0) }
        #expect(
            windowed.map(\.0) == full.map(\.0) && windowed.map(\.1) == full.map(\.1),
            "lines \(firstLine) to \(firstLine + 12)"
        )
    }

    private static let accented = [
        "# Café", "Un **gras** et `code` 🙂.", "", "- un", "- deux **é**", "", "```", "**pas gras** 漢字", "```", "",
        "> cité _é_", "", "ligne 🇫🇷 simple", ""
    ]
    private static let crlf = [
        "# Title\r", "Some **bold** and `code`.\r", "\r", "- one\r", "- two **x**", "", "```", "**not bold**", "```",
        "",
        "> quoted _it_\r", "", "plain line", ""
    ]

    /// The same with characters of several bytes, then with CRLF line endings, before the window: there a character offset is not a
    /// byte offset. Each draft has one of the two only, so neither hides the other.
    @Test(arguments: [13, 268, 811, 1_487], [accented, crlf])
    func `a window of a long draft with accents or CRLF is coloured as the whole draft colours it`(
        firstLine: Int,
        pieces: [String]
    ) {
        let lines = (0 ..< 1_500).map { pieces[$0 % pieces.count] }
        let text = lines.joined(separator: "\n")
        // Character offsets of the joined text: a line ending in \r and the line feed after it are one character.
        let starts = lines.reduce(into: [0]) { $0.append($0.last! + $1.count + ($1.hasSuffix("\r") ? 0 : 1)) }
        let visible = starts[firstLine] ..< starts[Swift.min(firstLine + 12, lines.count)]
        let full = InputMarkdown.spans(of: text).flatMap { span in span.characters.map { ($0, span.style) } }
            .filter { visible.contains($0.0) }
        let windowed = InputMarkdown.spans(of: text, visible: visible)
            .flatMap { span in span.characters.map { ($0, span.style) } }
            .filter { visible.contains($0.0) }
        #expect(!full.isEmpty, "the window holds marks to compare")
        #expect(windowed.map(\.0) == full.map(\.0) && windowed.map(\.1) == full.map(\.1), "lines \(firstLine)")
    }

    @Test func `the screen draws the draft exactly as typed, with the marks coloured`() {
        var rig = PointerRig(options: ScreenOptions(prompt: "ask> ", tint: false, separator: false, padding: false))
        _ = rig.controller.handle(.paste("say **hi**"), pageRows: 10)
        rig.draw()
        guard let row = (0 ..< rig.buffer.rows).first(where: { rig.text(row: $0) == "ask> say **hi**" }) else {
            Issue.record("\((0 ..< rig.buffer.rows).map { rig.text(row: $0) })")
            return
        }
        #expect(rig.buffer[row, 11].style.bold, "h of hi is bold")
        #expect(rig.buffer[row, 9].style.dim, "the first * is dimmed")
        #expect(!rig.buffer[row, 5].style.bold, "say is plain")
    }

    @Test func `with Markdown off the draft is plain`() {
        var rig = PointerRig(
            options: ScreenOptions(markdown: false, prompt: "ask> ", tint: false, separator: false, padding: false)
        )
        _ = rig.controller.handle(.paste("say **hi**"), pageRows: 10)
        rig.draw()
        let row = (0 ..< rig.buffer.rows).first { rig.text(row: $0) == "ask> say **hi**" }
        #expect(row.map { !rig.buffer[$0, 11].style.bold && !rig.buffer[$0, 9].style.dim } == true)
    }

    @Test func `a window skips earlier blocks, even after whitespace-only blank lines, and finishes its last line`() {
        let padding = Array(repeating: "Some **early** line.\n  \t\n", count: 420).joined()
        let tail = "Tail **visible** end"
        let text = padding + tail
        #expect(text.utf8.count > InputMarkdown.wholeParseBytes)
        // End the visible range mid-word inside `**visible**`: the window must still extend to the end of that line.
        let tailStart = padding.count
        let visible = tailStart ..< (tailStart + 10)
        let spans = InputMarkdown.spans(of: text, visible: visible)
        #expect(
            spans.allSatisfy { $0.characters.lowerBound > padding.count - 50 },
            "earlier blocks must not be re-parsed"
        )
        let boldOffset = tailStart + 7  // `v` in `**visible**`
        #expect(spans.contains { $0.characters.contains(boldOffset) && $0.style.bold })
    }

    @Test func `the window handles all-multibyte, all-CR, and out-of-bounds visible offsets`() {
        // Every byte before the window is >= 0x80, so a broken ASCII fast-path would index by bytes instead of characters.
        let nonASCIIPrefix = String(repeating: "é", count: 4_500) + "\n\n"
        let nonASCIIText = nonASCIIPrefix + "**ok**"
        #expect(nonASCIIText.utf8.count > InputMarkdown.wholeParseBytes)
        let nonASCIIStart = nonASCIIPrefix.count
        let nonASCIISpans = InputMarkdown.spans(of: nonASCIIText, visible: nonASCIIStart ..< nonASCIIText.count)
        #expect(nonASCIISpans.contains { $0.characters.contains(nonASCIIStart + 2) && $0.style.bold })

        // Every byte before `\n` is `\r` (0x0D), and the final `\r\n` is one grapheme cluster (2 bytes, 1 character).
        let crPrefix = String(repeating: "\r", count: 8_200) + "\n"
        let crText = crPrefix + "**ok**"
        #expect(crText.utf8.count > InputMarkdown.wholeParseBytes)
        let crStart = crPrefix.count  // 8_200 characters, 8_201 UTF-8 bytes
        let crSpans = InputMarkdown.spans(of: crText, visible: crStart ..< crText.count)
        #expect(crSpans.contains { $0.characters.contains(crStart + 2) && $0.style.bold })

        // A visible range past the end of a pure-ASCII draft must not crash (guards `offset <= bytes.count`).
        let asciiText = String(repeating: "plain line\n", count: 800)
        #expect(asciiText.utf8.count > InputMarkdown.wholeParseBytes)
        let pastEnd = (asciiText.count + 20) ..< (asciiText.count + 30)
        _ = InputMarkdown.spans(of: asciiText, visible: pastEnd)
    }

    @Test func `indented fences and mismatched or trailing-text closing lines keep the fence open across the window`()
        throws
    {
        let padding = String(repeating: "plain line\n\n", count: 750)
        // Each case has a non-indented line (`inside`) after a blank line and BEFORE `**not bold**`, so if the fence
        // failed to open or closed too early, `restart` would jump to `inside` and parse `**not bold**` as bold.
        let cases: [(name: String, block: String)] = [
            ("indented fence", "  ```\ncode\n\ninside\n**not bold**\n  ```"),
            ("tilde inside backtick fence", "```\n~~~\n\ninside\n**not bold**\n```"),
            ("shorter closing fence", "````\n```\n\ninside\n**not bold**\n````"),
            ("closing fence with trailing text", "```\n``` swift\n\ninside\n**not bold**\n```")
        ]
        for (name, block) in cases {
            let text = padding + block
            #expect(text.utf8.count > InputMarkdown.wholeParseBytes)
            let target = try #require(text.firstRange(of: "**not bold**"))
            let offset = text.distance(from: text.startIndex, to: target.lowerBound)
            let visible = offset ..< (offset + 12)
            let spans = InputMarkdown.spans(of: text, visible: visible)
            #expect(
                !spans.contains { $0.characters.contains(offset + 2) && $0.style.bold },
                "\(name): **not bold** is inside a fence and must stay code, not bold"
            )
            #expect(
                spans.contains { $0.characters.contains(offset + 2) && $0.style == Self.theme.code },
                "\(name): **not bold** must be styled as code"
            )
        }
    }

    @Test func `a closing fence with trailing spaces and tabs closes the fence so later blocks can restart`() throws {
        let padding = String(repeating: "Some **early** line.\n\n", count: 400)
        let fenced = "```\ncode\n``` \t\n\nafter\n**bold**"
        let text = padding + fenced
        #expect(text.utf8.count > InputMarkdown.wholeParseBytes)
        let afterRange = try #require(text.firstRange(of: "after\n"))
        let afterOffset = text.distance(from: text.startIndex, to: afterRange.lowerBound)
        let boldRange = try #require(text.firstRange(of: "**bold**"))
        let boldOffset = text.distance(from: text.startIndex, to: boldRange.lowerBound)
        let spans = InputMarkdown.spans(of: text, visible: boldOffset ..< text.count)
        #expect(spans.allSatisfy { $0.characters.lowerBound >= afterOffset }, "must restart after the closed fence")
        #expect(spans.contains { $0.characters.contains(boldOffset + 2) && $0.style.bold })
    }
}
