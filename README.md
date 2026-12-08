# Meters

A macOS menu bar app that shows the usage limits of your AI coding plans in one panel: Claude (Claude Code), OpenAI Codex on a ChatGPT plan, Gemini in Antigravity, and Z.ai's GLM Coding Plan. For each plan it shows the 5-hour and weekly windows, the percent used, when each resets, any free reset you have saved, and the sessions running on it now. A `meters` command prints the same numbers for scripts and agents.

Meters uses the logins already on your Mac and sends each key only to its own provider. It does not estimate API costs, keep a history or send notifications. The app is written in SwiftUI for macOS 26 (Tahoe) and uses Liquid Glass.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/meters-dark.png">
  <img src="docs/meters-light.png" width="400" alt="The Meters panel with sample numbers: Claude, Codex, Antigravity and Z.ai usage bars with reset times, a free reset on Codex's line and running sessions under Claude">
</picture>

## Install

Needs macOS 26 and Swift 6.2, which the Command Line Tools include, so Xcode is not needed.

```bash
git clone https://github.com/kenny-t-vo/meters.git
cd meters
scripts/install.sh
```

This builds `Meters.app` into `~/Applications`, links `meters` into `~/.local/bin`, starts the app and sets it to open at login. A gauge appears in the menu bar.

Then sign in to the tools whose plans you use:

| Plan | What Meters reads |
|---|---|
| Claude | The Claude Code CLI's sign-in (`claude auth login`) |
| Codex | The Codex CLI's sign-in, through `codex app-server` |
| Antigravity | `agy -p /usage` from the Antigravity CLI |
| Z.ai | An API key in the Keychain item `zai-api-key` |

For Z.ai, `security` asks for the key, which keeps it out of your shell history:

```bash
security add-generic-password -s zai-api-key -a "$USER" -w
```

## Sessions

To list the Claude Code and Codex sessions running on each plan, add the hooks:

```bash
scripts/hooks.py install     # remove takes them out again
```

This adds start and stop hooks to `~/.claude/settings.json` and `~/.codex/hooks.json`, keeps every other entry, and saves each original as `*.before-meters`. Codex runs a changed hooks file only once it is trusted: run `codex`, type `/hooks` and trust the new entries.

## Use

Click the gauge to open the panel, where each row is one usage window. The bar fills with the share used, and the thin gap through it marks how much of the window's time has passed, so a fill past the gap is running ahead of the clock. A bar turns orange from 75% when ahead of the clock, and red from 95%. Resets read "in 3h 49m" within a day and "Wed 13:00" beyond.

A saved free reset shows as a button on its plan's line, and as a dot on the gauge. Codex's reset is spent from the panel after a confirmation. Claude's button opens claude.ai's usage settings, where its resets are spent.

With the hooks in, each running session shows under its plan with its run time, and the gauge shows how many are running. Claude desktop sessions show their titles and open on a click.

The panel reads every plan every 5 minutes, when it opens if its numbers are over a minute old, 30 s after a window resets and after the Mac wakes. Refresh and Quit are under `⋯`.

```bash
meters                 # every plan
meters codex zai       # some plans
meters --json          # JSON, for scripts
meters --live          # read now instead of from the 2-minute cache
```

## Notes

- Start the app with `open` or the install script. Started from a terminal inside another app, macOS 26 can file the menu bar item under that app and hide it.
- New menu bar items land at the far left, where menu bar managers such as Hidden Bar hide them, so Meters places itself 430 pt from the right edge on first launch. ⌘-drag it anywhere.
- Meters never refreshes Claude's token, because a refresh would sign the Claude CLI out. If the Claude row says the sign-in expired or ended, run `claude auth login`.
- Anthropic's usage endpoint rate-limits frequent reads. After a 429, every Meters process waits for the server's Retry-After, or 5 minutes.
- Every endpoint and file Meters reads is undocumented and can change without notice.
- The app is built and ad-hoc signed on your Mac, not notarized.

## Build

```bash
scripts/build.sh                               # build/Meters.app
scripts/test.sh                                # Swift and hook tests
open build/Meters.app --args --demo --open     # the panel with sample numbers
```

## License

MIT. Parts are adapted from [CodexBar](https://github.com/steipete/CodexBar) by Peter Steinberger, also under MIT, whose notice is in `THIRD_PARTY_NOTICES`.
