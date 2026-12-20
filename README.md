# 大軍の旗

数千の兵がぶつかる歴史風リアルタイム戦略ゲーム(オリジナル作品)。絵・音・音楽はすべてプログラムで生成しています。

## ブラウザで遊ぶ (インストール不要)
https://benkyou-no-app.github.io/taigun-no-hata/

スマホ(横向き)でもPCでも遊べます。オンライン対戦は2〜4人。ブラウザ版はブラウザ版どうし、Windows版はWindows版どうしで遊べます。対戦相手にはIPアドレスが伝わります。

## すぐ遊ぶ (Windows)
1. [TaigunNoHata-Windows.zip](https://github.com/benkyou-no-app/taigun-no-hata/raw/download/TaigunNoHata-Windows.zip) をダウンロード
2. ZIPを右クリックして「すべて展開」
3. `TaigunNoHata.exe` をダブルクリック

操作とルールは [遊び方.txt](遊び方.txt) を参照。

## 開発
[Godot 4.8](https://godotengine.org/download)(無料)でこのフォルダを開く。配布版は `tools/pack.gd` で作る。

## テスト
`Godot_v4.8-stable_win64_console.exe --headless --path <このフォルダ> -- --test`
