# Shared helpers of issue.pool; sourced, not run.
#
# Works on the repository of $ISSUE_POOL_CWD (the focused pane's directory, set by
# open.sh), or of the current directory. From a pool slot or any other worktree,
# that is the main checkout. Settings: $CONFIG_DIR/config.env, see config.example.env.
P_ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)"
H="${HERDR_BIN_PATH:-herdr}"
# shellcheck source=../lib/gh-common.sh
source "$P_ROOT/../lib/gh-common.sh"

CONFIG_DIR=${HERDR_PLUGIN_CONFIG_DIR:-$("$H" plugin config-dir issue.pool 2>/dev/null)}
POST_SWITCH=$CONFIG_DIR/post-switch
POOL_MAX=4 POOL_DIR="" BASE_BRANCH=""
# shellcheck source=/dev/null
[[ -f $CONFIG_DIR/config.env ]] && source "$CONFIG_DIR/config.env"

common=$(git -C "${ISSUE_POOL_CWD:-$PWD}" rev-parse --path-format=absolute --git-common-dir 2>/dev/null) || true
REPO=${common:+$(dirname "$common")}
GH_REPO=${REPO:+$(gh_repo_of "$REPO")}
if [[ -n $GH_REPO ]]; then
  POOL_DIR=${POOL_DIR:-$HOME/.herdr/worktrees/$(basename "$REPO")}
  if [[ -z $BASE_BRANCH ]]; then
    BASE_BRANCH=$(git -C "$REPO" symbolic-ref --quiet --short refs/remotes/origin/HEAD 2>/dev/null) || true
    BASE_BRANCH=${BASE_BRANCH#origin/}
    BASE_BRANCH=${BASE_BRANCH:-main}
  fi
fi
unset common

slugify() {
  local s
  s=$(tr '[:upper:]' '[:lower:]' | sed -E 's/[^a-z0-9]+/-/g; s/^-+|-+$//g')
  (( ${#s} > 40 )) && { s=${s:0:41}; s=${s%-*}; }
  printf '%s\n' "$s"
}

# worktrees as TSV: path, branch, open workspace id ("" when closed)
worktrees_tsv() {
  "$H" worktree list --cwd "$REPO" |
    jq -r '.result.worktrees[] | [.path, (.branch // "(detached)"), (.open_workspace_id // "")] | @tsv'
}

# pool slots as TSV: path, branch, workspace id, state (open|free|dirty)
slots_tsv() {
  worktrees_tsv | while IFS=$'\t' read -r path branch ws; do
    [[ $path =~ ^"$POOL_DIR"/slot-[0-9]+$ ]] || continue
    if [[ -n $ws ]]; then state=open
    elif [[ -n $(git -C "$path" status --porcelain 2>/dev/null) ]]; then state=dirty
    else state=free; fi
    printf '%s\t%s\t%s\t%s\n' "$path" "$branch" "$ws" "$state"
  done | sort
}

# human-readable pool summary, used as picker header and on "pool full"
slots_summary() {
  local n=0 path branch ws state col
  while IFS=$'\t' read -r path branch ws state; do
    n=$((n + 1))
    case $state in open) col=$GRN ;; dirty) col=$YEL ;; *) col=$GRY ;; esac
    [[ $branch =~ ^([0-9]+)(-.*)$ ]] && branch="$GRY${BASH_REMATCH[1]}$R${BASH_REMATCH[2]}"
    printf '  %-7s %s%-6s%s %s\n' "$(basename "$path")" "$col" "$state" "$R" "$branch"
  done < <(slots_tsv)
  for ((i = n; i < POOL_MAX; i++)); do printf '  %s%-7s %-6s %s%s\n' "$D" "slot-?" "free" "(not created yet)" "$R"; done
}

# open issues as TSV: number, preview cache key (jq ckey), display line. ready-for-agent
# first: leaves, then parents (with open sub-issues), then blocked (with open blockedBy
# issues; blocked wins over parent); then mine, then the rest.
issues_tsv() {
  local me busy
  me=$(gh api user -q .login 2>/dev/null || echo "")
  busy=$(worktrees_tsv | awk -F'\t' '$2 ~ /^[0-9]+-/ {split($2,a,"-"); print a[1] "\t" $1}')
  gh issue list -R "$GH_REPO" --state open --limit 200 \
    --json number,title,labels,assignees,updatedAt,blockedBy,subIssues |
    jq -r --arg me "$me" --arg busy "$busy" "$GH_JQ_LIB"'
      ($busy | split("\n") | map(select(length > 0) | split("\t") | {(.[0]): (.[1] | split("/") | last)}) | add // {}) as $b
      | map(. + {
          n: .number, t: "issue", s: "open", u: .updatedAt,
          blk: [.blockedBy.nodes[] | select(.state == "OPEN") | .number],
          parent: ([.subIssues.nodes[] | select(.state == "OPEN")] | length > 0),
          agent: ([.labels[].name] | index("ready-for-agent") != null),
          mine:  ([.assignees[].login] | index($me) != null)
        })
      | map(. + {rank: (if .agent | not then 3 elif (.blk | length) > 0 then 2 elif .parent then 1 else 0 end)})
      | sort_by([.rank, (if .mine then 0 else 1 end), -.number])
      | .[]
      | ($b[.n | tostring]) as $slot
      | [ (.n | tostring), ckey,
          ( (if .rank == 2 then rgb("248;81;73") + "\uf4f4" + reset
             elif .rank == 1 then rgb("163;113;247") + "󱘎" + reset
             elif .agent then rgb("86;182;194") + "󰚩" + reset else " " end)
            + (if .mine then rgb("210;153;34") + "" + reset else " " end)
            + " \(icon) \(num(5))  "
            + (if $slot then rgb("63;185;80") + " \($slot)" + reset + "  " else "" end)
            + .title ) ]
      | @tsv'
}
