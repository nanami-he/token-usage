# Token Usage

A native Mac app that shows how many tokens your coding agents use, across all your computers. The numbers come from [ccusage](https://github.com/ccusage/ccusage).

![Overview](docs/overview.jpg)

![Details](docs/details.jpg)

*Screenshots use made-up data.*

## What it shows

- **Overview**: total tokens, usage by month and machine, share by vendor, and a model ranking.
- **Details**: cache reads, cache writes, input and output, plus the sessions that used the most, with title, project, tool and machine. Session titles can be hidden for screenshots.
- Today, last 7 days, this month, or all time. Tokens or estimated cost at API prices.
- English and Chinese, dark and light.

It covers the tools ccusage reads (Claude Code, Codex and others), plus the agent mode of the Claude desktop app.

## Install

You need macOS 15 or later, [Node.js](https://nodejs.org), and Xcode or its command line tools.

```bash
bash scripts/build.sh
open build
```

Drag **Token Usage** to Applications. The first launch counts your usage by itself; after that, click Refresh (⌘R) when you want new numbers.

## More than one computer

This Mac is counted automatically. To add another one, open Settings › Machines › Add Machine and pick it from your SSH config or type its address. It can be a Mac, a Linux box or a Windows PC (WSL is included). That computer needs Node.js and SSH login with a key.

macOS asks once whether the app may use the local network. If a machine cannot be reached, check System Settings › Privacy & Security › Local Network.

## Extra logs

Optional. Put an `extra.json` in `~/Library/Application Support/TokenUsage` to count logs kept in unusual places on this Mac:

```json
{
  "name": "MacBook",
  "sources": [
    { "id": "agents", "name": "My agents", "codexHome": "~/agents/*/codex-home" },
    { "id": "script", "name": "My script", "usageFile": "~/scripts/usage.json" }
  ]
}
```

- `codexHome`: other Codex home folders. `*` matches one folder name.
- `usageFile`: a file your own script writes, as `{ "daily": [{ "date": "2026-01-31", "model": "…", "input_tokens": 0, "output_tokens": 0 }] }`.

## Good to know

- **Your data stays on your computers.** The app reads local logs, and other machines over your own SSH. It has no account and no server. `npx` downloads ccusage from npm, and ccusage has its own anonymous telemetry, which `ccusage telemetry` controls.
- **History is kept.** Some tools delete old logs. Days the app has already counted stay counted, in `~/Library/Application Support/TokenUsage`. Usage from logs deleted before the first launch cannot be recovered. The session list only covers logs that still exist.
- **Cost is an estimate** at API prices, not what you pay on a subscription. Models without a known price count as $0.

## Development

`Sources/main.swift` is the interface. `Resources/collect.js` runs on each machine, and `Resources/refresh.js` merges the results into `data.json`. `bash scripts/demo.sh` opens the app with made-up data.

## License

MIT. Not affiliated with ccusage.
