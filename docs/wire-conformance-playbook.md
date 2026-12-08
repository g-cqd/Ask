# Wire Conformance & Replay Playbook

How to audit, capture, update, and regression-test `ask`'s outbound HTTP/S wire behavior across every provider (`agy`, `claude`, `codex`, `mistral-vibe`, `copilot-vscode`) without leaking `"ask"` on the wire or committing credentials.

## 1. Architecture

Every provider connector shares four building blocks:

1. **Exact-header transport (`AemiHTTPTransport`)** — `Sources/AskAI/Transport/AemiHTTPTransport.swift` wraps `AemiHTTP`'s `HTTPClient` (HTTP/3 → HTTP/2 → HTTP/1.1, Network.framework TLS, `.system` or loopback proxy, `maxRedirects = 0`, incremental CWE-409-bounded `GzipStreamDecoder`). Unlike `URLSession`, it never injects default `Accept` or `Accept-Language` headers.
2. **Neutral exchange seam (`WireExchange`)** — `Sources/AskAI/Transport/WireExchange.swift` pairs pure `ModelRequest → HTTPRequest` encoding with `ModelEventDecoding` SSE decoding (`AgyExchange`, `AnthropicExchange`, `ResponsesExchange`, `OpenAIExchange`).
3. **Hourly dynamic version keeping (`RemoteVersion` / `KeptVersion`)** — `Sources/AskAI/Support/RemoteVersion.swift` caches plain version strings beside `credentials.json` (1 h TTL, 5 m error backoff, 2 s timeout, `allowsRedirects: false`, strict `isPlainVersion` validation).
4. **Zero-network replay double (`ReplayTransport`)** — `Tests/AskAITests/ReplayTransport.swift` matches requests by `(method, host, path, query)` and throws on any unscripted or extra call so unexpected traffic fails immediately.

## 2. Current Provider Wire Matrix

| Provider | Auth / Token Exchange | Catalog Endpoint | Inference Endpoint & Headers | Dynamic Version Feed |
|---|---|---|---|---|
| **Antigravity (`agy`)** | `POST oauth2.googleapis.com/token` — `Go-http-client/1.1`, `content-type: application/x-www-form-urlencoded`, `accept-encoding: gzip`, no `accept` | `POST daily-cloudcode-pa.googleapis.com/v1internal:fetchAvailableModels` | `POST .../v1internal:writeTrajectoryAcls` (once/run) + `.../v1internal:streamGenerateContent?alt=sse`; `user-agent: antigravity/cli/<ver> (aidev_client; os_type=darwin; arch=<arch>; cl=<cl>; auth_method=consumer)`, `accept-encoding: gzip`, no `accept`; envelope `userAgent: "antigravity"`, `requestId: agent/<cascade>/<ms>/<traj>/<step>`, `systemInstruction.role: "user"`, uppercase `parameters`, `thinkingLevel`, `sessionId`, `labels` | `AgyVersions` (`agy-cli-version.json`) → `antigravity-cli-auto-updater-...run.app` |
| **Claude (`claude`)** | `POST platform.claude.com/v1/oauth/token` — `user-agent: axios/1.15.2`, `accept: application/json, text/plain, */*`, `content-type: application/json`, `accept-encoding: gzip` | `GET api.anthropic.com/v1/models?limit=1000` | `POST api.anthropic.com/v1/messages`; `anthropic-version: 2023-06-01`, `user-agent: claude-cli/<ver> (external, cli)`, `x-app: cli`, `anthropic-beta`, `accept-encoding: gzip`; `thinking` + `output_config.effort` | `ClaudeVersions` (`claude-cli-version.json`) → `storage.googleapis.com/.../claude-code-releases/latest` |
| **Codex (`codex`)** | `POST auth.openai.com/oauth/token` — no `user-agent`, `accept: */*`, `accept-encoding: gzip`, `content-type: application/x-www-form-urlencoded`; authorize `originator=codex_cli_rs` | `GET chatgpt.com/backend-api/codex/models?client_version=<ver>` | `POST chatgpt.com/backend-api/codex/responses`; `originator: codex_cli_rs`, `version: <ver>`, `user-agent: codex_cli_rs/<ver> (Mac OS; <arch>)`, `chatgpt-account-id`, `session-id`, `x-client-request-id`, `openai-beta` | `CodexVersions` (`codex-cli-version.json`) → `registry.npmjs.org/@openai/codex/latest` |
| **Mistral Vibe (`mistral-vibe`)** | `POST console.mistral.ai/api/vibe/sign-in` → `GET .../poll/...` → `POST .../exchange` — `user-agent: python-httpx2/2.16.0`, `accept: */*`, `accept-encoding: gzip`, no `content-type` on `GET` | `GET api.mistral.ai/v1/models` | `POST api.mistral.ai/v1/chat/completions`; `user-agent: mistral-client-python/Mistral-Vibe/<ver>`, `accept: text/event-stream`, `accept-encoding: gzip` | `VibeVersions` (`vibe-cli-version.json`) → `formulae.brew.sh/api/formula/mistral-vibe.json` |
| **Copilot (`copilot-vscode`)** | `GET api.github.com/copilot_internal/v2/token` — `user-agent: GitHubCopilotChat/<chat>`, `x-github-api-version: 2025-04-01` | `GET api.githubcopilot.com/models` (`x-github-api-version: 2026-08-01`) | `POST api.githubcopilot.com/{responses,v1/messages,chat/completions}`; `x-github-api-version: 2026-01-09`, `editor-version: vscode/<vscode>`, `editor-plugin-version: copilot-chat/<chat>`, `x-initiator: user\|agent`, `x-interaction-id`, `x-agent-task-id`, `anthropic-version: 2023-06-01` (on `/v1/messages`) | `CopilotVersions` (`copilot-vscode-version.json`) → `VSCodeBuild` (`update.code.visualstudio.com`) |

## 3. Capturing Fresh First-Party Traffic (Isolated, Zero Keychain Edits)

Never add a capture CA to the macOS login/system Keychain and never store raw captures inside the repository.

### 3.1 One-time tools

```sh
brew install --cask mitmproxy claude-code codex
brew install mistral-vibe
# agy is installed via its official cask/installer; VS Code lives in /Applications/Visual Studio Code.app
```

### 3.2 Disposable `0700` CA & recorder outside the repo

Create a temporary directory outside the repository (`chmod 700`) and initialize a fresh `mitmproxy` CA:

```sh
SCRATCH=$(mktemp -d -t ask-wire-capture)
chmod 700 "$SCRATCH"
mkdir -p -m 700 "$SCRATCH/mitm-conf" "$SCRATCH/captures" "$SCRATCH/sandbox"
mitmdump --set "confdir=$SCRATCH/mitm-conf" -p 0 --listen-host 127.0.0.1 &
MITM_PID=$!; sleep 1; kill $MITM_PID 2>/dev/null || true
cat /opt/homebrew/etc/ca-certificates/cert.pem "$SCRATCH/mitm-conf/mitmproxy-ca-cert.pem" > "$SCRATCH/mitm-conf/combined-ca.pem"
chmod 600 "$SCRATCH/mitm-conf/combined-ca.pem"
```

Run `mitmdump` with a small Python addon recording `response` and `websocket_message` flows (exact wire `request_headers` via `req.headers.items(multi=True)`, `http_version`, `method`, `url`, `request_body`, `status`, `response_headers`, `response_body`) to a `0600` JSONL file:

```sh
WIRE_CAPTURE_OUT="$SCRATCH/captures/provider.jsonl" \
  mitmdump --set "confdir=$SCRATCH/mitm-conf" --listen-host 127.0.0.1 --listen-port 18090 --quiet -s "$SCRATCH/capture_addon.py" &
```

Launch any first-party CLI strictly pointed at that proxy and combined CA bundle:

```sh
HTTP_PROXY=http://127.0.0.1:18090 \
HTTPS_PROXY=http://127.0.0.1:18090 \
SSL_CERT_FILE="$SCRATCH/mitm-conf/combined-ca.pem" \
REQUESTS_CA_BUNDLE="$SCRATCH/mitm-conf/combined-ca.pem" \
CURL_CA_BUNDLE="$SCRATCH/mitm-conf/combined-ca.pem" \
NODE_EXTRA_CA_CERTS="$SCRATCH/mitm-conf/combined-ca.pem" \
  <cli command>
```

### 3.3 Recommended capture scenarios per CLI

Run inside `$SCRATCH/sandbox` with two tiny test files (`a.txt`, `b.txt`):

- **Antigravity (`agy`)**:
  - Fresh OAuth exchange (isolated `HOME="$SCRATCH/agy-home"`): `agy -p "Say ok"`
  - Catalog + multi-turn + cross-model + effort switch: `agy models`, then `agy -p "Read a.txt and b.txt in parallel, write out.txt, run wc -l out.txt" --dangerously-skip-permissions --model gemini-4-neon-medium --effort medium`, then `agy --continue -p "Read out.txt" --dangerously-skip-permissions --model claude-sonnet-5-5 --effort high`
- **Claude Code (`claude`)**:
  - Subscription OAuth: `claude auth login --claudeai`
  - Multi-turn + model & effort switch: `claude -p "..." --permission-mode bypassPermissions --model claude-sonnet-5-5 --effort medium --max-turns 5`, then `claude -p "..." --continue --permission-mode bypassPermissions --model claude-opus-5-5 --effort high --max-turns 3`
- **Codex (`codex`)**:
  - Subscription OAuth: `codex login`
  - Multi-turn + reasoning effort switch: `codex exec --skip-git-repo-check --sandbox workspace-write -c 'approval_policy="never"' -c 'model_reasoning_effort="low"' "..."`, then `codex exec resume --last --skip-git-repo-check -c 'model_reasoning_effort="high"' "..."`
- **Mistral Vibe (`vibe`)**:
  - Browser sign-in (`console.mistral.ai/api/vibe/sign-in` → poll → exchange) and multi-turn headless run: `vibe -p "..." --max-turns 5`, then `vibe -c -p "..." --max-turns 3`
- **Copilot (`copilot-vscode`)**:
  - Inspect built-in VS Code Copilot Chat directly at `/Applications/Visual Studio Code.app/Contents/Resources/app/extensions/copilot/package.json` and `dist/extension.js` (`_mixinHeaders`, `X-GitHub-Api-Version`, `getAnthropicBetaHeader`, `copilot_internal/v2/token`, `capiModelsURL`, `capiResponsesURL`, `capiMessagesURL`), or run an isolated VS Code profile (`--user-data-dir` + `--extensions-dir` + `--proxy-server=http://127.0.0.1:18110`).

## 4. Redaction, Updating Fixtures, and Verification Checklist

1. **Always inspect captures through a redactor** that strips `Authorization`, `x-api-key`, `Cookie`, `Set-Cookie`, `access_token`, `refresh_token`, `id_token`, `subject_token`, `client_secret`, `code`, `code_verifier`, `exchange_token`, `api_key`, emails, and account/org UUIDs.
2. **Diff against `ask`:** compare HTTP version, exact header set (including absent headers like `Accept` or `User-Agent`), URL/query versions, request JSON keys, tool schemas, thinking/effort fields, and SSE event shapes.
3. **Update code via TDD:**
   - Update sanitized fixtures in `Tests/Fixtures/{Agy,Claude,Codex,Vibe,Copilot}/` (synthetic IDs/tokens only, zero real account data).
   - Update or extend the corresponding `*LocalReplayTests.swift` and `ClientVersionsTests.swift` first, then update production code.
4. **Purge raw captures immediately** (`rm -rf "$SCRATCH"`).
5. **Run the verification gate before committing:**

```sh
# 1. Zero outbound "ask" strings in AskAI (only local Keychain / loopback proxy / signing identifiers should appear)
grep -rn '"ask"' Sources/AskAI/ | grep -v '//'

# 2. All connector, replay, dynamic-version, and architecture tests
swift test --filter "LocalReplay|ClientVersions|AemiHTTP|Agy|Claude|Anthropic|Codex|Vibe|Copilot|OpenAI|Responses|ProviderEndpoint|SourceStructure|ProviderNeutrality|HTTPSession"

# 3. Strict formatting and pre-commit lint (SwiftLint + swift-format)
swift format lint --strict --recursive Sources Tests Package.swift
```
