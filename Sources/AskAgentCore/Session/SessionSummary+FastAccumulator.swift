internal import AemiJSON
internal import Foundation

extension SessionSummary {
    private static let leafMarker = Array(#""type":"leaf""#.utf8)
    private static let threadMarker = Array(#""type":"thread""#.utf8)
    private static let userMarker = Array(#""kind":"user""#.utf8)
    private static let responseSkipMarker = Array(#""payload":{"blocks":["#.utf8)
    private static let toolResultSkipMarker = Array(#""payload":{"callID":""#.utf8)
    private static let idPrefix = Array(#"{"id":""#.utf8)

    private struct RecordProbe: Decodable {
        let type: String
        let version: Int?
        let id: String?
    }

    private struct ThreadProbe: Decodable {
        let type: String
        let id: String
        let event: String
        let title: String?
    }

    private struct UserEntryProbe: Decodable {
        struct Payload: Decodable {
            let kind: String
            let text: String?
        }
        let id: String
        let parent: String?
        let type: String
        let payload: Payload
    }

    struct IncrementalState: Sendable {
        var lastEntryID: String?
        var firstPrompt: String?
        var name: String?
        var prompts: Int
        var isThread: Bool
    }

    struct FastAccumulator {
        var sawHeader = false
        var sawCheckout = false
        var lastEntryID: String?
        var firstPrompt: String?
        var name: String?
        var prompts = 0
        var isThread = false

        init() {}

        init(resuming state: IncrementalState) {
            self.sawHeader = true
            self.lastEntryID = state.lastEntryID
            self.firstPrompt = state.firstPrompt
            self.name = state.name
            self.prompts = state.prompts
            self.isThread = state.isThread
        }

        mutating func process(line: ArraySlice<UInt8>) -> Bool {
            guard !line.isEmpty else { return true }
            if !sawHeader { return parseHeader(line) }
            // Fast O(1) skip for canonical response and tool-result entries (99%+ of bytes in large sessions).
            if let id = SessionSummary.leadingEntryID(in: line) {
                let head = line.prefix(256)
                if SessionSummary.containsBytes(SessionSummary.responseSkipMarker, in: head)
                    || SessionSummary.containsBytes(SessionSummary.toolResultSkipMarker, in: head)
                {
                    lastEntryID = id
                    return true
                }
            }
            if line.count <= 512, SessionSummary.containsBytes(SessionSummary.leafMarker, in: line),
                let leaf = try? AemiJSON.JSONDecoder().decode(RecordProbe.self, from: Array(line)),
                leaf.type == "leaf"
            {
                if leaf.id != lastEntryID {
                    sawCheckout = true
                    return false
                }
                return true
            }
            if SessionSummary.containsBytes(SessionSummary.threadMarker, in: line),
                let thread = try? AemiJSON.JSONDecoder().decode(ThreadProbe.self, from: Array(line)),
                thread.type == "thread"
            {
                recordThread(thread)
                return true
            }
            if SessionSummary.containsBytes(SessionSummary.userMarker, in: line),
                let entry = try? AemiJSON.JSONDecoder().decode(UserEntryProbe.self, from: Array(line)),
                entry.type == "entry", entry.payload.kind == "user"
            {
                return recordUser(entry)
            }
            if let id = SessionSummary.leadingEntryID(in: line) { lastEntryID = id }
            return true
        }

        private mutating func parseHeader(_ line: ArraySlice<UInt8>) -> Bool {
            guard let header = try? AemiJSON.JSONDecoder().decode(RecordProbe.self, from: Array(line)),
                header.type == "session",
                let version = header.version, version >= 1, version <= SessionLog.formatVersion
            else { return false }
            sawHeader = true
            return true
        }

        private mutating func recordThread(_ thread: ThreadProbe) {
            if thread.event == ThreadRecord.Event.identity.rawValue {
                isThread = true
            } else if thread.event == ThreadRecord.Event.renamed.rawValue,
                thread.id == ThreadRecord.conversation,
                let title = thread.title
            {
                name = title
            }
        }

        private mutating func recordUser(_ entry: UserEntryProbe) -> Bool {
            if entry.parent != lastEntryID {
                sawCheckout = true
                return false
            }
            lastEntryID = entry.id
            if let text = entry.payload.text, let person = PersonPrompt.extract(from: text) {
                if firstPrompt == nil { firstPrompt = SkillInvocation.shown(person) }
                prompts += 1
            }
            return true
        }

        func finish() -> (summary: SessionSummary, state: IncrementalState)? {
            guard sawHeader, !sawCheckout else { return nil }
            let summary = SessionSummary(
                firstPrompt: firstPrompt,
                name: name,
                prompts: prompts,
                isLocked: false,
                isThread: isThread
            )
            let state = IncrementalState(
                lastEntryID: lastEntryID,
                firstPrompt: firstPrompt,
                name: name,
                prompts: prompts,
                isThread: isThread
            )
            return (summary, state)
        }
    }

    static func leadingEntryID(in line: ArraySlice<UInt8>) -> String? {
        guard line.count > idPrefix.count, line.prefix(idPrefix.count).elementsEqual(idPrefix) else { return nil }
        let start = line.index(line.startIndex, offsetBy: idPrefix.count)
        let cap = line.index(
            start,
            offsetBy: min(SessionTree.maximumIdentifierBytes, line.distance(from: start, to: line.endIndex))
        )
        guard let endQuote = line[start ..< cap].firstIndex(of: 0x22) else { return nil }
        return String(decoding: line[start ..< endQuote], as: UTF8.self)
    }
}
