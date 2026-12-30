// The `basalt` settings, each declared once (roadmap 0209).
// @dl:disable near-clone -- a section's settings are data: a key, its field, a type, an example, a default and help each
// @dl:disable structural-clone -- the same rows, matched by their shape
extension BasaltSection: DeclaredSection {
    static let settings = SettingTable<BasaltSection>(
        "basalt",
        [
            .string(
                SettingCatalog.row(
                    "basalt.modelsDir",
                    .text,
                    #""~/.cache/basalt/models""#,
                    "~/.cache/basalt/models",
                    user: true,
                    "Directory scanned for local .gguf and MLX models for the in-process basalt provider."
                ),
                \.modelsDir
            ),
            .field(
                SettingCatalog.row(
                    "basalt.models",
                    .structured,
                    #"{"qwen3-4b": "~/.cache/basalt/models/Qwen3-4B-Q4_K_M.gguf"}"#,
                    "none",
                    user: true,
                    "Named local models mapped to .gguf files or MLX directories (absolute or under ~/), loaded lazily on demand."
                ),
                \.models,
                read: { container, key, _ in try container.decode([String: String].self, forKey: key) },
                write: { map in map.keys.sorted().map { "\($0)=\(map[$0] ?? "")" }.joined(separator: ", ") }
            ),
            .string(
                SettingCatalog.row(
                    "basalt.defaultModel",
                    .text,
                    #""qwen3-4b""#,
                    "first configured or discovered model",
                    user: true,
                    "Default local model id when using the basalt provider without an explicit --model."
                ),
                \.defaultModel
            ),
            .number(
                SettingCatalog.row(
                    "basalt.maxLoadedModels",
                    .integer,
                    "1",
                    "1",
                    user: true,
                    "Maximum number of local Basalt models kept resident in RAM at once (LRU eviction)."
                ),
                \.maxLoadedModels
            ),
            .number(
                SettingCatalog.row(
                    "basalt.idleUnloadSeconds",
                    .integer,
                    "300",
                    "300",
                    user: true,
                    "Seconds of inactivity before an idle Basalt model is unloaded from RAM (0 disables idle unload)."
                ),
                \.idleUnloadSeconds
            ),
            .word(
                SettingCatalog.row(
                    "basalt.kvCache",
                    .choice(BasaltSection.kvCacheWords),
                    #""q4""#,
                    "q4",
                    user: true,
                    "KV-cache precision for in-process Basalt sessions: fp16, q8, q4, or tq4."
                ),
                \.kvCache,
                BasaltSection.kvCacheWords
            ),
            .word(
                SettingCatalog.row(
                    "basalt.accelerator",
                    .choice(BasaltSection.acceleratorWords),
                    #""metal""#,
                    "metal",
                    user: true,
                    "Accelerator backend for in-process Basalt sessions: metal (AGX GPU), coreml (public SIP-safe ANE + Metal co-processor), or cpu."
                ),
                \.accelerator,
                BasaltSection.acceleratorWords
            ),
            .string(
                SettingCatalog.row(
                    "basalt.threadNames",
                    .text,
                    #""qwen3-4b:fast""#,
                    "none",
                    user: true,
                    "Local Basalt model id (optionally model:profile) handed thread and conversation naming."
                ),
                \.threadNames
            ),
            .string(
                SettingCatalog.row(
                    "basalt.threadSummaries",
                    .text,
                    #""qwen3-4b:concise""#,
                    "none",
                    user: true,
                    "Local Basalt model id handed thread merge summaries (also used as fallback if a cloud summary fails)."
                ),
                \.threadSummaries
            ),
            .string(
                SettingCatalog.row(
                    "basalt.goalJudge",
                    .text,
                    #""qwen3-4b:concise""#,
                    "none",
                    user: true,
                    "Local Basalt model id handed /goal evaluation instead of calling a cloud model."
                ),
                \.goalJudge
            ),
            .string(
                SettingCatalog.row(
                    "basalt.compaction",
                    .text,
                    #""qwen3-4b""#,
                    "none",
                    user: true,
                    "Local Basalt model id handed context compaction summaries."
                ),
                \.compaction
            )
        ]
    )
}
// @dl:enable near-clone
// @dl:enable structural-clone
