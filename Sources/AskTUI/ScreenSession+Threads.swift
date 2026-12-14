extension ScreenSession {
    /// What the person did in a thread's lane (roadmap 0194): a message for the thread, or `/thread` from it.
    static func performThread(
        _ effect: ScreenController.Effect,
        _ conversation: any Conversation,
        _ sink: AsyncStream<ScreenEvent>.Continuation
    ) {
        switch effect {
            case .startThread(let parent, let text):
                Task { await conversation.startThread(text, from: parent) { sink.yield(.update($0)) } }
            case .stopThread(let id): conversation.stopThread(id) { sink.yield(.update($0)) }
            case .renameThread(let id, let title): conversation.renameThread(id, to: title) { sink.yield(.update($0)) }
            case .threadModel(let id, let arguments):
                conversation.threadModel(id, arguments: arguments) { sink.yield(.update($0)) }
            case .threadCommand(let id, let name, let arguments):
                conversation.threadCommand(id, name: name, arguments: arguments) { sink.yield(.update($0)) }
            case .runThreadShell(let id, let command, let sends):
                _ = conversation.threadShell(id, command: command, sends: sends) { sink.yield(.update($0)) }
            case .mergeThread(let id): conversation.mergeThread(id) { sink.yield(.update($0)) }
            default: break
        }
    }
}
