internal import AskAI
internal import AskAgentCore
internal import AskCore
internal import AskTUI
internal import Foundation

/// What a launch takes from the command line, as plain values. The defaults are a bare `ask`: nothing given, the
/// interactive screen in a new session. ``Ask`` builds one from its parsed options; a bare launch builds the default
/// directly, so both run the one implementation below.
package struct LaunchRequest {
    package var budgets = false
    package var prompt: String?
    /// With `prompt`: the run's events as JSON lines on standard output (roadmap 0234).
    package var json = false
    package var model: String?
    package var provider: String?
    package var thinking: String?
    package var maxTurns: Int?
    package var compactAt: String?
    package var noSandbox = false
    package var yes = false
    package var yolo = false
    package var allow: [String] = []
    package var ask: [String] = []
    package var askAlways = false
    package var network: String?
    package var write: [String] = []
    package var read: [String] = []
    package var selfCheck = false
    package var verbose = false
    package var reloadedFrom: String?
    package var reloadStarted: Int?
    package var reloadGrants: String?
    package var reloadedSource: String?
    package var focusThread: String?
    package var selectedProvider: String?
    package var selectedModel: String?
    package var continueLatest = false
    package var resume: String?

    package init() {}

    /// `--write` or `--read` as a setting.
    private static func scope(_ values: [String]) -> PathSetting? {
        switch values.first {
            case nil: nil
            case "workspace" where values.count == 1: .workspace
            case "anywhere" where values.count == 1: .anywhere
            default: .paths(values)
        }
    }

    private var session: SessionChoice {
        if let resume, !resume.isEmpty { return .named(resume) }
        return continueLatest ? .latest : .new
    }

    /// What the command line asks of the configuration.
    private var flags: ConfigurationSource.Flags {
        .init(
            model: model,
            provider: provider,
            maxTurns: maxTurns,
            compactAt: compactAt.flatMap(CompactionThreshold.init(parsing:)),
            thinking: thinking.flatMap(ThinkingLevel.init(rawValue:)),
            noSandbox: noSandbox || yolo,
            approvalFlag: yes || yolo ? .yes : askAlways || ask.contains("all") ? .askAlways : nil,
            approvalAllow: allow,
            approvalAsk: ask.filter { $0 != "all" },
            verbose: verbose,
            network: network.flatMap(SandboxPolicy.Network.init(named:)),
            write: Self.scope(write),
            read: Self.scope(read),
            selected: selectedProvider.flatMap { provider in
                selectedModel.map { ModelSelection(provider: provider, model: $0) }
            }
        )
    }

    package func run() async throws {
        if budgets {
            FileHandle.standardOutput.write(Data(try Budget.reportJSON()))
            return
        }
        var startupNotices: [String] =
            askAlways ? ["--ask-always is now --ask all; ask reads the old name for now."] : []
        let restored =
            selfCheck
            ? nil
            : await session.open(
                in: SessionDirectory(
                    project: FileManager.default.currentDirectoryPath,
                    environment: LaunchEnvironment.values
                ),
                note: { startupNotices.append($0) }
            )
        var source = ConfigurationSource(
            workingDirectory: FileManager.default.currentDirectoryPath,
            flags: flags
        )
        source = source.resuming(restored)
        let settings: RunSettings
        do { settings = try await source.load(allowNetwork: !selfCheck) } catch {
            fail("ask: \(error)", code: ModelDiscovery.exitCode(for: error))
        }
        if selfCheck {
            checkSelf(settings)
            return
        }
        Self.applyStartupMaintenance(settings.configuration, restored: restored)
        await SessionProtectionSetup.decideAtLaunch(settings.configuration, inScreen: prompt == nil && restored == nil)
        let reloaded = reloadedFrom.map {
            ReloadNotice(
                from: $0,
                startedMilliseconds: reloadStarted ?? 0,
                grantsPath: reloadGrants,
                focusThread: focusThread,
                sourcePath: reloadedSource
            )
        }
        if let prompt {
            await runPrompt(
                prompt,
                source: source,
                settings: settings,
                resumed: restored,
                startupNotices: startupNotices,
                json: json
            )
            return
        }
        await runInteractive(
            source: source,
            settings: settings,
            resumed: restored,
            startupNotices: startupNotices,
            reloaded: reloaded,
            pickSession: resume == ""
        )
    }

    static func applyStartupMaintenance(_ configuration: Configuration, restored: SessionRecorder?) {
        applyRetention(configuration.policy.value)
        if let restored {
            SessionArchival.decompressForFollowUpIfNeeded(
                restored,
                preferCompressed: configuration.sessionCompression.value
            )
        }
        scheduleArchival(afterDays: configuration.sessionCompressAfterDays.value)
    }

    static func applyRetention(_ policy: PolicySection) {
        guard let retention = policy.sessionRetentionDays else { return }
        let stateRoot = SessionDirectory.stateRoot(environment: LaunchEnvironment.values)
        SessionRetention.purgeExpired(
            days: retention,
            stateRoot: stateRoot,
            audit: SecurityAuditLog.defaultLog(environment: LaunchEnvironment.values)
        )
    }

    static func scheduleArchival(afterDays days: Int) {
        guard days >= 1 else { return }
        let stateRoot = SessionDirectory.stateRoot(environment: LaunchEnvironment.values)
        Task.detached(priority: .utility) {
            _ = SessionArchival.compressExpired(days: days, stateRoot: stateRoot)
        }
    }

    package static func applyConfiguredRetention() {
        if let config = try? ConfigurationSource.here.layers().result.configuration {
            applyRetention(config.policy.value)
            scheduleArchival(afterDays: config.sessionCompressAfterDays.value)
        }
    }
}
