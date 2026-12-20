public import Foundation

/// Errors surfaced when an in-process Basalt local model cannot be located or executed.
public enum BasaltProviderError: Error, LocalizedError, Sendable {
    case noModelFound(requested: String?, directory: String)

    public var errorDescription: String? {
        switch self {
            case .noModelFound(let requested, let directory):
                let target = requested.map { " '\($0)'" } ?? ""
                return
                    "No local Basalt model\(target) found. Configure `basalt.models` in ~/.config/ask/config.json or place a .gguf / MLX model in \(directory)."
        }
    }
}
