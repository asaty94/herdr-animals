#!/bin/bash
# animals.sh の割り当てを、herdr の代役（tests/fake-herdr）で確かめる。使い方: bash tests/run.sh
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_DIR="$tmp/fake" HERDR_BIN_PATH="$PWD/tests/fake-herdr" HERDR_PLUGIN_ROOT="$PWD"
export HERDR_PLUGIN_CONFIG_DIR="$tmp/config" HERDR_PLUGIN_STATE_DIR="$tmp/state" HERDR_PLUGIN_ID=test.animals
export CLAUDE_CONFIG_DIR="$tmp/claude" CODEX_HOME="$tmp/codex" KIRO_HOME="$tmp/kiro" HOME="$tmp/home"
unset XDG_DATA_HOME
mkdir -p "$FAKE_DIR/shown" "$HERDR_PLUGIN_CONFIG_DIR"
fail=0

agents() { printf '%b' "$1" >"$FAKE_DIR/agents.tsv"; }
run() { : >"$FAKE_DIR/calls"; bash animals.sh; }
shown() { cat "$FAKE_DIR/shown/$1" 2>/dev/null; }
check() { # 説明 実際 期待
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "NG   $1: 「$2」（期待は「$3」）"; fail=1; fi
}

printf '# コメント\n🐶 🐱\n🐼 # 行末コメント\n🐶\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"

agents 't1\tp1\tclaude\nt2\tp2\tkiro\n'
run
check "1 番目のエージェントに 1 番目の動物" "$(shown p1)" "🐶 claude"
check "2 番目のエージェントに 2 番目の動物" "$(shown p2)" "🐱 kiro"

run
check "変化がなければ何も送らない" "$(cat "$FAKE_DIR/calls")" ""

agents 't2\tp2\tkiro\nt3\tp3\tcodex\n'
run
check "終わったエージェントのペインから名前を消す" "$(shown p1)" ""
check "動いているエージェントの動物は変わらない" "$(shown p2)" "🐱 kiro"
check "空いた動物のうち、いちばん先のものを使う" "$(shown p3)" "🐶 codex"

agents 't2\tp2\tclaude\nt3\tp3\tcodex\n'
run
check "エージェントの種類が変わったら、同じ動物のまま名前を直す" "$(shown p2)" "🐱 claude"

agents 't2\tp2\tclaude\nt3\tp3\tcodex\nt4\tp4\tkiro\nt5\tp5\tkiro\n'
run
check "3 番目の動物" "$(shown p4)" "🐼 kiro"
check "動物が足りなければ印を付ける" "$(shown p5)" "🐾 kiro"

agents 't2\tp2\tclaude\nt3\tp3\tcodex\nt5\tp5\tkiro\nt6\tp6\tkiro\n'
run
check "動物が空いても、印のエージェントはそのまま" "$(shown p5)" "🐾 kiro"
check "空いた動物は新しいエージェントに付く" "$(shown p6)" "🐼 kiro"

printf '🐶 🐱 🐼\noverflow=👣 # 印を変える\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
run
check "印は設定で変えられる" "$(shown p5)" "👣 kiro"

printf '🐶 🐱 🐼 🦊\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
run
check "動物を増やしても、見直しだけでは印のまま" "$(shown p5)" "🐾 kiro"
: >"$FAKE_DIR/calls"; bash animals.sh fill
check "fill は、印のエージェントに空いた動物を付ける" "$(shown p5)" "🦊 kiro"
check "fill は、ほかの動物を変えない" "$(shown p2) $(shown p3) $(shown p6)" "🐱 claude 🐶 codex 🐼 kiro"

agents 't2\tp2\tclaude\nt3\tp3\tcodex\n'
printf '# コメント\n🐶 🐱\n🐼 # 行末コメント\n🐶\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
run

touch "$FAKE_DIR/fail"
run
rm "$FAKE_DIR/fail"
check "一覧を取れないときは何も変えない" "$(cat "$FAKE_DIR/calls")$(shown p2)" "🐱 claude"

touch "$FAKE_DIR/broken"
run
rm "$FAKE_DIR/broken"
check "一覧の形が違うときも何も変えない" "$(cat "$FAKE_DIR/calls")$(shown p2)" "🐱 claude"

agents 't2\tp2\tclaude\nt3\tp3\tcodex\n'
printf '🦊\n🐶\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
run
check "設定に残った動物はそのまま" "$(shown p3)" "🐶 codex"
check "設定から消えた動物は、順番に従って付け直す" "$(shown p2)" "🦊 claude"

: >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
run
check "動物が空なら元の名前に戻す" "$(shown p2)$(shown p3)" ""

rm "$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
agents 't7\tp7\tclaude\n'
run
check "設定がなければ、一覧の先頭から作る" "$(shown p7)" "🐶 claude"
check "作った設定は 12 匹" "$(sed 's/#.*//' "$HERDR_PLUGIN_CONFIG_DIR/animals.conf" | grep -v overflow | wc -w | tr -d ' ')" "12"

# Claude Code のモデル。会話の記録（作業フォルダごと）のいちばん新しい応答から読む。
said() { # 作業フォルダ 記録の名前 モデル[/effort]...
  local dir="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')" file=$2 model effort
  mkdir -p "$dir"
  shift 2
  for model in "$@"; do
    effort=""
    [ "${model#*/}" = "$model" ] || effort=${model#*/}
    jq -cn --arg m "${model%%/*}" --arg e "$effort" \
      '{type: "assistant", message: {model: $m}} + (if $e == "" then {} else {effort: $e} end)' >>"$dir/$file.jsonl"
    echo '{"type":"user"}' >>"$dir/$file.jsonl"
  done
}
said /work/a.b s1 claude-sonnet-4-5-20250929 claude-opus-5-5 '<synthetic>'
agents 't7\tp7\tclaude\t/work/a.b\nt8\tp8\tkiro\t/work/a.b\nt9\tp9\tclaude\t/work/none\n'
run
check "Claude Code はモデルを名前の後ろに付ける" "$(shown p7)" "🐶 claude(opus5-5)"
check "そのエージェントの記録がなければ、ほかの記録があっても付けない" "$(shown p8)" "🐱 kiro"
check "記録がなければモデルを付けない" "$(shown p9)" "🐼 claude"
sleep 1
said /work/a.b s2 claude-haiku-4-5
run
check "モデルが変わったら名前を直す" "$(shown p7)" "🐶 claude(haiku4-5)"
said /work/a.b s2 claude-haiku-4-5/high
run
check "effort が分かれば、モデルの後ろに付ける" "$(shown p7)" "🐶 claude(haiku4-5/high)"

# Codex。rollout の記録のうち作業フォルダが同じもので、最後の turn_context から読む。
turn() { # ファイル 作業フォルダ モデル effort
  mkdir -p "$(dirname "$1")"
  jq -cn --arg c "$2" --arg m "$3" --arg e "$4" \
    '{type: "turn_context", payload: ({cwd: $c, model: $m} + (if $e == "" then {} else {effort: $e} end))}' >>"$1"
  echo '{"type":"response_item","payload":{}}' >>"$1"
}
cx="$CODEX_HOME/sessions/2026/12/11"
turn "$cx/rollout-1.jsonl" /work/c gpt-5 low
turn "$cx/rollout-1.jsonl" /work/c gpt-5.5 xhigh
turn "$cx/rollout-2.jsonl" /work/other gpt-6.2-sol high
agents 't7\tp7\tcodex\t/work/c\nt8\tp8\tcodex\t/work/none\n'
run
check "Codex は最後の turn_context のモデルと effort を付ける" "$(shown p7)" "🐶 codex(gpt-5.5/xhigh)"
check "作業フォルダの合う記録がなければ付けない" "$(shown p8)" "🐱 codex"
sleep 1
turn "$cx/rollout-3.jsonl" /work/c gpt-5 ""
run
check "Codex でも、いちばん新しい記録を使う。effort がなければモデルだけ" "$(shown p7)" "🐶 codex(gpt-5)"

# kiro-cli。sessions/cli/*.json を先に見て、なければ data.sqlite3 を見る。
mkdir -p "$KIRO_HOME/sessions/cli"
jq -n '{cwd: "/work/k", session_state: {rts_model_state: {model_info: {model_id: "claude-sonnet-4.5"}}}}' >"$KIRO_HOME/sessions/cli/a.json"
jq -n '{cwd: "/work/k2", session_state: {rts_model_state: {model_info: {model_id: "auto"}, effort: "max"}}}' >"$KIRO_HOME/sessions/cli/b.json"
agents 't7\tp7\tkiro\t/work/k\nt8\tp8\tkiro\t/work/k2\n'
run
check "kiro-cli は claude- を省いたモデルを付ける" "$(shown p7)" "🐶 kiro(sonnet4.5)"
check "kiro-cli でも effort が記録にあれば付ける" "$(shown p8)" "🐱 kiro(auto/max)"
if command -v sqlite3 >/dev/null; then
  case "$(uname)" in Darwin) db="$HOME/Library/Application Support/kiro-cli" ;; *) db="$HOME/.local/share/kiro-cli" ;; esac
  mkdir -p "$db"
  sqlite3 "$db/data.sqlite3" "CREATE TABLE conversations_v2 (key TEXT, conversation_id TEXT, value TEXT, created_at INTEGER, updated_at INTEGER);
    INSERT INTO conversations_v2 VALUES ('/work/it''s', 'a', '{\"model_info\":{\"model_id\":\"claude-opus-4.6\"}}', 1, 1);
    INSERT INTO conversations_v2 VALUES ('/work/it''s', 'b', '{\"model_info\":{\"model_id\":\"claude-haiku-4.5\"}}', 2, 2);"
  agents "t7\tp7\tkiro\t/work/it's\n"
  run
  check "kiro-cli はセッションのファイルがなければデータベースの新しい会話から読む" "$(shown p7)" "🐶 kiro(haiku4.5)"
fi

agents 't7\tp7\tclaude\n'
run

# 選ぶ画面。キー入力を流し込み、保存された設定を見る。
chosen() { sed -e 's/#.*//' -e '/^overflow/d' -e '/^$/d' "$HERDR_PLUGIN_CONFIG_DIR/animals.conf"; }
pick() { printf '%b' "$1" | bash picker.sh >/dev/null; }

printf '🐶 🐱\noverflow=👣\n' >"$HERDR_PLUGIN_CONFIG_DIR/animals.conf"
pick 'jj \n'
check "チェックした動物は末尾に入る" "$(chosen)" "🐶 🐱 🐼"
check "保存しても、足りないときの印は残る" "$(grep '^overflow' "$HERDR_PLUGIN_CONFIG_DIR/animals.conf")" "overflow=👣"
pick 'jjjt\n'
check "t でチェックしていない動物を先頭に入れる" "$(chosen)" "🦊 🐶 🐱 🐼"
pick 'jjt\n'
check "t でチェック済みの動物を先頭へ移す" "$(chosen)" "🐱 🦊 🐶 🐼"
pick 'J\n'
check "J で 1 つ下へ" "$(chosen)" "🦊 🐱 🐶 🐼"
pick '\033[B\033[BK\n'
check "矢印キーで移動し、K で 1 つ上へ" "$(chosen)" "🦊 🐶 🐱 🐼"
pick ' \n'
check "チェックを外す" "$(chosen)" "🐶 🐱 🐼"
pick ' q'
check "q でやめたら保存しない" "$(chosen)" "🐶 🐱 🐼"
pick ' '
check "入力が切れたら保存しない" "$(chosen)" "🐶 🐱 🐼"
check "保存すると、その場で名前に反映する" "$(shown p7)" "🐶 claude"

exit $fail
