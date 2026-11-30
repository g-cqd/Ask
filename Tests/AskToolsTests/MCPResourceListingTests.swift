import AemiMCP
import Testing

@testable import AskTools

/// What the model reads of a server's resources: one line each, a long description cut, at most ``MCPResourceListing/maximum``.
@Suite("A resource listing is one short line per resource")
struct MCPResourceListingTests {
    private func listing(describing description: String?) -> String {
        MCPResourceListing.text(
            server: "docs",
            resources: [MCPResource(uri: "docs://a", name: "A", description: description)],
            templates: []
        )
    }

    @Test func `a description of the length allowed is kept whole`() {
        let hundred = String(repeating: "x", count: 100)
        #expect(listing(describing: hundred).hasSuffix(" — \(hundred)"))
    }

    @Test func `a longer description is cut to the length allowed, ending in an ellipsis`() {
        let cut = listing(describing: String(repeating: "x", count: 101))
        #expect(cut.hasSuffix(" — \(String(repeating: "x", count: 99))…"))
        #expect(!cut.contains(String(repeating: "x", count: 100)))
    }

    @Test func `a description spread over lines reads as one line`() {
        #expect(listing(describing: "first\nsecond\r\nthird").hasSuffix(" — first second third"))
    }

    @Test func `no description leaves the line with the uri and the name`() {
        #expect(listing(describing: nil).hasSuffix("- docs://a  A"))
    }

    @Test func `more resources than the model is shown are counted, not listed`() {
        let resources = (0 ..< MCPResourceListing.maximum + 3).map { MCPResource(uri: "docs://\($0)", name: "n\($0)") }
        let text = MCPResourceListing.text(server: "docs", resources: resources, templates: [])
        #expect(text.contains("Resources of docs (\(resources.count)):"))
        #expect(text.contains("3 more, not shown"))
        #expect(
            text.contains("docs://\(MCPResourceListing.maximum - 1)")
                && !text.contains("docs://\(MCPResourceListing.maximum)")
        )
    }
}
