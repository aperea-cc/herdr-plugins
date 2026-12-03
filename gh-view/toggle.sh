#!/usr/bin/env bash
# prefix+u: open the viewer to the right of the focused pane, or close it if
# one is already open for (or is) the focused pane.
set -u
H=${HERDR_BIN_PATH:-herdr}
STATE=${XDG_CACHE_HOME:-$HOME/.cache}/gh-view/open
mkdir -p "$STATE"

focused=$("$H" pane list | jq -r '[.result.panes[] | select(.focused)][0] | .pane_id // empty')
[[ -n $focused ]] || exit 0

# Viewers record "<source pane>" in $STATE/<viewer pane>; drop stale ones.
for f in "$STATE"/*; do
  [[ -e $f ]] || continue
  viewer=$(basename "$f"); viewer=${viewer//_/:}
  "$H" pane get "$viewer" >/dev/null 2>&1 || { rm -f "$f"; continue; }
  if [[ $viewer == "$focused" || $(<"$f") == "$focused" ]]; then
    "$H" plugin pane close "$viewer" >/dev/null
    exit 0
  fi
done

cwd=$("$H" pane get "$focused" | jq -r '.result.pane.foreground_cwd // .result.pane.cwd // empty')
# No resize after opening: every width change makes Claude Code redraw its whole
# transcript, so the split stays at Herdr's default 50/50.
"$H" plugin pane open --plugin gh.view --entrypoint viewer --placement split \
  --direction right --target-pane "$focused" --focus --cwd "${cwd:-$HOME}" \
  --env "GHV_SRC=$focused" >/dev/null
exit 0
