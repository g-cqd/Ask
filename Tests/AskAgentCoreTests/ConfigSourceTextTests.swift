import Testing

@testable import AskAgentCore

/// `ConfigSourceText` finds line starts, indentation, significant bytes and leading comments over raw UTF-8 bytes so
/// `/config` can edit one setting while preserving formatting and JSON5 comments.
@Suite("ConfigSourceText locates significant bytes, line ends and leading comments")
struct ConfigSourceTextTests {
    private func text(_ raw: String) -> ConfigSourceText { ConfigSourceText(bytes: Array(raw.utf8)) }

    @Test func `significant skips every kind of ASCII whitespace and stops at the first payload byte`() {
        #expect(text("  x").significant(from: 0) == 2)
        #expect(text("\tx").significant(from: 0) == 1)
        #expect(text("\nx").significant(from: 0) == 1)
        #expect(text("\rx").significant(from: 0) == 1)
        #expect(text(" \t\r\nx").significant(from: 0) == 4)
        #expect(text("   ").significant(from: 0) == 3)
        // A non-slash byte followed by `/` or `*` must not be mistaken for a comment opener.
        #expect(text("a/b").significant(from: 0) == 0)
        #expect(text("a*b").significant(from: 0) == 0)
        // A lone slash at EOF or before another character is itself significant.
        #expect(text("/").significant(from: 0) == 0)
        #expect(text("/x").significant(from: 0) == 0)
    }

    @Test func `significant skips line and block comments including embedded stars, slashes and EOF`() {
        #expect(text("// comment\nx").significant(from: 0) == 11)
        #expect(text("// comment at eof").significant(from: 0) == 17)
        #expect(text("/* a * b / c */x").significant(from: 0) == 15)
        #expect(text("/* unclosed").significant(from: 0) == 11)
        #expect(text("  // one\n  /* two */\n  z").significant(from: 0) == 23)
    }

    @Test func `restOfLineEnd accepts trailing whitespace, line comments, CRLF and EOF, and rejects other text`() {
        #expect(text("  \r\nnext").restOfLineEnd(from: 0) == 4)
        #expect(text("\t// note\r\nnext").restOfLineEnd(from: 0) == 10)
        #expect(text("  ").restOfLineEnd(from: 0) == 2)
        #expect(text("  x\n").restOfLineEnd(from: 0) == nil)
    }

    @Test func `commentLinesAbove collects indented line and single-line block comments and stops at partial ones`() {
        #expect(text("key").commentLinesAbove(0) == 0)

        let lineComment = "other\n \t// note\nkey"
        let lineStart = lineComment.utf8.count - 3
        #expect(text(lineComment).commentLinesAbove(lineStart) == 6)

        let blockComment = "other\n  /* note */\r\nkey"
        let blockStart = blockComment.utf8.count - 3
        #expect(text(blockComment).commentLinesAbove(blockStart) == 6)

        let openOnly = "/* still open\nkey"
        let openStart = openOnly.utf8.count - 3
        #expect(text(openOnly).commentLinesAbove(openStart) == openStart)

        let closeOnly = "just closed */\nkey"
        let closeStart = closeOnly.utf8.count - 3
        #expect(text(closeOnly).commentLinesAbove(closeStart) == closeStart)
    }
}
