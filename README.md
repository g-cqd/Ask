# ask

A fast, light terminal coding agent for macOS, written in Swift.

## Build

Needs macOS 26 and Swift 6.4.

```sh
git clone https://github.com/g-cqd/Ask.git git clone https://github.com/g-cqd/Ask.git && cd askgit clone https://github.com/g-cqd/Ask.git && cd ask cd Ask
swift build -c release
cp .build/release/ask /usr/local/bin/
```

## Start

```sh
ask login claude   # or codex, agy; skip it to use Apple's on-device model
ask                # in your project
```

- Type `/` for commands, `@` for files or MCP resources (`@server:`), and `#` for tasks or notes (`#t1`, `#n1`). Esc twice stops a turn; `/quit` leaves.

## Learn more

- [User guide](docs/README.md): keys, sessions, configuration, providers, sandbox.

[MIT](LICENSE)
