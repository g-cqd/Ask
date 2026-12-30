internal import Contracts

extension UsageTotals {
    /// Formats context occupancy `used` against window `limit`, e.g. `25%/200k`. Unknown is not presented as zero.
    public static func formatContextStatus(used: Int?, limit: Int?) -> String {
        guard let limit, limit > 0 else { return "—%/?" }
        let percentage =
            used.flatMap { CheckedFloatCast.toInt(Double($0) / Double(limit) * 100) }.map(String.init) ?? "—"
        return "\(percentage)%/\(windowSize(limit))"
    }

    /// Latest measured context occupancy, e.g. `25%/200k`. Unknown is not presented as zero.
    public func contextStatus(limit: Int?) -> String {
        Self.formatContextStatus(used: contextTokens, limit: limit)
    }
}
