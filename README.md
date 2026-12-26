# compact-status-line

A compact, single-line status line for [Claude Code](https://claude.com/claude-code).

<img width="1094" height="65" alt="image" src="https://github.com/user-attachments/assets/59493dc5-77bc-4b88-b7c9-489a797dffac" />



One line: directory (`~`-relative, collapsed if deep) · git branch with dirty/ahead-behind markers, then `[model]` (+ effort), a filling context-usage bar, and 5-hour/weekly rate limit usage with time-to-reset (e.g. `Usage ▓▓░░░░░░ 30% (1h 46m / 5h)`). Each rate-limit/context segment is colored green/yellow/red by percentage, and omitted entirely if the data isn't available.

Colors come from the terminal's own ANSI palette, so the line follows whatever theme is loaded. Muted text (labels, effort, reset countdowns) uses the terminal's dim attribute instead of a hard-coded gray.

The script also checks whether the background is light. It reads `COLORFGBG` if the terminal sets it, then the macOS appearance setting, and otherwise assumes dark, which is the usual answer on Linux. On a light background it draws the hues bold and switches the usage bars from magenta to blue, because yellow and magenta wash out on white. To skip detection, export `CLAUDE_STATUSLINE_THEME=light` or `dark` in the shell that starts Claude Code.

## Install

```
npx compact-status-line
```

This copies `bin/statusline.sh` to `~/.claude/statusline.sh` and points `statusLine` in `~/.claude/settings.json` at it. Restart Claude Code afterwards.

To remove it:

```
npx compact-status-line --uninstall
```

## How it works

Everything — reading the hook payload, computing colors, formatting output — lives in a single file, `bin/statusline.sh`. There's no background process or data-fetching script. The only file it writes is `$TMPDIR/claude-statusline-bg`, which caches the detected background for 10 seconds.

Rate limit usage and context window usage are read straight from the hook JSON on stdin (`.rate_limits.five_hour` / `.seven_day`, `.context_window.used_percentage`), which is what recent Claude Code versions send. The context percentage counts against the session's auto-compact window, as `/context` does (Claude Code 2.1.336 or later). The model's maximum context size isn't shown, because sessions usually compact well before it. If a Claude Code version doesn't send rate limits yet, that segment is just omitted — no API calls, no OAuth token needed.

## Requirements

`jq`. `git` is optional, for the branch/dirty/ahead-behind indicator.

Runs on macOS and Linux. CI tests both, on macOS with the stock `/bin/bash` 3.2.
