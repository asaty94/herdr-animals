#!/bin/bash
# animals.sh の割り当てを、herdr の代役（tests/fake-herdr）で確かめる。使い方: bash tests/run.sh
cd "$(dirname "$0")/.." || exit 1
tmp=$(mktemp -d)
trap 'rm -rf "$tmp"' EXIT
export FAKE_DIR="$tmp/fake" HERDR_BIN_PATH="$PWD/tests/fake-herdr" HERDR_PLUGIN_ROOT="$PWD"
export HERDR_PLUGIN_CONFIG_DIR="$tmp/config" HERDR_PLUGIN_STATE_DIR="$tmp/state" HERDR_PLUGIN_ID=test.animals
export CLAUDE_CONFIG_DIR="$tmp/claude"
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
said() { # 作業フォルダ 記録の名前 モデル...
  local dir="$CLAUDE_CONFIG_DIR/projects/$(printf '%s' "$1" | sed 's/[^A-Za-z0-9]/-/g')" file=$2 model
  mkdir -p "$dir"
  shift 2
  for model in "$@"; do
    jq -cn --arg m "$model" '{type: "assistant", message: {model: $m}}' >>"$dir/$file.jsonl"
    echo '{"type":"user"}' >>"$dir/$file.jsonl"
  done
}
said /work/a.b s1 claude-sonnet-4-5-20250929 claude-opus-5-5 '<synthetic>'
agents 't7\tp7\tclaude\t/work/a.b\nt8\tp8\tkiro\t/work/a.b\nt9\tp9\tclaude\t/work/none\n'
run
check "Claude Code はモデルを名前の後ろに付ける" "$(shown p7)" "🐶 claude(opus5-5)"
check "Claude Code 以外にはモデルを付けない" "$(shown p8)" "🐱 kiro"
check "記録がなければモデルを付けない" "$(shown p9)" "🐼 claude"
sleep 1
said /work/a.b s2 claude-haiku-4-5
run
check "モデルが変わったら名前を直す" "$(shown p7)" "🐶 claude(haiku4-5)"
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
