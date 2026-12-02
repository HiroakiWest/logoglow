# logoglow

MacBook Pro（PROLED XDR ディスプレイ搭載モデル）の背面で光るリンゴマークを、
**ゆっくり明るく → ゆっくり暗く → しばらく消灯** と繰り返し明滅させる、小さな常駐プログラムです。

- 明るさの変化は macOS 自身が行います。logoglow は数秒に 1 回、合図を送るだけです。
- 常駐中に**ファイルへの書き込みはありません**。
- 負荷：logoglow 本体は CPU 約 0.1%、メモリ約 10 MB です。フェード中は macOS の明るさ管理プロセス（corebrightnessd）が平均約 2% 使います。

> **注意**：logoglow は macOS が公開していない内部の機能（CoreBrightness）を使っています。
> macOS を更新すると動かなくなることがあります。自己責任でお使いください。

---

## 動作環境

- 背面のリンゴマークが光る MacBook Pro（PROLED XDR ディスプレイ搭載の M5 Pro / M5 Max モデル）
- macOS 13 以降
- Xcode Command Line Tools（`clang`、`make`）

## 仕組み

macOS の明るさ管理プロセス（`corebrightnessd`）は、ロゴの明るさを
「基準の明るさ（nits）× Factor（0〜1）」で決めています。

画面が眠ったり起きたりしたときのイベントを送ると、macOS はこの Factor を
指定した秒数をかけて、なめらかに 1→0 または 0→1 へ動かします。

| イベント（`DisplayPowerStateEvent`） | 番号 | ロゴ | 画面 |
|---|---|---|---|
| DidWake（起きた） | 2 | Factor 0→1（点灯） | 影響なし |
| DidSleep（眠った） | 4 | Factor 1→0（消灯） | 影響なし |
| WillSleep（眠る直前） | 3 | — | **画面も暗くなる（使用禁止）** |

logoglow は、フェード時間（`LEPWMFactorFadeDuration`）と 2 / 4 のイベントを交互に送ります。

- LED の回路に直接書き込むことはありません。
- そのため、macOS との取り合いによるちらつきは起きません。
- 回路が NVRAM に記録する値も増えません。

### 点灯時の明るさ

点灯時の明るさは、macOS の「画面の明るさ → ロゴの明るさ」の対応表（`LEPWMBrightnessNitsMapping`）で決まります。
標準のままだと、明るい部屋では最大近く（1000 nits 前後）まで明るくなります。

そこで、最初に 1 回だけ `--setup` を実行し、次の 2 つを設定します。

- 対応表を一定の値（既定 100 nits、約 10%）にする
- 部屋の明るさに応じて下限を引き上げる制限（`LEPWMLuxToMinNitsRestrictionMapping`）を外す

この 2 つは macOS が `/var/root/Library/Preferences/com.apple.CoreBrightness.plist` に保存します。
**書き込みはこのときの 1 回だけ**で、常駐中は書き込みません。

## インストール

```sh
git clone git@github.com:HiroakiWest/logoglow.git
cd logoglow
make                # ビルド
make setup          # 点灯時の明るさを 100 nits に固定（初回のみ。明るさを変えるなら NITS=60 など）
make install        # ~/.local/bin に入れて、ログイン時に自動起動するよう登録し、起動する
```

`make setup` のあとも明るい部屋でロゴが明るいままなら、macOS の明るさ管理プロセスを再起動してください。
部屋の明るさによる下限が、新しい設定に変わるまで時間がかかることがあるためです。

```sh
sudo killall corebrightnessd
```

## 設定

明滅のテンポは `make install` に渡して変えます（単位は秒）。

```sh
make install RISE=5 FALL=5 OFF=5   # 既定: 5 秒で点灯 → 5 秒で消灯 → 5 秒消えたまま
make install RISE=10 FALL=10 OFF=20
```

点灯時の明るさは `make setup` で変えます（単位は nits。目安は 100 nits ≒ 10%）。

```sh
make setup NITS=60
```

## 状態の確認

```sh
make status        # または: ~/.local/bin/logoglow --status
```

```
mode=2 lux=180 applied=100 nits factor=0.53 output=58.3 nits
```

| 項目 | 意味 |
|---|---|
| `mode` | ロゴのモード（2 = 有効、0 = 消灯設定） |
| `lux` | 部屋の明るさ（照度センサーの値） |
| `applied` | 点灯時の明るさ（setup で決めた値） |
| `factor` | 今の明滅の段階（0〜1） |
| `output` | 実際の出力 |

## 動作の詳細

- 画面オフ・ロック中・蓋を閉じているときは、何も送らずに macOS に任せます。
- 終了したときは、ロゴを消灯させてから終わります。
- 終了後でも、スリープからの復帰などで macOS がロゴを点灯させることがあります。点灯したときの明るさは setup で決めた値です。

## 停止・アンインストール

```sh
launchctl bootout gui/$(id -u)/local.logoglow   # 一時停止（次回ログインで再び起動）
make uninstall                                  # 自動起動の登録とプログラムを削除
```

## Apple 標準に戻す

`make setup` で書き込んだ設定を消して、明るさ管理プロセスを再起動します。

```sh
make uninstall
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEPWMBrightnessNitsMapping
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEPWMLuxToMinNitsRestrictionMapping
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEBacklightMode
sudo killall corebrightnessd
```

ロゴを常に消しておきたい場合は、Apple が案内している方法を使ってください。

```sh
sudo defaults write com.apple.CoreBrightness LEBacklightMode -int 0
```

## トラブルシューティング

| 症状 | 対処 |
|---|---|
| 明るすぎる | `make setup NITS=60` などで値を下げます。明るい部屋で下がらない場合は `sudo killall corebrightnessd` を実行します |
| 明滅しない | `make status` で確認します。`mode=0` なら `make setup` で有効に戻します。`applied` が 0 なら setup をやり直します |
| macOS 更新後に動かない | 内部の仕組みが変わった可能性があります。`make uninstall` で止めてください |

## ファイル構成

```
logoglow.m                     本体（Objective-C、1 ファイル）
Makefile                       ビルド・インストール・設定
LICENSE                        ライセンス（MIT）
launchd/local.logoglow.plist.in  自動起動の設定（LaunchAgent）のひな形
```

## ライセンス

MIT License — Copyright (c) 2026 HiroakiWest

自由に使用・改変・再配布できます。
改変版や再配布版にも、著作権表示と元リポジトリ（https://github.com/HiroakiWest/logoglow ）への参照を、
[LICENSE](LICENSE) の本文と一緒に必ず残してください。
