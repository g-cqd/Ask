internal import AskAgentCore
internal import AskTUI
internal import AskTools

extension AgentConversation {
    /// The longest a turn waits for MCP servers; a server that takes longer joins later.
    static let mcpWait = Duration.seconds(10)

    /// The resources `server` lists, for the `@server:` picker (roadmap 0067); none for a name that is no configured server. Typing
    /// `@server:` is asking for them, so servers that wait for their first need are started, as a message would.
    func resourceRows(_ server: String) async -> [ChoiceRow] {
        guard mcp.status.contains(where: { $0.name == server && $0.state != .off }) else { return [] }
        await mcp.connect(waitingAtMost: Self.mcpWait)
        let resources = (await mcp.listedResources(of: server) ?? [])
            .map {
                ChoiceRow(label: "@\(server):\($0.uri)", detail: $0.name, arguments: "@\(server):\($0.uri)")
            }
        // A template is shown whole and puts its fixed part in the input, for the person to finish (`@apple-docs:apple-docs://doc/`).
        let templates = (await mcp.listedTemplates(of: server) ?? [])
            .map {
                ChoiceRow(
                    label: "@\(server):\($0.template)",
                    detail: $0.name + " · template",
                    arguments: "@\(server):" + MCPHub.typedPart(of: $0.template),
                    completes: true
                )
            }
        return resources + templates
    }

    /// Before a turn: connects the MCP servers on their first need and waits for any still connecting, so the request offers their tools
    /// (roadmap 0143). The status bar says so meanwhile. A stopped turn stops waiting; the servers go on connecting.
    func connectMCP(
        update: @Sendable (ConversationUpdate) -> Void,
        noticeUpdate: (@Sendable (ConversationUpdate) -> Void)? = nil
    ) async throws {
        guard mcp.isPending else { return }
        update(.connectingMCP(true))
        let settled = await mcp.connect(waitingAtMost: Self.mcpWait)
        update(.connectingMCP(false))
        if !settled, !Task.isCancelled {
            let names = mcp.pendingServers.joined(separator: ", ")
            let notice = ConversationUpdate.notice(
                "Not waiting longer for \(names): the tools come once connected.",
                isError: false
            )
            if let noticeUpdate { noticeUpdate(notice) } else { update(notice) }
        }
        // As the loop says it, so a stop here is reported like any other: by colour, without a block (roadmap 0142).
        if Task.isCancelled { throw AgentError.cancelled }
    }
}
