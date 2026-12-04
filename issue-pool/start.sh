#!/usr/bin/env bash
# Start (or resume) a session for an issue in a pool slot.
# usage: start.sh <issue number | issue URL | #N | free-text name> [--new] [--implement] [--yes]
#   --yes  start an issue blocked by open issues without asking
set -euo pipefail
source "$(dirname "$0")/lib.sh"
[[ -n $GH_REPO ]] || { echo "no GitHub repo in ${ISSUE_POOL_CWD:-$PWD}"; exit 2; }

say() { printf '%s\n' "$*"; }
run() { if [[ ${ISSUE_POOL_DRY_RUN:-0} != 1 ]]; then say "+ $*"; "$@"; else say "[dry-run] $*"; fi; }

mode=pool arg=""
implement=0 yes=0 blockers=""
for a; do case $a in --new) mode=new ;; --implement) implement=1 ;; --yes) yes=1 ;; *) arg=$a ;; esac; done
[[ -n $arg ]] || { say "usage: start.sh <issue|url|name> [--new] [--implement] [--yes]"; exit 2; }
arg=${arg##*/issues/}
arg=${arg#\#}

# --- branch + label ------------------------------------------------------
if [[ $arg =~ ^[0-9]+$ ]]; then
  info=$(gh issue view "$arg" -R "$GH_REPO" --json title,blockedBy)
  title=$(jq -r .title <<<"$info")
  blockers=$(jq -r '[.blockedBy.nodes[] | select(.state == "OPEN") | "  #\(.number) \(.title)"] | join("\n")' <<<"$info")
  existing=$(git -C "$REPO" for-each-ref --format='%(refname:short)' "refs/heads/$arg-*" | head -1)
  branch=${existing:-$arg-$(slugify <<<"$title")}
  label="#$arg $title"
else
  branch=$(slugify <<<"$arg")
  existing=$(git -C "$REPO" for-each-ref --format='%(refname:short)' "refs/heads/$branch")
  label=$arg
fi
agent="claude"
if (( implement )); then
  [[ $arg =~ ^[0-9]+$ ]] || { say "--implement needs an issue number"; exit 2; }
  agent="claude --model sonnet '/implement #$arg'"
fi
(( ${#label} > 48 )) && label="${label:0:47}…"
say "issue:  $label"
say "branch: $branch ${existing:+(exists, resuming)}"

launch() { # $1 = worktree path, $2 = extra command to run before claude
  local path=$1 pre=${2:-} ws pane
  if [[ ${ISSUE_POOL_DRY_RUN:-0} == 1 ]]; then say "[dry-run] rename workspace → '$label', run '${pre:+$pre && }$agent' in its pane"; return; fi
  ws=$(worktrees_tsv | awk -F'\t' -v p="$path" '$1 == p {print $3}')
  "$H" workspace rename "$ws" "$label" >/dev/null
  pane=$("$H" pane list --workspace "$ws" | jq -r '.result.panes[0].pane_id')
  "$H" pane run "$pane" "${pre:+$pre && }$agent" >/dev/null
}

# --- already checked out somewhere? resume there ---------------------------
hit=$(worktrees_tsv | awk -F'\t' -v b="$branch" '$2 == b {print $1 "\t" $3}')
if [[ -n $hit ]]; then
  IFS=$'\t' read -r path ws <<<"$hit"
  if [[ -n $ws ]]; then
    say "already open in $(basename "$path") → focusing it"
    run "$H" workspace focus "$ws"
  else
    say "checked out in $(basename "$path") → reopening it"
    run "$H" worktree open --cwd "$REPO" --path "$path" --label "$label" --focus
    launch "$path"
  fi
  exit 0
fi

# --- blocked by open issues? confirm before starting it -----------------------
if [[ -n $blockers ]]; then
  say "$RED$ICON_BLOCKED #$arg is blocked by:$R"; say "$blockers"
  if [[ ${ISSUE_POOL_DRY_RUN:-0} == 1 ]]; then say "[dry-run] would ask: Work on it anyway? [y/N]"
  elif (( ! yes )); then
    [[ -t 0 ]] || { say "not starting it: pass --yes to start a blocked issue"; exit 4; }
    read -rsn1 -p "Work on it anyway? [y/N] " reply; echo
    [[ $reply == [yY] ]] || { say "not started"; exit 0; }
  fi
fi

base=origin/$BASE_BRANCH
run git -C "$REPO" fetch --quiet origin "$BASE_BRANCH"
base_args=(--branch "$branch")
[[ -n $existing ]] || base_args+=(--base "$base")

# --- New worktree (outside the pool) ---------------------------------------
if [[ $mode == new ]]; then
  say "mode:   new worktree (outside the pool)"
  run "$H" worktree create --cwd "$REPO" "${base_args[@]}" --label "$label" --focus
  launch "$(worktrees_tsv | awk -F'\t' -v b="$branch" '$2 == b {print $1; exit}')"
  exit 0
fi

# --- Start in pool slot ------------------------------------------------------
free=$(slots_tsv | awk -F'\t' '$4 == "free" {print $1; exit}')
if [[ -n $free ]]; then
  say "mode:   reuse $(basename "$free")"
  pre=""
  if [[ -x $POST_SWITCH ]]; then
    old=$(git -C "$free" rev-parse HEAD)
    new=$(git -C "$REPO" rev-parse "${existing:-$base}")
    say "hook:   post-switch ${old:0:9} → ${new:0:9}"
    pre="$(printf '%q %q %q' "$POST_SWITCH" "$old" "$new")"
  fi
  if [[ -n $existing ]]; then run git -C "$free" switch --quiet "$branch"
  else run git -C "$free" switch --quiet --no-track -c "$branch" "$base"; fi
  run "$H" worktree open --cwd "$REPO" --path "$free" --label "$label" --focus
  launch "$free" "$pre"
  exit 0
fi

count=$(slots_tsv | wc -l)
if (( count < POOL_MAX )); then
  for ((i = 1; ; i++)); do [[ -e $POOL_DIR/slot-$i ]] || break; done
  say "mode:   create slot-$i (first use; worktree-setup hook runs once)"
  run "$H" worktree create --cwd "$REPO" --path "$POOL_DIR/slot-$i" "${base_args[@]}" --label "$label" --focus
  launch "$POOL_DIR/slot-$i"
  exit 0
fi

say ""
say "POOL FULL — every slot is open or has uncommitted changes:"
slots_summary
say "Close a workspace you're done with, or use 'New worktree'."
exit 3
