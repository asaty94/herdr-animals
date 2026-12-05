#!/bin/bash
# 動いているすべてのエージェントに動物の絵文字を割り当て、
# Agents 一覧のエージェント名を「🐶 kiro」の形にする。
# Claude Code は会話の記録からモデルを読み、「🐶 claude(opus5-5)」の形にする。
#
#   animals.sh        割り当てを見直す（イベントのたびに呼ばれる）
#   animals.sh fill   見直したうえで、動物が足りず印（🐾）が付いたエージェントにも、空いた動物を付ける
#   animals.sh pick   動物を選ぶ画面を開く
set -u
. "$(dirname "$0")/lib.sh"
jq=$(command -v jq || echo /opt/homebrew/bin/jq)
mode="${1:-}"

if [ "$mode" = pick ]; then
  # アクションは画面を持たないので、選ぶ画面（picker.sh）を herdr に開いてもらう。
  exec "$herdr" plugin pane open --plugin "$plugin_id" --entrypoint picker --focus >/dev/null
fi

state="$state_dir/assigned.tsv" # 端末ID <TAB> ペインID <TAB> 動物（足りなかったときは -）
lock="$state_dir/lock"
mkdir -p "$state_dir"
ensure_conf

# イベントが続けて来ても、割り当てが競合しないよう 1 つずつ動かす。
tries=0
until mkdir "$lock" 2>/dev/null; do
  tries=$((tries + 1))
  if [ "$tries" -ge 50 ]; then # 5 秒待っても空かなければ、残った古いロックとみなす
    rmdir "$lock" 2>/dev/null
    tries=0
  fi
  sleep 0.1
done
trap 'rmdir "$lock" 2>/dev/null' EXIT

# 一覧を取れなかったときは何も変えない（全員の動物を消してしまわないため）。
listed=$("$herdr" agent list) || exit 1
# 区切りは US（\x1f）。タブだと、空の欄が read で詰められてしまう。
sep=$'\x1f'
live=$(printf '%s' "$listed" | "$jq" -er '.result.agents | if type == "array" then .[] else error("agents がない") end | [.terminal_id, .pane_id, .agent, (.display_agent // ""), (.cwd // "")] | map(tostring | gsub("[\u001f\n]"; " ")) | join("\u001f")' 2>/dev/null)
# jq -e は、一覧が空のとき 4 を返す。それ以外の失敗（JSON でない、agents がない）は中止する。
case $? in 0 | 4) ;; *) exit 1 ;; esac

animals=$(read_animals)
overflow=$(read_overflow)
count=$(printf '%s\n' "$animals" | awk 'NF' | wc -l | tr -d ' ')

touch "$state"
old=$(cat "$state")
new=""
used=""

# Claude Code の会話の記録から、いちばん新しい応答のモデルを「opus5-5」の形で返す。分からなければ空。
# 記録は「~/.claude/projects/作業フォルダの英数字以外を - にした名前/」にある。同じフォルダで
# 複数の Claude Code が動いているときは、最後に書かれた記録のモデルになる。
claude_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
claude_model() {
  local dir file model
  [ -n "$1" ] || return
  dir="$claude_dir/projects/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')"
  file=$(ls -t "$dir"/*.jsonl 2>/dev/null | head -n 1)
  [ -n "$file" ] || return
  model=$(grep -F '"type":"assistant"' "$file" | tail -n 20 |
    "$jq" -r 'select(.type == "assistant") | .message.model // empty' 2>/dev/null | grep -v '^<' | tail -n 1)
  # claude-opus-5-5 → opus5-5、claude-sonnet-4-5-20250929 → sonnet4-5
  printf '%s' "$model" | sed -E 's/^claude-//; s/-[0-9]{8}$//; s/^([a-z]+)-([0-9])/\1\2/'
}

# エージェントの名前。Claude Code でモデルが分かれば、名前の後ろに付ける。
agent_name() {
  local model
  [ "$1" = claude ] && model=$(claude_model "$2")
  if [ -n "${model:-}" ]; then echo "$1($model)"; else echo "$1"; fi
}

report() { "$herdr" pane report-metadata "$1" --source "$plugin_id" "${@:2}" </dev/null >/dev/null 2>&1; }

# そのエージェントに付けたままにする動物を返す。なければ空。
kept() {
  local animal
  animal=$(printf '%s\n' "$old" | awk -F'\t' -v t="$1" '$1 == t { print $3; exit }')
  if [ "$animal" = - ]; then
    [ "$mode" = fill ] || echo -
  elif [ -n "$animal" ] && printf '%s\n' "$animals" | grep -qxF "$animal"; then
    echo "$animal"
  fi
}

# 1. いなくなったエージェントのペインから、絵文字付きの名前を消す。
while IFS=$'\t' read -r term pane animal; do
  [ -n "$term" ] || continue
  printf '%s\n' "$live" | cut -d"$sep" -f1 | grep -qxF "$term" || report "$pane" --clear-display-agent
done <<<"$old"

# 2. すでに決まっている動物を「使用中」にする。
while IFS=$sep read -r term pane agent shown cwd; do
  [ -n "$term" ] || continue
  animal=$(kept "$term")
  [ -z "$animal" ] || [ "$animal" = - ] || used="$used$animal"$'\n'
done <<<"$live"

# 3. 動いているエージェントに動物を決めて、名前を送る。
while IFS=$sep read -r term pane agent shown cwd; do
  [ -n "$term" ] || continue
  if [ "$count" -eq 0 ]; then # 動物を 1 つも選んでいなければ、元の名前に戻す
    [ -z "$shown" ] || report "$pane" --clear-display-agent
    continue
  fi
  animal=$(kept "$term")
  if [ -z "$animal" ]; then
    # 使われていない動物のうち、いちばん先のもの。なければ、足りないときの印。
    animal=$(printf '%s\n' "$animals" | grep -vxF -f <(printf '%s' "$used") | head -n 1)
    if [ -n "$animal" ]; then used="$used$animal"$'\n'; else animal=-; fi
  fi
  new="$new$term"$'\t'"$pane"$'\t'"$animal"$'\n'
  name=$(agent_name "$agent" "$cwd")
  if [ "$animal" = - ]; then want="$overflow $name"; else want="$animal $name"; fi
  [ "$shown" = "$want" ] || report "$pane" --display-agent "$want"
done <<<"$live"

printf '%s' "$new" >"$state.tmp" && mv "$state.tmp" "$state"
