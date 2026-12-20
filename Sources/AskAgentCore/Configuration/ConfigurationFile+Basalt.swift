extension ConfigurationFile {
    /// Local Basalt model paths belong to the person's own file only: a project cannot point ask at arbitrary weight files.
    static func validateBasalt(_ section: BasaltSection?, path: String, isProject: Bool) throws(ConfigurationError) {
        guard let section else { return }
        if isProject {
            throw .outOfRange(
                path: path,
                key: "basalt",
                reason: "loads local model files in this process: only your own config file can choose that"
            )
        }
        if let dir = section.modelsDir, !BasaltSection.isValidLocalPath(dir) {
            throw .outOfRange(path: path, key: "basalt.modelsDir", reason: "takes an absolute path or a path under ~/")
        }
        if let models = section.models {
            for (name, raw) in models.sorted(by: { $0.key < $1.key }) {
                guard BasaltSection.isValidModelName(name) else {
                    throw .outOfRange(
                        path: path,
                        key: "basalt.models.\(name)",
                        reason: "model name must not contain slashes, '..' or control characters"
                    )
                }
                guard BasaltSection.isValidLocalPath(raw) else {
                    throw .outOfRange(
                        path: path,
                        key: "basalt.models.\(name)",
                        reason: "takes an absolute path or a path under ~/"
                    )
                }
            }
        }
        if let maxLoaded = section.maxLoadedModels, !(1 ... 8).contains(maxLoaded) {
            throw .outOfRange(path: path, key: "basalt.maxLoadedModels", reason: "must be between 1 and 8")
        }
        if let idle = section.idleUnloadSeconds, idle < 0 {
            throw .outOfRange(path: path, key: "basalt.idleUnloadSeconds", reason: "must be 0 or greater")
        }
    }
}
