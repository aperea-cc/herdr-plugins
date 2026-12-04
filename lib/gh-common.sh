# Shared by the gh.view and issue.pool Herdr plugins: colors, Nerd Font icons,
# and the rendering of an issue or pull request used by previews and full views.
#
# Source it, or run it:  bash gh-common.sh preview <repo> <N> [<key>]
#   prints the rendering of #N at $FZF_PREVIEW_COLUMNS, cached under the key
#   the caller knows (jq ckey: last-updated time and open blockers), so a stale
#   cache is not reused.

# less shows Private Use Area glyphs (Nerd Font icons) as <U+XXXX> unless told they print.
export LESSUTFCHARDEF=E000-F8FF:p,F0000-FFFFD:p,100000-10FFFD:p

GH_RENDER_CACHE=${XDG_CACHE_HOME:-$HOME/.cache}/gh-view/render

# ── colors and icons ───────────────────────────────────────────────
R=$'\e[0m' B=$'\e[1m' D=$'\e[2m'
GRN=$'\e[38;2;63;185;80m' PUR=$'\e[38;2;163;113;247m' RED=$'\e[38;2;248;81;73m'
GRY=$'\e[38;2;139;148;158m' YEL=$'\e[38;2;210;153;34m' CYN=$'\e[38;2;86;182;194m'

ICON_ISSUE_OPEN=$'' ICON_ISSUE_CLOSED=$''
ICON_PR_OPEN=$'' ICON_PR_DRAFT=$'' ICON_PR_MERGED=$'' ICON_PR_CLOSED=$''
ICON_PIN=$'' ICON_AGENT=$'\U000f06a9' ICON_BLOCKED=$'\uf4f4' ICON_PARENT=$'\U000f160e' ICON_ME=$'' ICON_BRANCH=$'' ICON_EYE=$''

# jq helpers over a normalized item {n, t: issue|pr, s: open|closed|merged|draft, u: updatedAt,
# blk: open blockedBy issue numbers, ...}
GH_JQ_LIB='
def rgb($c): "\u001b[38;2;\($c)m";
def reset: "\u001b[0m";
def grey: rgb("139;148;158");
def icon: {
  "issue/open": ["63;185;80", ""], "issue/closed": ["163;113;247", ""],
  "pr/open": ["63;185;80", ""], "pr/draft": ["139;148;158", ""],
  "pr/merged": ["163;113;247", ""], "pr/closed": ["248;81;73", ""]
}["\(.t)/\(.s)"] | rgb(.[0]) + .[1] + reset;
# cache key of a rendering: closing a blocker leaves the updatedAt of the blocked issue as is
def ckey: .u + ((.blk // []) | if length > 0 then "+b" + (map(tostring) | join(",")) else "" end);
def num($w): grey + ("#\(.n)" | " " * ($w - length) + .) + reset;
def ago: (now - (.u | fromdate)) as $d
  | if $d < 3600 then "\($d / 60 | floor)m" elif $d < 86400 then "\($d / 3600 | floor)h"
    elif $d < 604800 then "\($d / 86400 | floor)d" elif $d < 5184000 then "\($d / 604800 | floor)w"
    else "\($d / 2592000 | floor)mo" end;
'

# ── repository ─────────────────────────────────────────────────────
gh_repo_of() { # dir → owner/repo of its GitHub origin remote, or nothing
  local url; url=$(git -C "$1" remote get-url origin 2>/dev/null) || return 0
  url=${url%.git}
  [[ $url =~ github\.com[:/]([^/]+/[^/]+)$ ]] && echo "${BASH_REMATCH[1]}"
  return 0
}

gh_no_repo() { # dir → explain there is nothing to show, wait for a key
  printf '%sno GitHub repo here%s\n%s%s%s\n\n' "$B" "$R" "$D" "$1" "$R"
  read -rsn1 -p "press any key…"
}

# ── GitHub items ───────────────────────────────────────────────────
GH_FIELDS='number title url state updatedAt body author { login } labels(first: 20) { nodes { name } } comments { totalCount }'
GH_ISSUE_FIELDS="$GH_FIELDS blockedBy(first: 50) { nodes { number state } }"
GH_NORMALIZE='{
  n: .number, url, title, body, u: .updatedAt,
  t: (if .__typename == "PullRequest" then "pr" else "issue" end),
  s: (if .__typename == "PullRequest" then
        (if .state == "MERGED" then "merged" elif .state == "CLOSED" then "closed"
         elif .isDraft then "draft" else "open" end)
      else (.state | ascii_downcase) end),
  author: (.author.login // "ghost"), labels: [.labels.nodes[].name], c: .comments.totalCount,
  blk: [(.blockedBy.nodes // [])[] | select(.state == "OPEN") | .number] }'

gh_items() { # repo N[,N…] → normalized items, one JSON object per line
  local q="" n
  for n in ${2//,/ }; do
    q+=" n$n: issueOrPullRequest(number: $n) { __typename ... on Issue { $GH_ISSUE_FIELDS } ... on PullRequest { $GH_FIELDS isDraft } }"
  done
  [[ -n $q ]] || return 0
  gh api graphql -f query="query { repository(owner: \"${1%/*}\", name: \"${1#*/}\") { $q } }" \
    --jq ".data.repository[] | select(. != null) | $GH_NORMALIZE"
}

# ── rendering ──────────────────────────────────────────────────────
gh_header() { # width < item JSON → header lines
  jq -r --argjson w "$1" "$GH_JQ_LIB"'
    "\(icon) \u001b[1m\(.title)\(reset) \(grey)#\(.n)\(reset)",
    "\u001b[2m\(if .t == "pr" then "Pull request" else "Issue" end) · \(.s) ·  \(.author) ·  \(.c) ·  \(ago) ago\(reset)",
    (if (.blk | length) > 0 then rgb("248;81;73") + "\uf4f4 Blocked by " + (.blk | map("#\(.)") | join(" · ")) + reset else empty end),
    (if (.labels | length) > 0 then (.labels | map("\u001b[2m \(.)\(reset)") | join("  ")) else empty end),
    "\u001b[2m" + ("─" * $w) + reset'
}

gh_review_comments() { # repo N → inline review comments on a PR, oldest first
  gh api --paginate "repos/$1/pulls/$2/comments" 2>/dev/null --jq '.[] |
    "\u001b[1m\(.user.login)\u001b[0m \u001b[2mon \(.path):\(.line // .original_line // "?") · \(.created_at[:10])\u001b[0m",
    (.body | split("\n") | map("  " + .) | join("\n")), ""' |
    { IFS= read -r first || exit 0; printf '\n%s── Review comments ──%s\n\n%s\n' "$B" "$R" "$first"; cat; }
}

gh_render() { # repo N width → the item as shown by every preview and full view
  local item kind
  item=$(gh_items "$1" "$2")
  [[ -n $item ]] || { echo "#$2 not found in $1"; return 1; }
  gh_header "$3" <<<"$item"
  kind=$(jq -r .t <<<"$item")
  # gh renders the Markdown. Its first two lines (title, state) and its Labels
  # line are left out: the header above shows them.
  GH_FORCE_TTY=$3 gh "$kind" view "$2" -R "$1" --comments 2>&1 | tail -n +3 |
    awk 'NR <= 12 && /^(\033\[[0-9;]*m)?Labels: / { next } { print }'
  [[ $kind == pr ]] && gh_review_comments "$1" "$2"
  return 0
}

gh_rendered() { # repo N width key cached|fresh → path of the rendering
  local f=$GH_RENDER_CACHE/${1//\//_}-$2-${4:-unknown}-$3
  mkdir -p "$GH_RENDER_CACHE"
  if [[ $5 == fresh || ! -s $f ]]; then
    # drop renderings of an older version of the item
    find "$GH_RENDER_CACHE" -name "${1//\//_}-$2-*" ! -name "${1//\//_}-$2-${4:-unknown}-*" -delete
    gh_render "$1" "$2" "$3" >"$f.$$" && mv "$f.$$" "$f"
    rm -f "$f.$$"
  fi
  echo "$f"
}

if [[ ${BASH_SOURCE[0]} == "$0" && ${1:-} == preview ]]; then
  cat "$(gh_rendered "$2" "$3" "${FZF_PREVIEW_COLUMNS:-80}" "${4:-}" cached)"
fi
