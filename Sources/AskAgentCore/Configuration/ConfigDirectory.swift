internal import AemiIO
public import Foundation

/// Where ask keeps its user-wide files: `$XDG_CONFIG_HOME/ask`, else `~/.config/ask`.
public enum ConfigDirectory {
    /// The directory path for `environment` and `home`.
    public static func path(
        environment: [String: String] = ProcessInfo.processInfo.environment,
        home: String = NSHomeDirectory()
    ) -> String {
        XDGDirectories.configDirectory(app: "ask", environment: environment, home: home)
    }
}
