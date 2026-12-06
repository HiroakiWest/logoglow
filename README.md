# logoglow

**English** | [日本語](#日本語)

Control the glowing Apple logo on the back of a MacBook Pro (PROLED XDR display models).

- **Breathing mode** — the logo slowly fades in → fades out → stays dark for a while, over and over.
- **Steady mode** — the logo stays on at a fixed brightness of your choice.

macOS itself offers no setting for the logo brightness: it follows the display brightness and
ambient light, reaching around 1000 nits in a bright room. The only documented option is to
turn the logo off entirely. logoglow adds a fixed brightness and a breathing effect.

- macOS itself performs the fades. logoglow only sends a signal once every few seconds.
- **Nothing is written to disk** during normal operation (only `setup` writes, once).
- Footprint (breathing mode): logoglow uses about 0.1% CPU and ~10 MB of memory; during fades,
  macOS's brightness daemon (`corebrightnessd`) uses about 2% CPU on average.
  Steady mode runs nothing in the background.

> [!WARNING]
> logoglow relies on private, undocumented macOS internals (CoreBrightness).
> A macOS update may break it at any time. Use at your own risk.

## Contents

- [Requirements](#requirements)
- [Quick start](#quick-start)
- [Modes](#modes)
- [Commands](#commands)
- [How it works](#how-it-works)
- [Checking the status](#checking-the-status)
- [Behavior details](#behavior-details)
- [Uninstalling / restoring Apple defaults](#uninstalling--restoring-apple-defaults)
- [Troubleshooting](#troubleshooting)
- [Files](#files)
- [License](#license)

## Requirements

- A MacBook Pro with a glowing rear Apple logo (M5 Pro / M5 Max models with the PROLED XDR display)
- macOS 13 or later
- Xcode Command Line Tools (`clang`, `make`)

## Quick start

```sh
git clone https://github.com/HiroakiWest/logoglow.git
cd logoglow
make setup          # build, and pin the lit brightness to 100 nits (≈10%)
```

Then pick a mode:

```sh
make install        # breathing mode (starts now and at every login)
make steady         # steady mode (logo stays on at the setup brightness)
```

If the logo is still bright in a bright room after `make setup`, restart macOS's
brightness daemon (the ambient-light minimum may take a while to pick up the new setting):

```sh
sudo killall corebrightnessd
```

## Modes

### Breathing mode

```sh
make install                          # default: fade in 8 s → full 0 s → fade out 8 s → dark 3 s
make install RISE=30 FALL=30 ON=3 OFF=10   # custom tempo (seconds)
make curve ON=3                       # preview one cycle as a table without touching the logo
```

Installs `~/.local/bin/logoglow` and a LaunchAgent (`local.logoglow`) so it starts at login.
Running `make install` again with new values replaces the running daemon.

#### Fade curve (spring)

The shape of each fade is set by macOS's ramp spring, separately for fade-in and fade-out:
stiffness `k`, damping `c` and initial velocity `v` (mass is fixed at 1).
corebrightnessd integrates `x'' = k·(1 − x) − c·x'` with `x(0) = 0, x'(0) = v` over the whole
fade (time scaled to 0…1), caps `c` at critical damping `2√k`, and rescales so the fade ends
exactly on time; a fade-out shows `1 − x`. `make install` and `make curve` print the settings and one
whole cycle as a table (they match measurements within about 1%).

| Variable | Default | Meaning |
|---|---|---|
| `STIFFNESS` `DAMPING` `VELOCITY` | 0.1 0 0 | fade in: ≈ t², starts slowly, speeds up near full |
| `DOWN_STIFFNESS` `DOWN_DAMPING` `DOWN_VELOCITY` | 2.6 1 5.75 | fade out: time-mirror of the fade-in (within 0.5% on a gamma-2.2 scale) — leaves full quickly, sinks slowly into dark |

```sh
make curve                                   # show the curves only (the logo is not touched)
make curve DOWN_STIFFNESS=0.1 DOWN_DAMPING=0 DOWN_VELOCITY=0   # fade-out = same profile as fade-in
make install STIFFNESS=1 DAMPING=1           # apply (also prints the table)
```

macOS's own default is `k=10 c=6.33 v=0` (nearly linear). Allowed: `k` 0.01–1000, `c` 0–1000,
`v` 0–100. Negative damping (or zero stiffness) makes corebrightnessd's logo level NaN until
`sudo killall corebrightnessd`, so it is rejected. High stiffness with low damping overshoots
(oscillates, briefly above the pinned brightness).

### Steady mode

```sh
make steady              # 100 nits
make steady NITS=60      # any brightness, 1–1000 nits
```

This pins the brightness, stops the breathing daemon if installed, and turns the logo on.
After that **nothing runs in the background**: macOS itself keeps the logo at that brightness,
including after sleep and restarts.

To switch back to breathing mode, just run `make install`.

### Brightness reference

| NITS | Approx. | |
|---|---|---|
| 1000 | 100% | stock maximum |
| 100 | 10% | default |
| 60 | 6% | subtle |
| 20 | 2% | very dim |

## Commands

| make | Direct | What it does |
|---|---|---|
| `make help` | — | List targets and variables with their current values (Japanese: `make jhelp`) |
| `make setup [NITS=100]` | `logoglow --setup [nits]` | Pin the lit brightness (persisted by macOS) |
| `make install [RISE= FALL= ON= OFF= STIFFNESS= … DOWN_VELOCITY=]` | `logoglow [rise] [fall] [off] [k c v] [down k c v] [on]` | Breathing mode (`make` installs it as a login item) |
| `make curve [same variables]` | `logoglow --curve [rise] [fall] [k c v] [down k c v] [on] [off]` | Print one cycle (settings + brightness table) |
| `make steady [NITS=100]` | — | Steady mode (setup + stop daemon + turn on) |
| `make on` | `logoglow --on [fade_s]` | Turn the logo on now |
| `make off` | `logoglow --off [fade_s]` | Turn the logo off now (until macOS turns it on, e.g. after sleep) |
| `make status` | `logoglow --status` | Show the current state |
| `make uninstall` | — | Remove the daemon and its login item |

## How it works

macOS's brightness daemon (`corebrightnessd`) computes the logo brightness as
**base brightness (nits) × Factor (0–1)**.

When it receives a "display did sleep / did wake" event, macOS moves this Factor
smoothly from 1→0 or 0→1 over a given number of seconds.

| Event (`DisplayPowerStateEvent`) | Value | Logo | Display |
|---|---|---|---|
| DidWake | 2 | Factor 0→1 (fade in) | unaffected |
| DidSleep | 4 | Factor 1→0 (fade out) | unaffected |
| WillSleep | 3 | — | **dims the display too (never used)** |

logoglow sets the fade duration (`LEPWMFactorFadeDuration`) and sends events 2 / 4.

- It never writes to the LED controller directly,
- so there is no flicker from fighting macOS over the LED,
- and no extra values are written to NVRAM by the controller.

### Fixing the brightness (`setup`)

The base brightness comes from macOS's "display brightness → logo brightness"
mapping (`LEPWMBrightnessNitsMapping`). `setup`:

- replaces the mapping with a constant value (default 100 nits),
- removes the restriction that raises the minimum with ambient light
  (`LEPWMLuxToMinNitsRestrictionMapping`), and
- enables the logo (`LEBacklightMode` = 2).

macOS stores these in `/var/root/Library/Preferences/com.apple.CoreBrightness.plist`.
**This is the only write.** Because the values live in macOS's own settings, the fixed
brightness stays in effect without logoglow running — which is what steady mode relies on.

## Checking the status

```sh
make status
```

```
mode=2 lux=180 applied=100 nits factor=0.53 output=58.3 nits
```

| Field | Meaning |
|---|---|
| `mode` | Logo mode (2 = enabled, 0 = forced off) |
| `lux` | Ambient light (light sensor reading; -1 when unavailable, e.g. lid closed) |
| `applied` | Lit brightness (the value set by setup) |
| `factor` | Current fade level (0–1); stays at 1 in steady mode |
| `output` | Actual output (may be slightly above `applied` due to calibration) |

## Behavior details

- While the display is off, the screen is locked, or the lid is closed, logoglow sends nothing and leaves the logo to macOS. `--on` / `--off` also refuse to run in that state.
- When the breathing daemon exits, it fades the logo out before quitting.
- After that, macOS turns the logo on again at the next wake, at the setup brightness.

## Uninstalling / restoring Apple defaults

Stop breathing temporarily (it starts again at next login):

```sh
launchctl bootout gui/$(id -u)/local.logoglow
```

Remove the daemon:

```sh
make uninstall
```

Fully restore Apple's defaults (delete the settings written by `setup`):

```sh
make uninstall
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEPWMBrightnessNitsMapping
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEPWMLuxToMinNitsRestrictionMapping
sudo defaults delete /var/root/Library/Preferences/com.apple.CoreBrightness LEBacklightMode
sudo killall corebrightnessd
```

To keep the logo off permanently, use the method documented by Apple:

```sh
sudo defaults write com.apple.CoreBrightness LEBacklightMode -int 0
```

## Troubleshooting

| Symptom | Fix |
|---|---|
| Too bright | Lower it, e.g. `make steady NITS=60` or `make setup NITS=60`. If it stays bright in a bright room, run `sudo killall corebrightnessd` |
| Not breathing | Check with `make status`. If `mode=0`, run `make setup`. If `applied` is 0, run setup again |
| Logo dark in steady mode | Run `make on` (e.g. after `make off`) |
| `make install` fails with `Bootstrap failed: 5` | Run it again (a previous instance was still stopping) |
| Broken after a macOS update | The internals may have changed. Run `make uninstall` |

## Files

```
logoglow.m                       the program (Objective-C, single file)
Makefile                         build, install, setup, modes
LICENSE                          license (MIT)
launchd/local.logoglow.plist.in  LaunchAgent template (auto-start at login)
```

## License

MIT License — Copyright (c) 2026 HiroakiWest

You are free to use, modify, and redistribute this software.
Modified or redistributed copies must retain the copyright notice and the reference
to the original repository (https://github.com/HiroakiWest/logoglow), together with
the full text of [LICENSE](LICENSE).

---

## 日本語

[English](#logoglow) | **日本語**

MacBook Pro（PROLED XDR ディスプレイ搭載モデル）の背面で光るリンゴマークを操作する、小さなプログラムです。

- **明滅モード**：ゆっくり明るく → ゆっくり暗く → しばらく消灯、を繰り返します。
- **固定モード**：好きな明るさで点けたままにします。

macOS には、ロゴの明るさを決める設定がありません。画面の明るさと部屋の明るさに合わせて自動で変わり、
明るい部屋では 1000 nits 前後まで明るくなります。Apple が案内しているのは、ロゴを完全に消す方法だけです。
logoglow は「明るさの固定」と「明滅」を追加します。

- 明るさの変化は macOS 自身が行います。logoglow は数秒に 1 回、合図を送るだけです。
- 普段の動作で**ファイルへの書き込みはありません**（書き込むのは `setup` の 1 回だけです）。
- 負荷（明滅モード）：logoglow 本体は CPU 約 0.1%、メモリ約 10 MB です。フェード中は macOS の明るさ管理プロセス（`corebrightnessd`）が平均約 2% 使います。
  固定モードでは、常駐するプログラムはありません。

> [!WARNING]
> logoglow は macOS が公開していない内部の機能（CoreBrightness）を使っています。
> macOS を更新すると動かなくなることがあります。自己責任でお使いください。

### 動作環境

- 背面のリンゴマークが光る MacBook Pro（PROLED XDR ディスプレイ搭載の M5 Pro / M5 Max モデル）
- macOS 13 以降
- Xcode Command Line Tools（`clang`、`make`）

### はじめかた

```sh
git clone https://github.com/HiroakiWest/logoglow.git
cd logoglow
make setup          # ビルドして、点灯時の明るさを 100 nits（約 10%）に固定
```

続けて、使うモードを選びます。

```sh
make install        # 明滅モード（今すぐ起動し、ログインのたびに自動起動）
make steady         # 固定モード（setup の明るさで点けたまま）
```

`make setup` のあとも明るい部屋でロゴが明るいままなら、macOS の明るさ管理プロセスを再起動してください
（部屋の明るさによる下限が、新しい設定に変わるまで時間がかかることがあります）。

```sh
sudo killall corebrightnessd
```

### モード

#### 明滅モード

```sh
make install                          # 既定: 8 秒で点灯 → 最大のまま 0 秒 → 8 秒で消灯 → 3 秒消えたまま
make install RISE=30 FALL=30 ON=3 OFF=10   # テンポを変える（単位は秒）
make curve ON=3                       # ロゴは動かさず、1 周期を表で確認
```

`~/.local/bin/logoglow` と、ログイン時の自動起動の設定（LaunchAgent `local.logoglow`）を入れます。
値を変えて `make install` をもう一度実行すると、動いているものが入れ替わります。

##### フェードの曲線（ばね）

明るさの変わり方は macOS のばねの設定で決まり、点灯と消灯で別々に指定できます。
ばねの強さ `k`、減衰 `c`、初速度 `v` の3つです（質量は 1 で固定）。
corebrightnessd は `x'' = k·(1 − x) − c·x'`（`x(0) = 0, x'(0) = v`）をフェード全体（時間を 0〜1 に縮めたもの）で計算し、
`c` は臨界減衰 `2√k` で頭打ちにして、ちょうど最後に終わるよう拡大して使います。消灯では `1 − x` になります。
`make install` と `make curve` で、設定と 1 周期分の明るさを表で表示します（実測との差は約 1% 以内）。

| 変数 | 既定値 | 内容 |
|---|---|---|
| `STIFFNESS` `DAMPING` `VELOCITY` | 0.1 0 0 | 点灯: ≈ t²。最初ゆっくり、最大の近くで速く |
| `DOWN_STIFFNESS` `DOWN_DAMPING` `DOWN_VELOCITY` | 2.6 1 5.75 | 消灯: 点灯を時間で裏返した形（目の感じ方の尺度で誤差 0.5% 以内）。最大からは速く離れ、暗いところでじわっと消える |

```sh
make curve                                   # 曲線の表だけ表示（ロゴは動かさない）
make curve DOWN_STIFFNESS=0.1 DOWN_DAMPING=0 DOWN_VELOCITY=0   # 消灯も点灯と同じ設定にした場合
make install STIFFNESS=1 DAMPING=1           # 反映する（表も表示される）
```

macOS 本来の既定値は `k=10 c=6.33 v=0`（ほぼ一定の速さ）です。指定できる範囲は `k` 0.01〜1000、`c` 0〜1000、`v` 0〜100。
減衰をマイナス（またはばねの強さを 0）にすると、corebrightnessd 内のロゴの値が NaN になり、
`sudo killall corebrightnessd` するまで戻らないため、受け付けません。
ばねが強く減衰が小さいと行き過ぎて揺れます（一瞬、固定した明るさを超えます）。

#### 固定モード

```sh
make steady              # 100 nits
make steady NITS=60      # 好きな明るさ（1〜1000 nits）
```

明るさを固定し、明滅モードが入っていれば止めて、ロゴを点灯させます。
そのあとは**常駐するプログラムはありません**。スリープや再起動のあとも、macOS 自身がその明るさで点灯させます。

明滅モードに戻すときは、`make install` を実行するだけです。

#### 明るさの目安

| NITS | 目安 | |
|---|---|---|
| 1000 | 100% | 標準の最大 |
| 100 | 10% | 既定値 |
| 60 | 6% | 控えめ |
| 20 | 2% | かなり暗い |

### コマンド一覧

| make | 直接実行 | 内容 |
|---|---|---|
| `make jhelp` | — | ターゲットと変数（今の値つき）の一覧（英語は `make help`） |
| `make setup [NITS=100]` | `logoglow --setup [nits]` | 点灯時の明るさを固定（macOS が保存） |
| `make install [RISE= FALL= ON= OFF= STIFFNESS= … DOWN_VELOCITY=]` | `logoglow [rise] [fall] [off] [k c v] [down k c v] [on]` | 明滅モード（`make` は自動起動として登録） |
| `make curve [同じ変数]` | `logoglow --curve [rise] [fall] [k c v] [down k c v] [on] [off]` | 1 周期を表示（設定と明るさの表） |
| `make steady [NITS=100]` | — | 固定モード（setup ＋ 常駐を停止 ＋ 点灯） |
| `make on` | `logoglow --on [フェード秒]` | 今すぐ点灯 |
| `make off` | `logoglow --off [フェード秒]` | 今すぐ消灯（スリープ復帰などで macOS が点けるまで） |
| `make status` | `logoglow --status` | 今の状態を表示 |
| `make uninstall` | — | 常駐と自動起動の登録を削除 |

### 仕組み

macOS の明るさ管理プロセス（`corebrightnessd`）は、ロゴの明るさを
**基準の明るさ（nits）× Factor（0〜1）** で決めています。

画面が眠ったり起きたりしたときのイベントを送ると、macOS はこの Factor を
指定した秒数をかけて、なめらかに 1→0 または 0→1 へ動かします。

| イベント（`DisplayPowerStateEvent`） | 番号 | ロゴ | 画面 |
|---|---|---|---|
| DidWake（起きた） | 2 | Factor 0→1（点灯） | 影響なし |
| DidSleep（眠った） | 4 | Factor 1→0（消灯） | 影響なし |
| WillSleep（眠る直前） | 3 | — | **画面も暗くなる（使用禁止）** |

logoglow は、フェード時間（`LEPWMFactorFadeDuration`）を設定し、2 / 4 のイベントを送ります。

- LED の回路に直接書き込むことはありません。
- そのため、macOS との取り合いによるちらつきは起きません。
- 回路が NVRAM に記録する値も増えません。

#### 明るさの固定（`setup`）

基準の明るさは、macOS の「画面の明るさ → ロゴの明るさ」の対応表（`LEPWMBrightnessNitsMapping`）で決まります。
`setup` は次の 3 つを行います。

- 対応表を一定の値（既定 100 nits）に置き換える
- 部屋の明るさに応じて下限を引き上げる制限（`LEPWMLuxToMinNitsRestrictionMapping`）を外す
- ロゴを有効にする（`LEBacklightMode` = 2）

これらは macOS が `/var/root/Library/Preferences/com.apple.CoreBrightness.plist` に保存します。
**書き込みはこのときの 1 回だけ**です。macOS 自身の設定として残るので、logoglow が動いていなくても
固定した明るさが使われます。固定モードはこの仕組みを使っています。

### 状態の確認

```sh
make status
```

```
mode=2 lux=180 applied=100 nits factor=0.53 output=58.3 nits
```

| 項目 | 意味 |
|---|---|
| `mode` | ロゴのモード（2 = 有効、0 = 消灯設定） |
| `lux` | 部屋の明るさ（照度センサーの値。蓋を閉じているときなどは -1） |
| `applied` | 点灯時の明るさ（setup で決めた値） |
| `factor` | 今のフェードの段階（0〜1）。固定モードでは 1 のまま |
| `output` | 実際の出力（補正のため `applied` より少し高いことがあります） |

### 動作の詳細

- 画面オフ・ロック中・蓋を閉じているときは、何も送らずに macOS に任せます。`--on` / `--off` もこの状態では実行しません。
- 明滅モードを終了したときは、ロゴを消灯させてから終わります。
- その後は、次のスリープ復帰などで macOS が setup の明るさで点灯させます。

### アンインストール・Apple 標準に戻す

明滅を一時的に止める（次回ログインで再び起動）：

```sh
launchctl bootout gui/$(id -u)/local.logoglow
```

常駐を削除する：

```sh
make uninstall
```

Apple 標準に完全に戻す（`setup` で書き込んだ設定を消す）：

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

### トラブルシューティング

| 症状 | 対処 |
|---|---|
| 明るすぎる | `make steady NITS=60` や `make setup NITS=60` で下げます。明るい部屋で下がらない場合は `sudo killall corebrightnessd` を実行します |
| 明滅しない | `make status` で確認します。`mode=0` なら `make setup` を実行します。`applied` が 0 なら setup をやり直します |
| 固定モードなのに消えている | `make on` を実行します（`make off` のあとなど） |
| `make install` が `Bootstrap failed: 5` で失敗する | もう一度実行します（前のプロセスが終了しきっていなかったため） |
| macOS 更新後に動かない | 内部の仕組みが変わった可能性があります。`make uninstall` で止めてください |

### ファイル構成

```
logoglow.m                       本体（Objective-C、1 ファイル）
Makefile                         ビルド・インストール・設定・モード切り替え
LICENSE                          ライセンス（MIT）
launchd/local.logoglow.plist.in  自動起動の設定（LaunchAgent）のひな形
```

### ライセンス

MIT License — Copyright (c) 2026 HiroakiWest

自由に使用・改変・再配布できます。
改変版や再配布版にも、著作権表示と元リポジトリ（https://github.com/HiroakiWest/logoglow ）への参照を、
[LICENSE](LICENSE) の本文と一緒に必ず残してください。
