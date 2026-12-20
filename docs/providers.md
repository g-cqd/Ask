# Providers and accounts

You don't need to configure anything to start. When nothing names a provider, ask uses the first that can answer: Claude, then Codex, then
Antigravity, and Apple's on-device model when nothing is signed in.

## Signing in

| | Command |
|---|---|
| Claude subscription | `ask login claude` |
| Claude API key | `ask login claude --api-key` |
| ChatGPT subscription (Codex) | `ask login codex` (`--device` on a machine with no browser) |
| OpenAI API key | `ask login codex --api-key` (stored as provider `openai`) |
| Google account (Antigravity) | `ask login agy` |
| GitHub Copilot (experimental) | `ask login copilot-vscode` |
| Mistral Vibe subscription (OIDC) | `ask login mistral-vibe` |
| Spettro, Mistral Console (API key) | `ask login spettro`, `ask login mistral` (the browser sign-in issues a key) |
| A known service with an API key | `ask login groq`, `ask login openrouter`, … |
| Any OpenAI-compatible server | `ask login custom NAME URL` |

Inside ask, `/login` does the same without leaving; a key you type there is hidden and kept out of the conversation. `ask logout NAME`
forgets one sign-in, and `ask logout` forgets them all.

Claude also reads `ANTHROPIC_AUTH_TOKEN` (a bearer token for a gateway), `ANTHROPIC_OAUTH_TOKEN` or `ANTHROPIC_API_KEY` from the
environment, in that order. A known service's key is read from its usual variable, such as `GROQ_API_KEY`.

## Choosing the model

- Inside ask, `/model` lists every model of every account you are signed in to; choose one and the thinking levels it accepts are offered
  next. `/model NAME` sets one directly.
- From the shell, `ask --provider NAME --model ID`, or `model` and `provider` in [configuration](configuration.md).
- `ask models NAME` lists what a provider offers, with its context window and output limit. Models ask cannot use (image, audio, no tool
  calls) are left out; `--all` shows them with the reason.

## Two accounts of one kind

Signing in to Claude, Codex, Antigravity or Copilot (`copilot-vscode`) with another account than the one already signed in adds it, and
keeps the first. The new account is a connection named after its address (`claude-jane`, `agy-jane`) or numbered (`codex-2`,
`copilot-vscode-2`); signing in to the same account again only refreshes it. `--replace-account` puts the new account in place of the
default instead. To choose the name yourself:

```sh
ask login codex --name work
ask --provider work
```

A service that signs in with a key takes a name too: `ask login groq --name side`, `ask login codex --api-key --name team`,
`ask login spettro --name second`. The name becomes an entry of `providers.json` at the service's address, and the key is stored under
it, so `ask --provider side` uses the second key while `groq` keeps the first. A name that already points somewhere else in
`providers.json` is refused. The Anthropic API key has one sign-in, and `ask login custom` is already named by its endpoint.

In `/model`, a model two accounts serve is one row. Choose it and its accounts are listed; the one you pick is remembered for that
model, and `/model MODEL` uses it from then on. Type a space after the model's name to list the accounts again.

`ask connections` lists them, with `rename` and `remove`. `ask connections alias work fast MODEL-ID` gives a model a short name
(`--model fast`). A session remembers which account it used, and ask never moves a conversation to another account on its own.

## Your own server

Any server that speaks OpenAI chat completions (llama.cpp, MLX, Ollama, LM Studio, vLLM, a gateway) can be added in
`~/.config/ask/providers.json`:

```json
{
  "default": "local",
  "providers": {
    "local": {
      "api": "openai-completions",
      "baseUrl": "http://127.0.0.1:8182/v1",
      "apiKey": "$LOCAL_KEY",
      "models": [{ "id": "my-model" }]
    }
  }
}
```

`"api"` accepts:
- `"openai-completions"` — OpenAI chat completions, with an optional `"compat"` object (`maxTokensField`, `supportsUsageInStreaming`, `supportsDeveloperRole`, `supportsStore`)
- `"openai-responses"` — OpenAI Responses API
- `"anthropic-messages"` — Anthropic Messages API on a custom base URL (LiteLLM, Cloudflare AI Gateway, MiniMax/Kimi/GLM Anthropic proxies)
- `"google-generative-ai"` — Native Google Gemini Developer API (`x-goog-api-key`, defaults to `https://generativelanguage.googleapis.com/v1beta`)
- `"azure-openai-completions"` / `"azure-openai-responses"` — Azure AI Foundry / Azure OpenAI deployments (optional `"apiVersion"`, defaults to `api-key` header)
- `"bedrock-converse"` — Amazon Bedrock Converse Stream (`"region"`, authenticates with `AWS_ACCESS_KEY_ID` + `AWS_SECRET_ACCESS_KEY` [+ `AWS_SESSION_TOKEN`] via SigV4 or `AWS_BEARER_TOKEN_BEDROCK`)
- `"vertex-gemini"` / `"vertex-anthropic"` — Google Vertex AI (`"region"`, `"project"`, bearer token)

`"auth"` overrides how `apiKey` is transmitted (`{"type": "bearer"}`, `{"type": "header", "header": "x-api-key"}`, `{"type": "query", "query": "key"}`, or `{"type": "none"}`). `apiKey` names an environment variable; ask never sends a key, or an entry's `headers`, over plain `http` to another machine, and strips every auth header on cross-origin redirects. `ask models local` refreshes the model list and the limits the server reports.

For Ollama, start it with `OLLAMA_CONTEXT_LENGTH=32768`: its default window can be as small as 4,096 tokens.

## Thinking

`thinking` (`--thinking`, `/thinking`, `ASK_THINKING`) asks for `off`, `minimal`, `low`, `medium`, `high`, `xhigh` or `max`. ask sends only
what the model says it accepts, and refuses a level it lacks rather than quietly picking another. `default` leaves it to the provider.

Claude's thinking is shown: ask asks for its summary (`display: "summarized"`), since Claude models from Opus 4.7 on otherwise send their
thinking empty. On a model that always thinks (Opus 5.5, Sonnet 5.5), `default` is sent as the adaptive thinking it is, at the model's
own effort, so that the summary can be asked for too. On a model where thinking is optional, `default` sends nothing; choose an effort
to see its thinking.

Antigravity offers each model at several efforts, each its own model (`claude-opus-5-5-low`, `claude-opus-5-5-high`). Name the model
without the effort (`claude-opus-5-5`) and ask sends the effort you chose, or the server's usual one with `default`; `ask models agy`
shows the efforts each offers. A name with the effort in it is sent as it is.
