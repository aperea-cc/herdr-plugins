# herdr plugins

Two [Herdr](https://herdr.dev) plugins for working on GitHub issues with Claude Code agents.

| Plugin | Suggested key | What it does |
|---|---|---|
| `issue.pool` | `prefix+i` | Pick an issue of the focused pane's repo and start a Claude session for it in a pooled worktree |
| `gh.view` | `prefix+u` | Browse the focused pane's repo's issues and PRs in a split next to it |

`lib/gh-common.sh` is shared by both: colors, icons, and the cached issue/PR rendering used in previews.

Both work on whichever GitHub repository the focused pane is in (its `origin` remote). Outside one they say "no GitHub repo here".

They assume [Matt Pocock's agent workflow](https://www.aihero.dev): issues labelled `ready-for-agent`, an `/implement` slash command, and issue branches named `<N>-<slug>`.

## Requirements

- Linux, Herdr ≥ 0.9.5, `bash`
- `git`, `gh` (logged in), `jq`, `fzf`, `less`
- `claude` (Claude Code)
- A [Nerd Font](https://www.nerdfonts.com) in the terminal
- `xdg-open` (gh.view `^o`) and `wl-copy` (gh.view `^y`, Wayland)

## Setup

1. Link both plugins from wherever you cloned this repo:

   ```sh
   herdr plugin link "$PWD/issue-pool"
   herdr plugin link "$PWD/gh-view"
   ```

   Keep `lib/` next to them: both find it as `../lib`.

2. Bind the keys in `~/.config/herdr/config.toml`:

   ```toml
   [[keys.command]]
   key = "prefix+i"
   type = "plugin_action"
   command = "issue.pool.pick"
   description = "start issue"

   [[keys.command]]
   key = "prefix+u"
   type = "plugin_action"
   command = "gh.view.toggle"
   description = "view issue or PR"
   ```

   Then apply them to the running server: `herdr server reload-config`.

3. Optional: configure issue.pool in its config folder, `herdr plugin config-dir issue.pool`:
   - `config.env`: copy [`config.example.env`](config.example.env) and edit. It sets `POOL_DIR` (default `~/.herdr/worktrees/<repo>`), `POOL_MAX` (default 4) and `BASE_BRANCH` (default: what `origin/HEAD` points to, else `main`). The settings apply to every repo.
   - `post-switch`: an executable hook, described below.

## issue.pool

`prefix+i` opens a popup listing the repo's open issues: `ready-for-agent` first, then the ones assigned to you, then the rest. Issues already checked out show their worktree. The header shows each pool slot as open, free or dirty.

| Key | Action |
|---|---|
| `⏎` | Start the issue in a pool slot and run `claude` |
| `⌥i` | Same, but run `claude --model sonnet '/implement #N'` |
| `⌥n` | Use a new worktree outside the pool |
| `^t` | Use the typed text as the branch name instead of an issue |
| `^/` | Toggle preview |

Starting an issue:

- If its branch (`<N>-<slug>` of the title) is already open, focuses that workspace. If it is checked out but closed, reopens it.
- Otherwise it switches the first **free** slot (no workspace open, no uncommitted changes) to the branch, creating the branch from `origin/<BASE_BRANCH>` if needed. If no slot is free and fewer than `POOL_MAX` exist, it creates `slot-<n>` in `POOL_DIR`.
- It renames the workspace to `#N title` and starts the agent in it.

**`post-switch` hook.** When a free slot is reused, `post-switch <old-commit> <new-commit>` runs in the slot's pane, in the worktree, before the agent starts. If it fails, the agent doesn't start. Use it to bring generated or fetched state up to date with the new branch. For example, this runs `west update` where a `west.yml` changed:

```bash
#!/usr/bin/env bash
set -e
for m in $(git ls-files '*west.yml'); do
  git diff --quiet "$1" "$2" -- "$m" || (cd "$(dirname "$m")" && west update)
done
```

Fresh slots and `⌥n` worktrees don't run it; use Herdr's own worktree setup for those.

The same logic runs from a shell inside the repo: `bash issue-pool/start.sh <N | URL | #N | name> [--new] [--implement] [--yes]`. Starting an issue blocked by open issues asks for confirmation; `--yes` skips it. Set `ISSUE_POOL_DRY_RUN=1` to print the steps without running them.

## gh.view

`prefix+u` opens a split to the right of the focused pane with an fzf list of the repo's issues and PRs. Press it again from either pane to close it.

The list shows open items and those closed in the last 60 days, ranked:

1. the issue of the current branch (`<N>-…`),
2. issues and PRs mentioned (`#N`, `/issues/N`, `/pull/N`) in the source pane's last 1000 lines, newest first,
3. everything else by last update.

| Key | Action |
|---|---|
| `⏎` | Full view (body, comments, PR review comments) in `less` |
| `^d` | PR diff |
| `^o` | Open in browser |
| `^y` | Copy URL |
| `^/` | Toggle preview |

The list and renderings are cached under `~/.cache/gh-view/`, so the picker opens instantly and refreshes in the background.
