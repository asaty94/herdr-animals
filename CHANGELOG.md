# 変更履歴

## 0.4.0

- モデルに加えて effort も付ける（例: `🐶 claude(opus5-5/high)`）。
- Codex と kiro-cli にも、記録から読んだモデルと effort を付ける（例: `🐶 codex(gpt-5.5/xhigh)`）。kiro-cli は実物では確かめていない。

## 0.3.0

- Claude Code のエージェント名に、会話の記録から読んだモデルを付ける（例: `🐶 claude(opus5-5)`）。

## 0.2.0

- 動物を選ぶ画面（`asaty94.animals.pick`）を追加。チェックした動物だけを使い、画面の中で優先順位を変えられる。
- 動物が足りないときは、同じ動物を重ねて使う代わりに 🐾 を付ける。印は `animals.conf` の `overflow` で変えられる。
- 設定の見本（`animals.conf.example`）をやめ、初回は `catalog.txt` の先頭 12 匹を選んだ設定を作る。

## 0.1.0

- 最初の版。エージェント名の前に、設定の順番で動物の絵文字を付ける。
