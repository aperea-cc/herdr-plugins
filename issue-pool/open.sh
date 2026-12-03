#!/usr/bin/env bash
# prefix+i: open the picker popup for the repository of the focused pane.
H=${HERDR_BIN_PATH:-herdr}
cwd=$("$H" pane list | jq -r '[.result.panes[] | select(.focused)][0] | .foreground_cwd // .cwd // empty')
exec "$H" plugin pane open --plugin issue.pool --entrypoint picker --env "ISSUE_POOL_CWD=${cwd:-$HOME}"
