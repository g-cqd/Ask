extension ConfigurationFile {
    /// Counts within range. A project's file may set them too: they only ever limit what runs.
    static func validateThreads(_ section: ThreadsSection?, path: String) throws(ConfigurationError) {
        guard let section else { return }
        if let written = section.questionsAfter, (ThreadsSection.duration(written) ?? nil) == nil {
            throw .outOfRange(
                path: path,
                key: "threads.questionsAfter",
                reason: "takes seconds, minutes or hours, such as \"30s\" or \"2m\""
            )
        }
        if let written = section.mergedShownFor, ThreadsSection.duration(written) == nil {
            throw .outOfRange(
                path: path,
                key: "threads.mergedShownFor",
                reason: "takes minutes, hours or days, such as \"30m\", \"2h\" or \"1d\", or \"always\""
            )
        }
        for (key, value) in [("max", section.max), ("depth", section.depth)] {
            if let value, value != ThreadsSection.noLimit, value < 1 {
                throw .outOfRange(
                    path: path,
                    key: "threads." + key,
                    reason: "must be at least 1, or null for no limit"
                )
            }
        }
    }
}
