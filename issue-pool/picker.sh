#!/usr/bin/env bash
# Popup picker: choose an issue and start its session in a pool slot.
source "$(dirname "$0")/lib.sh"
[[ -n $GH_REPO ]] || { gh_no_repo "${ISSUE_POOL_CWD:-$PWD}"; exit 0; }
export ISSUE_POOL_CWD=$REPO

keys="$D⏎ start  ⌥i implement  ⌥n new worktree  ^t typed text
^/ preview  esc close$R"
out=$(issues_tsv | fzf --ansi --delimiter=$'\t' --with-nth=3.. --print-query \
        --expect=alt-n,alt-i,ctrl-t --header="$(slots_summary)
$keys" --header-first --prompt="$ICON_ISSUE_OPEN  " --pointer='▌' --highlight-line --layout=reverse \
        --preview="bash '$P_ROOT/../lib/gh-common.sh' preview '$GH_REPO' {1} {2}" \
        --preview-window='right,50%,border-left,wrap,noinfo' --bind='ctrl-/:toggle-preview')
(( $? == 130 )) && exit 0   # Esc
query=$(sed -n 1p <<<"$out"); key=$(sed -n 2p <<<"$out"); target=$(sed -n 3p <<<"$out" | cut -f1)
[[ $key == ctrl-t || -z $target ]] && target=$query
[[ -n $target ]] || exit 0
args=("$target")
[[ $key == alt-n ]] && args+=(--new)
[[ $key == alt-i ]] && args+=(--implement)

clear
bash "$(dirname "$0")/start.sh" "${args[@]}" && [[ ${ISSUE_POOL_DRY_RUN:-0} != 1 ]] && exit 0
echo; read -rsn1 -p "press any key…"
