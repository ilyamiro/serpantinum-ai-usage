# AI Usage

How much of your AI assistants you have used, in the bar of [Serpantinum](https://github.com/ilyamiro/serpantinum).

- The limits of Claude Code, Codex, Antigravity and OpenCode Go, and when they reset
- The tokens of the last 7 days, by day and by model
- Only the assistants you use show up, with nothing to set up

![AI Usage](preview.png)

## Install

```sh
serpantinum plugin install serpantinum.ai-usage
```

It needs `python3`. Add **AI Usage** to the bar, hover it for a summary and click it for the rest, or open it from the launcher. A middle click refreshes it, and it refreshes by itself every 5 minutes.

## Where the numbers come from

Tokens are counted on your computer, from the files the assistants keep themselves. Every reply they saved counts, whichever provider answered it. Requests that Claude Code makes in the background without saving a reply, such as compacting a session, are worked out from the totals it writes when a session ends, so they show up then.

Limits come from each service, with the sign-in the assistant already has:

| Assistant | How |
| --- | --- |
| Claude Code | Asks `api.anthropic.com` with the sign-in in `~/.claude`. It is only read, so when it has expired, open Claude Code once |
| Codex | Asks the `codex` command |
| Antigravity | Asks the `agy` command |
| OpenCode | Asks `opencode.ai`, or the OpenCode server you signed in to, with your saved sign-in, for the Go plan |

The plugin never changes or logs a sign-in, and sends it nowhere else. `codex` and `agy` start as they always do, so they may renew their own sign-in, update themselves or connect to the MCP servers you set up for them. If you pay per use, with an API key or a cloud provider, there are no limits to show: the bar shows the tokens of today instead. For Claude Code and OpenCode the window also shows about how much you spent in the last 7 days, from the costs they save themselves. Claude Code saves them when a session ends.

## Commands

```sh
serpantinum plugin ipc serpantinum.ai-usage status
serpantinum plugin ipc serpantinum.ai-usage refresh
serpantinum plugin popup serpantinum.ai-usage usage toggle
```

It asks for the permission to run commands, which it uses for `python3`, `codex` and `agy`, and for internet access, which it uses for the limits. Without internet access it still counts tokens.

## Icons

The marks belong to their owners and only name the assistants. Claude and OpenCode are from [Simple Icons](https://simpleicons.org) (CC0), Codex and Antigravity from [Lobe Icons](https://github.com/lobehub/lobe-icons) (MIT, see `icons/LICENSE`).
