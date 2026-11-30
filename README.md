# meters

A macOS menu bar app that shows how much of each AI coding plan is used: Claude, Codex (the ChatGPT plan), Antigravity and Z.ai. For each plan it shows the usage windows, when each one resets, any free reset the plan has saved for you, and the turns and worker runs going on right now. It reads only the logins already on the Mac. It does not estimate costs, keep a history or send notifications. The same readers serve a `meters` command, so a script or an agent can check every plan in one call.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/meters-dark.png">
  <img src="docs/meters-light.png" width="400" alt="The panel with sample numbers: four plans, each with usage bars, the percent used and reset times, a free reset on Codex's line and two running turns under Claude">
</picture>

## Running it

It needs macOS 26 and Swift 6.2, which the Command Line Tools provide; Xcode is not needed.

```bash
scripts/install.sh
```

The script builds the app, copies it to `~/Applications/Meters.app`, links the command to `~/.local/bin/meters` and starts the app. On its first launch the app registers itself to start at login, once, so turning that off in System Settings sticks. It also places its icon 430 pt from the right edge of the menu bar, inside the part that a menu bar manager such as Hidden Bar leaves visible; ⌘-drag it anywhere.

Each plan reads its own login on the Mac, and a plan without one shows its name and the reason:

| Plan | What Meters reads |
|---|---|
| Claude | The Claude Code CLI's sign-in (Keychain item `Claude Code-credentials`), then Anthropic's usage and profile endpoints |
| Codex | `codex app-server`, from the Codex CLI on the `PATH` or in `~/.local/bin` |
| Antigravity | `agy -p /usage --output-format json` |
| Z.ai | An API key in the Keychain item `zai-api-key` |

To store the Z.ai key, run this; `security` asks for the key, so it stays out of the shell history:

```bash
security add-generic-password -s zai-api-key -a "$USER" -w
```


Running turns appear once the hooks are in:

```bash
scripts/hooks.py install
```

This adds UserPromptSubmit, Stop and SessionEnd hooks to `~/.claude/settings.json`, and to `~/.claude-glm/home/settings.json` where that exists, and UserPromptSubmit and Stop hooks to `~/.codex/hooks.json`. Each file keeps its other entries, and the original is saved beside it as `.before-meters`. Codex runs an edited `hooks.json` only after you trust it again in its `/hooks`. `scripts/hooks.py remove` takes the hooks out and `scripts/hooks.py status` lists them.

Start the app with `open` or the install script. Started from a shell inside another app, such as an agent's terminal, macOS 26 can file the menu bar item under that app. If that app is kept out of the menu bar, the item is hidden and the app quits.

## Using it

Click the gauge to open the panel; its `⋯` menu holds Refresh and Quit. Each plan has a row for each usage window: its name, a bar of the share used, the percent used, and when it resets ("in 3h 49m" within a day, "Wed 13:00" beyond). The 2 pt gap through a bar marks how much of the window's time has passed, so a fill that runs past the gap is using the window faster than its time allows. A bar turns orange at 75% or more while it runs more than 5 points ahead of its time, and red at 95%. Windows that have not started this period are left out.

A saved reset shows as a button on its plan's line, with its expiry, and as a dot on the menu bar icon. Codex's is spent from the panel after a confirmation. Claude's button opens claude.ai's usage settings, where Claude's resets are spent.

With the hooks in, each turn in progress shows under its plan with how long it has run, and the icon shows how many there are. A Claude desktop session shows its title and opens on a click. Runs of the author's worker scripts (`codex-worker`, `agy-worker`, `glm-worker`) show under the plan they draw on.

The panel reads every plan every 5 minutes, when it opens if its numbers are more than a minute old, 30 s after a window resets, and after the Mac wakes. A plan with no numbers yet shows a failed read at once; a plan with numbers keeps them, dimmed, and shows the reason from its second failed read in a row. The time of the last read appears when the numbers are older than the refresh.

From a shell:

```bash
meters                 # every plan
meters codex zai       # some plans
meters --json          # the snapshot as JSON
meters --live          # read now, ignoring the cache
```

The app and the command share `~/.cache/meters/snapshot.json`. `meters` answers from it in about 15 ms when every plan in it is under 2 minutes old, and otherwise reads live, which takes 3 to 4 s, most of it Antigravity's CLI.

## Limits

The endpoints and files Meters reads are undocumented and can change without notice: Anthropic's OAuth usage endpoint, Codex's app-server protocol, Antigravity's usage report, Z.ai's quota endpoint and the Claude desktop app's session records.

Meters never refreshes Claude's token, because a refresh rotates the refresh token and would sign the CLI out. When the access token expires, the Claude row says so until Claude Code next runs and renews it; when the CLI's sign-in itself ends, run `claude auth login`. Anthropic's usage endpoint also rate-limits: about 25 reads in an hour, while this was being built, brought a 429. After a 429, every Meters process waits for the server's Retry-After or 5 minutes.

The app is built and signed on your Mac (ad hoc), not notarized.

## Building and testing

```bash
scripts/build.sh       # build/Meters.app
scripts/test.sh        # Swift Testing, then the hooks script's tests
```

`scripts/test.sh` passes the Command Line Tools' Swift Testing framework to SwiftPM, which does not find it on its own. `open build/Meters.app --args --demo --open` shows the panel with sample numbers, and `scripts/shots.sh DIR` takes screenshots of the real panel. The images above came from `open build/Meters.app --args --demo --preview`, which draws the same panel in a window on the system glass over a plain gradient.

## Layout

- `Sources/MetersCore/`: the readers (`Plans/`), running turns and the hook (`Running/`), the shared cache and formatting.
- `Sources/meters/`: the command line, which is also the hook.
- `Sources/MetersApp/`: the SwiftUI menu bar app.
- `Tests/MetersCoreTests/`: the tests, with responses recorded on 29 November 2026 in `Fixtures/`.
- `scripts/`: build, install, hooks, tests and screenshots.

## Licence

MIT. Parts of the plumbing are adapted from [CodexBar](https://github.com/steipete/CodexBar) by Peter Steinberger, also under MIT, and credited in the code where they are used; its notice is in `THIRD_PARTY_NOTICES`. They are the process listing through libproc, Z.ai's quota units, the stubbed browser for Antigravity's usage report, and the retry of Claude's usage request without the reset inventory.
