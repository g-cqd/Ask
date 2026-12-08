// @dl:accept -- each section decodes its keys through the one shared walk; the key tables are the data
extension ConfigurationFile {
    /// A project's file may turn skills off and nothing else: a repository must not turn on, enlarge or redirect what the model is told to load.
    static func validateSkills(_ section: SkillsSection?, path: String, isProject: Bool) throws(ConfigurationError) {
        guard let section else { return }
        if let count = section.maxAdvertised, count < 0 {
            throw .outOfRange(path: path, key: "skills.maxListed", reason: "must be 0 or more")
        }
        if let budget = section.listBudget, budget < 0 {
            throw .outOfRange(path: path, key: "skills.listBudget", reason: "must be 0 or more")
        }
        guard isProject else { return }
        if section.enabled == true {
            throw .outOfRange(path: path, key: "skills.enabled", reason: "a project's file may turn skills off, not on")
        }
        for (key, isSet) in [
            ("skills.maxListed", section.maxAdvertised != nil), ("skills.listBudget", section.listBudget != nil),
            ("skills.sources", section.sources != nil)
        ]
        where isSet {
            throw .outOfRange(path: path, key: key, reason: "a project's file may only set skills.enabled to false")
        }
    }
}
