#!/usr/bin/env bash
# The gh.view split: an fzf picker over the issues and pull requests of the
# repository in the working directory, with a full view in less.
#
#   viewer.sh                 run the picker (what the Herdr pane runs)
#   viewer.sh list cached     picker lines from the cache
#   viewer.sh list fresh      fetch from GitHub, update the cache, print lines
#   viewer.sh preview N       preview of #N from the cache
#   viewer.sh view N          full view of #N in less
#   viewer.sh diff N          diff of PR #N in less
#   viewer.sh url N           print the URL of #N
set -u
SELF=$(realpath "$0")
H=${HERDR_BIN_PATH:-herdr}
CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/gh-view
CLOSED_DAYS=60
SCROLLBACK_LINES=1000

# shellcheck source=../lib/gh-common.sh
source "$(dirname "$SELF")/../lib/gh-common.sh"

# ── context ────────────────────────────────────────────────────────
REPO=${GHV_REPO:-$(gh_repo_of .)}
CACHE_FILE=$CACHE/${REPO//\//_}.json

branch_issue() { git branch --show-current 2>/dev/null | sed -nE 's/^([0-9]+)-.*/\1/p'; }

# #N and .../issues/N or .../pull/N in the source pane's recent output, newest first.
mentions() {
  [[ -n ${GHV_SRC:-} ]] || return 0
  "$H" pane read "$GHV_SRC" --source recent-unwrapped --lines "$SCROLLBACK_LINES" 2>/dev/null |
    grep -oE '(#|/issues/|/pull/)[0-9]+' | grep -oE '[0-9]+' | tac | awk '!seen[$0]++' | paste -sd, -
}

# ── GitHub ─────────────────────────────────────────────────────────
search() { # query → normalized items, one JSON object per line
  gh api graphql --paginate -f q="repo:$REPO $1" -f query="
    query(\$q: String!, \$endCursor: String) {
      search(query: \$q, type: ISSUE, first: 100, after: \$endCursor) {
        pageInfo { hasNextPage endCursor }
        nodes { __typename ... on Issue { $GH_ISSUE_FIELDS } ... on PullRequest { $GH_FIELDS isDraft } }
      }
    }" --jq ".data.search.nodes[] | $GH_NORMALIZE"
}

fetch() { # refresh the cache: open + recently closed + mentioned numbers it lacks
  local tmp since missing
  mkdir -p "$CACHE"; tmp=$(mktemp "$CACHE/.fetch.XXXXXX")
  since=$(date -d "-$CLOSED_DAYS days" +%F)
  { search "is:open" & search "is:closed closed:>=$since" & wait; } >"$tmp"
  missing=$(jq -rs --arg m "${GHV_MENTIONS:-},${GHV_BRANCH:-}" \
    '[.[].n | tostring] as $have | $m | split(",") | map(select(length > 0 and (. as $x | $have | index($x) | not))) | unique | join(",")' "$tmp")
  gh_items "$REPO" "$missing" >>"$tmp"
  if [[ -s $tmp ]]; then jq -s 'unique_by(.n)' "$tmp" >"$CACHE_FILE"; fi
  rm -f "$tmp"
}

# ── rendering ──────────────────────────────────────────────────────
list() { # cached|fresh
  [[ $1 == fresh ]] && fetch
  [[ -s $CACHE_FILE ]] || return 0
  jq -r --arg branch "${GHV_BRANCH:-}" --arg m "${GHV_MENTIONS:-}" "$GH_JQ_LIB"'
    ($m | split(",") | map(select(length > 0) | tonumber)) as $ms
    | ($branch | if length > 0 then tonumber else null end) as $b
    | map(.n as $n | . + { rank: (if $n == $b then [0, 0]
                       elif ($ms | index($n)) != null then [1, ($ms | index($n))]
                       else [2, -(.u | fromdate)] end) })
    | sort_by(.rank) | .[]
    | (if .rank[0] == 0 then rgb("210;153;34") + "" + reset
       elif .rank[0] == 1 then rgb("86;182;194") + "󰚩" + reset else " " end) as $mark
    | "\(.n)\t\($mark) \(icon) \(rgb("139;148;158"))\("#\(.n)" | " " * (5 - length) + .)\(reset)  \(.title)"
  ' "$CACHE_FILE"
}

cache_key() { jq -r --argjson n "$1" "$GH_JQ_LIB"'.[] | select(.n == $n) | ckey' "$CACHE_FILE" 2>/dev/null; }

preview() {
  cat "$(gh_rendered "$REPO" "$1" "${FZF_PREVIEW_COLUMNS:-80}" "$(cache_key "$1")" cached)"
}

view() {
  local w f; w=$(tput cols 2>/dev/null || echo 80)
  printf '%sloading #%s…%s' "$D" "$1" "$R"
  f=$(gh_rendered "$REPO" "$1" "$w" "$(cache_key "$1")" fresh)
  printf '\r\e[K'
  less -R "$f"
}

item_type() {
  local t; t=$(jq -r --argjson n "$1" '.[] | select(.n == $n) | .t' "$CACHE_FILE" 2>/dev/null)
  [[ -n $t ]] && echo "$t" || { gh pr view "$1" -R "$REPO" --json number >/dev/null 2>&1 && echo pr || echo issue; }
}

url() {
  local u; u=$(jq -r --argjson n "$1" '.[] | select(.n == $n) | .url' "$CACHE_FILE" 2>/dev/null)
  echo "${u:-https://github.com/$REPO/issues/$1}"
}

# ── subcommands ────────────────────────────────────────────────────
case "${1:-}" in
  list) list "$2"; exit ;;
  preview) preview "$2"; exit ;;
  view) view "$2"; exit ;;
  diff) [[ $(item_type "$2") == pr ]] && GH_FORCE_TTY=1 gh pr diff "$2" -R "$REPO" --color=always | less -R; exit ;;
  url) url "$2"; exit ;;
esac

# ── picker ─────────────────────────────────────────────────────────
[[ -n $REPO ]] || { gh_no_repo "$PWD"; exit 0; }
STATE=$CACHE/open
mkdir -p "$STATE"
if [[ -n ${HERDR_PANE_ID:-} && -n ${GHV_SRC:-} ]]; then
  echo "$GHV_SRC" >"$STATE/${HERDR_PANE_ID//:/_}"
  trap 'rm -f "$STATE/${HERDR_PANE_ID//:/_}"' EXIT
fi
export GHV_REPO=$REPO GHV_BRANCH=$(branch_issue) GHV_MENTIONS=$(mentions)

KEYS="$D⏎ view  ^d diff  ^o web  ^y url
^/ preview  esc close$R"
list cached | fzf --ansi --delimiter=$'\t' --with-nth=2.. --layout=reverse --highlight-line --track \
  --prompt=$'  ' --pointer='▌' --header="$KEYS" --header-first \
  --preview="bash '$SELF' preview {1}" --preview-window='down,60%,border-top,wrap,noinfo' \
  --bind="start:reload-sync(bash '$SELF' list fresh)" \
  --bind="enter:execute(bash '$SELF' view {1})" \
  --bind="ctrl-d:execute(bash '$SELF' diff {1})" \
  --bind="ctrl-o:execute-silent(xdg-open \"\$(bash '$SELF' url {1})\" >/dev/null 2>&1 &)" \
  --bind="ctrl-y:execute-silent(bash '$SELF' url {1} | wl-copy)+change-header(copied the URL of #{1}
^/ preview  esc close)" \
  --bind="ctrl-/:toggle-preview"
exit 0
