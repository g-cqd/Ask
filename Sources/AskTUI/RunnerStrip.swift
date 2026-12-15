internal import TerminalKitStyle
internal import TerminalKitText

/// The strip's rows as drawn, and which runner each row is, so the frame can tell a click what it landed on.
struct RunnerStrip {
    var lines: [ScreenComposer.Line] = []
    var ids: [String] = []

    /// The id of the row that goes back to the main conversation, first while a runner's lane is shown (roadmap 0175).
    static let mainID = "\u{1}main"

    /// - Parameters:
    ///   - state: what the screen holds: the tree, the collapsed parents and the selection.
    ///   - available: the most rows it may take.
    ///   - columns: the width it is drawn in, which bounds the indentation.
    ///   - limit: the most rows it draws; the strip takes five, the sidebar every row it has.
    ///   - requiresOpen: whether the strip's own open state decides; the sidebar has its own.
    init(_ state: ScreenState, available: Int, columns: Int, capacity limit: Int = 5, requiresOpen: Bool = true) {
        // In a lane the list is the way back, so it shows whether or not it was open.
        let inLane = state.lane != nil
        guard state.runnersOpen || !requiresOpen || inLane, !state.runners.isEmpty || inLane, available > 0 else {
            return
        }
        // One list at a time (the owner, 2026-11-04): while the sidebar is shown, it is the list, and the way back from a lane.
        if requiresOpen, Sidebar.isShown(state, columns: columns) { return }
        // With a thread, the sidebar's tree: main, its threads, their jobs, then the other jobs. With only jobs, a flat list.
        if state.listsThreads {
            let entries = SidebarEntries(state, columns: columns, gap: false, hidingMerged: true).entries
            for entry in Sidebar.window(entries, rows: Swift.min(limit, available), selected: state.stripSelection) {
                lines.append(ScreenComposer.Line(text: entry.text, style: entry.style))
                ids.append(entry.id)
            }
            return
        }
        if inLane {
            let fitted = ScreenComposer.ellipsized("main  back to the conversation", cells: columns)
            lines.append(ScreenComposer.Line(text: fitted.shown + fitted.mark, style: Style(dim: true)))
            ids.append(Self.mainID)
        }
        let rows = state.listedRows(hidingMerged: true)
        let capacity = Swift.min(limit, available) - (inLane ? 1 : 0)
        guard capacity > 0, !rows.isEmpty else { return }
        let shown = rows.count > capacity ? capacity - 1 : rows.count
        // The selected row stays in the window.
        let selected = rows.firstIndex { $0.row.runner.id == state.stripSelection }
        let first = selected.map { Swift.max(0, Swift.min($0 - shown + 1, rows.count - shown)) } ?? 0
        for item in rows[first ..< first + shown] {
            let runner = item.row.runner
            let indent = String(repeating: "  ", count: Swift.min(item.row.depth, Swift.max(0, columns / 2)))
            let hasLiveClock = state.runnerProgress[runner.id] != nil
            let stateBadge: String =
                switch runner.state {
                    case .running where hasLiveClock: ""
                    case .done: " · ✓"
                    case .failed: " · ✗"
                    case .stopped: " · ⊘"
                    default: " · " + runner.state.rawValue
                }
            var text = indent + runner.name + "  " + runner.detail.replacing("\n", with: " ") + stateBadge
            if item.hidden > 0 { text += " · \(item.hidden) hidden" }
            if let progress = state.runnerProgress[runner.id] {
                let duration = progress.duration(localized: state.blocks.localizedDurations)
                let suffix = [duration, progress.indicator].compactMap { $0 }.joined(separator: " · ")
                text = Self.trailing(suffix, after: text, columns: columns)
            } else {
                let fitted = ScreenComposer.ellipsized(text, cells: columns)
                text = fitted.shown + fitted.mark
            }
            let chosen = runner.id == state.stripSelection
            lines.append(ScreenComposer.Line(text: text, style: chosen ? Style(bold: true) : Style(dim: true)))
            ids.append(runner.id)
        }
        if shown < rows.count {
            lines.append(ScreenComposer.Line(text: "… \(rows.count - shown) more", style: Style(dim: true)))
        }
    }

    /// Metadata keeps its right edge on narrow screens; text yields first and ends with `…` when cut (roadmap 0100), with the same gap as
    /// block headers.
    private static func trailing(_ metadata: String, after text: String, columns: Int) -> String {
        guard columns > 0 else { return "" }
        let gap = ScreenComposer.headerGap
        let suffix =
            UnicodeWidth.displayWidth(of: metadata) + gap + 1 <= columns ? metadata : String(metadata.suffix(1))
        let suffixWidth = UnicodeWidth.displayWidth(of: suffix)
        let fitted = ScreenComposer.ellipsized(text, cells: Swift.max(0, columns - suffixWidth - gap))
        let spaces = Swift.max(0, columns - fitted.cells - suffixWidth)
        return fitted.shown + fitted.mark + String(repeating: " ", count: spaces) + suffix
    }
}
