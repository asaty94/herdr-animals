#!/bin/bash
# 動いているすべてのエージェントに動物の絵文字を割り当て、
# Agents 一覧のエージェント名を「🐶 kiro」の形にする。
# Claude Code・Codex・kiro-cli は記録からモデルと effort を読み、「🐶 claude(opus5-5/high)」の形にする。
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

# モデルの ID を表示の形にする。claude-opus-5-5 → opus5-5、claude-sonnet-4-5-20250929 → sonnet4-5、
# claude-sonnet-4.5 → sonnet4.5。claude- で始まらない ID（gpt-5、auto など）は、末尾の日付だけを省く。
short_model() {
  case "$1" in
    claude-*) printf '%s' "$1" | sed -E 's/^claude-//; s/-[0-9]{8}$//; s/^([a-z]+)-([0-9])/\1\2/' ;;
    *) printf '%s' "$1" | sed -E 's/-[0-9]{8}$//' ;;
  esac
}

# 以下の *_model は、作業フォルダ（$1）で動くエージェントの記録から、「モデル<TAB>effort」を返す。
# 分からなければ空、effort だけ分からなければ effort の欄が空。同じフォルダで複数のセッションが
# 動いているときは、最後に書かれた記録のものになる。

# Claude Code: 「~/.claude/projects/作業フォルダの英数字以外を - にした名前/*.jsonl」の、いちばん新しい応答。
claude_dir="${CLAUDE_CONFIG_DIR:-$HOME/.claude}"
claude_model() {
  local dir file
  dir="$claude_dir/projects/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')"
  file=$(ls -t "$dir"/*.jsonl 2>/dev/null | head -n 1)
  [ -n "$file" ] || return
  grep -F '"type":"assistant"' "$file" | tail -n 20 |
    "$jq" -r 'select(.type == "assistant" and ((.message.model // "<") | startswith("<") | not)) | [.message.model, (.effort // "")] | @tsv' 2>/dev/null | tail -n 1
}

# Codex: 「~/.codex/sessions/年/月/日/rollout-*.jsonl」のうち、作業フォルダが同じで、いちばん新しく書かれたもの。
# 手番ごとに書かれる turn_context の最後のものを読む。30 日より前の記録と、圧縮された記録（.zst）は見ない。
codex_dir="${CODEX_HOME:-$HOME/.codex}"
codex_model() {
  local file found
  while IFS= read -r file; do
    found=$(grep -F '"type":"turn_context"' "$file" | tail -n 1 |
      "$jq" -r --arg cwd "$1" 'select(.payload.cwd == $cwd and (.payload.model // "") != "") | [.payload.model, (.payload.effort // "")] | @tsv' 2>/dev/null)
    [ -n "$found" ] && { printf '%s\n' "$found"; return; }
  done < <(find "$codex_dir/sessions" -name 'rollout-*.jsonl' -mtime -30 -print0 2>/dev/null | xargs -0 ls -t 2>/dev/null | head -n 30)
}

# kiro-cli: 記録の形は公開されておらず、実物では確かめていない。
# 「~/.kiro/sessions/cli/*.json」のうち作業フォルダが同じでいちばん新しいものを読み、なければ
# data.sqlite3 の conversations_v2（作業フォルダごとの会話）を読む。effort は、記録にあれば出す。
kiro_dir="${KIRO_HOME:-$HOME/.kiro}"
case "$(uname)" in
  Darwin) kiro_db="$HOME/Library/Application Support/kiro-cli/data.sqlite3" ;;
  *) kiro_db="${XDG_DATA_HOME:-$HOME/.local/share}/kiro-cli/data.sqlite3" ;;
esac
kiro_pick='[.. | objects | .model_info?.model_id? // empty | strings] as $m | [.. | objects | (.effort? // .effort_level? // .reasoning_effort?) | strings] as $e
  | select($m | length > 0) | [$m[-1], ($e[-1] // "")] | @tsv'
kiro_model() {
  local file found key
  while IFS= read -r file; do
    found=$("$jq" -r --arg cwd "$1" "select(.cwd == \$cwd) | .session_state // {} | $kiro_pick" "$file" 2>/dev/null)
    [ -n "$found" ] && { printf '%s\n' "$found"; return; }
  done < <(ls -t "$kiro_dir"/sessions/cli/*.json 2>/dev/null | head -n 30)
  [ -f "$kiro_db" ] && command -v sqlite3 >/dev/null || return
  key=${1//\'/\'\'} # SQL の文字列の中では ' を '' と書く
  sqlite3 -readonly "$kiro_db" "SELECT value FROM conversations_v2 WHERE key = '$key' ORDER BY updated_at DESC LIMIT 1" 2>/dev/null |
    "$jq" -r "$kiro_pick" 2>/dev/null
}

# エージェントの名前。モデルが分かれば「名前(モデル/effort)」の形で後ろに付ける。
agent_name() {
  local found="" model effort
  if [ -n "$2" ]; then
    case "$1" in
      claude) found=$(claude_model "$2") ;;
      codex) found=$(codex_model "$2") ;;
      kiro | kiro-cli) found=$(kiro_model "$2") ;;
    esac
  fi
  IFS=$'\t' read -r model effort <<<"$found"
  model=$(short_model "$model")
  if [ -z "$model" ]; then
    echo "$1"
  elif [ -n "$effort" ]; then
    echo "$1($model/$effort)"
  else
    echo "$1($model)"
  fi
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
