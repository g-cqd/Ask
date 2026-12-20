public import Foundation

/// Vibe CLI request attribution metadata for Mistral Vibe subscription calls (`call_source: vibe_code`,
/// `host_kind: local`, `call_type`, `session_id`, `version`, `os`, `os_version`, `arch`, `terminal_emulator`).
///
/// Uses `ProcessInfo.processInfo.operatingSystemVersion` directly instead of spawning a shell.
public enum MistralVibeAttribution {
    /// Classifies whether a request opens a new user turn (`main_call`) or continues a tool loop (`secondary_call`).
    public static func callType(for messages: [ModelMessage]) -> String {
        guard let last = messages.last else { return "secondary_call" }
        guard last.role == .user else { return "secondary_call" }
        let hasToolResult = last.blocks.contains {
            if case .toolResult = $0 { return true }
            return false
        }
        return hasToolResult ? "secondary_call" : "main_call"
    }

    /// Maps `TERM_PROGRAM` / `WT_SESSION` to Vibe CLI's terminal emulator taxonomy.
    public static func terminalEmulator(environment: [String: String]) -> String {
        if let program = environment["TERM_PROGRAM"] {
            switch program {
                case "ghostty": return "ghostty"
                case "iTerm.app", "iTerm2": return "iterm2"
                case "Apple_Terminal": return "apple_terminal"
                case "vscode", "VSCode": return "vscode"
                case "Cursor": return "cursor"
                case "WezTerm": return "wezterm"
                case "alacritty": return "alacritty"
                case "kitty": return "kitty"
                case "hyper": return "hyper"
                default:
                    if program.lowercased().hasPrefix("jetbrains") { return "jetbrains" }
            }
        }
        if environment["WT_SESSION"] != nil { return "windows_terminal" }
        return "unknown"
    }

    /// macOS product version read in-process without shelling out to `sw_vers`.
    public static var osVersionString: String {
        let v = ProcessInfo.processInfo.operatingSystemVersion
        return "\(v.majorVersion).\(v.minorVersion).\(v.patchVersion)"
    }

    /// Wire architecture label matching Vibe CLI (`arm64` / `x86_64`).
    public static var archString: String {
        #if arch(arm64)
            "arm64"
        #else
            "x86_64"
        #endif
    }

    /// Builds the flat string metadata map attached as `"metadata"` on Vibe completion bodies.
    public static func metadata(
        sessionID: String,
        messages: [ModelMessage],
        version: String,
        environment: [String: String] = ProcessInfo.processInfo.environment,
        osVersion: String = osVersionString
    ) -> [String: String] {
        let safeVersion = version.isPlainVersion ? version : VibeVersions.known
        var fields: [String: String] = [
            "os": "darwin",
            "arch": archString,
            "version": safeVersion,
            "session_id": sessionID,
            "call_type": callType(for: messages),
            "call_source": "vibe_code",
            "host_kind": "local",
            "agent_entrypoint": "cli",
            "client_name": "vibe_client",
            "client_version": safeVersion,
            "terminal_emulator": terminalEmulator(environment: environment)
        ]
        if !osVersion.isEmpty { fields["os_version"] = osVersion }
        return fields
    }
}
