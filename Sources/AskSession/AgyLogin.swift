internal import AskAI
internal import Foundation

/// The verified Antigravity OAuth client secret: prefers the obfuscated bundled secret decoded at runtime, falling back
/// to scanning an installed `agy` binary only if Google rejects the bundled value.
func resolvedClientSecret(transport: any HTTPTransport) async throws -> String {
    try await AgyClientSecret.resolve(transport: transport) {
        AgyBinary.locate(environment: LaunchEnvironment.values, home: NSHomeDirectory()) { candidate in
            var isDirectory: ObjCBool = false
            return FileManager.default.fileExists(atPath: candidate, isDirectory: &isDirectory)
                && !isDirectory.boolValue
        }
    }
}
