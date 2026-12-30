import Testing

@testable import AskTUI

@Suite("SlashCommand.echoes distinguishes note/idea ids from new note text")
struct SlashCommandEchoesTests {
    @Test func `notes and ideas echo only when adding, not when showing an ASCII note or idea id`() {
        let notes = SlashCommand(name: "notes", summary: "Notes")
        let ideas = SlashCommand(name: "ideas", summary: "Ideas")
        let show = SlashCommand(name: "notes:show", summary: "Show note")
        // Empty suffix, non-ASCII Arabic-Indic digit, and ASCII non-digit all echo as new note text.
        #expect(notes.echoes(arguments: "n") == true)
        #expect(notes.echoes(arguments: "n١") == true)
        #expect(notes.echoes(arguments: "n1a") == true)
        #expect(ideas.echoes(arguments: "i") == true)
        #expect(ideas.echoes(arguments: "i٢") == true)
        #expect(ideas.echoes(arguments: "new idea") == true)
        // Valid ASCII note/idea ids show the item without echoing the command line.
        #expect(notes.echoes(arguments: "n12") == false)
        #expect(ideas.echoes(arguments: "i3") == false)
        #expect(show.echoes(arguments: "n1") == false)
    }
}
