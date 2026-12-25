# puy-rv

Object Pascal([Puy](https://github.com/puy-lang/puy))だけで書いた RISC-V(RV32IMA)エミュレーター。
MMU のない Linux を起動し、BusyBox のシェルを使える。端末でも、ブラウザーでも動く。

目的は Puy の実用性と実行速度の検証。結果は [REPORT.md](REPORT.md) にまとめた。

## 使い方

Puy 0.3.0 が要る。

```
curl -fsSL https://github.com/puy-lang/puy/releases/download/v0.3.0/install.sh | PUY_VERSION=0.3.0 sh
export PATH="$HOME/.puy/bin:$PATH"
puy build
```

カーネルのイメージはリポジトリに入れていない。Releases の `linux.Image` を `images/` に置く。

```
dist/linux-x64/puyrv images/linux.Image
```

`scripts/fetch-dev-image.sh` で、開発に使ったビルド済みイメージ(`images/dev.Image`)も取得できる。vi はなく、Ctrl+C で
コマンドを止められない。

端末では Ctrl+A x で終わる。`poweroff` でも終わる。必要なのは実行ファイル 1 つとイメージだけ
(端末を raw モードにするために `stty` を使う。なければ行単位の入力になる)。

```
puyrv linux.Image --until '# ' --save booted.zst    # プロンプトが出たところでスナップショットを保存
puyrv --resume booted.zst                           # そこから続ける
puyrv linux.Image --stats                           # 終わりに命令数と速度を表示
puyrv --help
```

## 仕組み

| 対象 | 内容 |
| --- | --- |
| CPU | RV32IMA、Zicsr、Zifencei。マシンモードとユーザーモード。MMU と PMP はない |
| RAM | 0x80000000 から(既定は 64 MiB。`--memory` で変更) |
| UART | 16550、0x10000000 |
| CLINT | 0x11000000(mtime は 1 MHz) |
| PLIC | 0x0C000000(UART の割り込みだけ) |
| 電源 | 0x11100000 へ 0x5555 で電源断、0x7777 で再起動 |

| 場所 | 内容 |
| --- | --- |
| `src/Rv/Machine.pas` | CPU とデバイス。命令ループは生成したもの |
| `src/Rv/Loop.tmpl`、`Loop.weights` | 命令ループの元(操作の本体と、実行の頻度) |
| `tools/genloop.pas` | 命令ループの生成。`scripts/profile-loop.sh --weights` で頻度を測り直す |
| `src/Rv/DeviceTree.pas`、`Boot.pas` | DTB の生成とカーネルの起動 |
| `src/Rv/Snapshot.pas` | スナップショット(Zstandard で圧縮) |
| `src/Rv/Session.pas`、`Terminal.pas` | 標準入出力と UART の接続 |
| `web/` | ページ。エミュレーターは Worker で動く |
| `image/` | Buildroot の設定 |

## テスト

```
scripts/build-riscv-tests.sh     # clang と lld が要る
puy build && puy test            # riscv-tests、デバイス、起動から電源断まで、スナップショット
scripts/build-site.sh            # site/ に静的ファイル一式を作る
node tests/web/shell.mjs         # Playwright が要る。site/ を /puy-rv/ に置いて、ブラウザーで操作する
node tests/web/mobile.mjs        # スマートフォンの画面で操作する
```

`PUYRV_IMAGE`(テスト)と `IMAGE`(サイト)で、使うイメージを選べる。既定は `images/linux.Image`。

## イメージを作る

公開版で使うイメージは Buildroot で作る。

```
image/build.sh
```

`build/release/` に次のものができ、`images/linux.Image` にも写される。

- `linux.Image`: BusyBox を initramfs に入れたカーネル
- `linux.Image.json`: ページに表示するバージョンとライセンス
- `linux.Image.licenses.txt`: イメージに入っているもののライセンス文
- `linux-sources.tar`: 対応するソースコード一式。`make legal-info` が集めたもの(パッケージとツールチェーンのソース、
  パッチ、ライセンス)、legal-info が含まない Buildroot 本体、`image/` の設定
- `SHA256SUMS`

設定は `image/configs/puyrv_defconfig`(全体)、`image/board/linux.config`(カーネル)、
`image/board/busybox.fragment`(BusyBox)にある。

公開しているページ: https://tokibito.github.io/puy-rv/

## 公開する

最初の 1 回だけ、GitHub の Settings → Pages で Source を「GitHub Actions」にし、Settings → Environments の
`github-pages` で、リリースのタグ(`v*`)からのデプロイを許す。

**イメージを変えないとき:** `puy.toml` と `bin/puyrv.pas` のバージョンを上げ、新しいタグのリリースを公開する。ファイルの
添付は要らない。`.github/workflows/release.yml` が、`image/RELEASE` に書いたリリースからイメージを取得してテストし、
実行ファイルとサイトの zip を新しいリリースに添付して、Pages にデプロイする。

**イメージを変えるとき:** `image/build.sh` で作り、`scripts/build-site.sh` とテストで確かめる。`image/RELEASE` を新しい
タグに変えてから、下書きのリリースを作って `build/release/` のファイルを**すべて**添付し、公開する。

```
gh release create v0.2.0 --draft --title v0.2.0 build/release/*
```

大きいファイルは Releases だけに置く。Actions の artifact は、Pages が必要とするサイト一式(約 5 MB)だけで、
保持期間は 1 日、デプロイの後にすぐ消す。

`site/` は相対パスだけの静的ファイルなので、ほかの静的サーバーに置いても動く。特別な HTTP ヘッダーは要らない。

## ライセンス

puy-rv は MIT(`LICENSE`)。リポジトリに、ほかのソフトウェアは入れていない。配布物には次のものが入る。

| 配布物 | 入っているもの | 表示とソースコード |
| --- | --- | --- |
| 実行ファイルの zip | Puy の実行環境(MIT と、NOTICE、THIRD-PARTY-NOTICES にあるもの) | zip の `puy/` |
| サイト | 上と同じ実行環境(Web 用)、xterm.js(MIT)、下のイメージとそのスナップショット | `licenses/`。ページからもリンクする |
| `linux.Image` | Linux(GPL-2.0-only)、BusyBox(GPL-2.0-only、一部 bzip2-1.0.6)、uClibc-ng(LGPL-2.1-or-later) | `linux.Image.licenses.txt` と、`image/RELEASE` のリリースの `linux-sources.tar` |

- イメージを配るリリースには、必ず同じビルドの `linux-sources.tar` を添付する。そのイメージを使うサイトやリリースが
  ある間は消さない。ワークフローは、
  これがないか `SHA256SUMS` と合わなければ止まる。
- 開発用のイメージ(`images/dev.Image`)とそれで作ったサイトは公開しない。対応するソースコードを用意していないため。
  ページにもその旨が出る。
- riscv-tests と開発用のイメージは、スクリプトが取得するだけで、再配布しない。

| 文書 | 内容 |
| --- | --- |
| [REPORT.md](REPORT.md) | 到達点、性能、Puy の評価、残る作業 |
| [BENCH.md](BENCH.md) | 測定の結果と方法 |
| [FRICTION.md](FRICTION.md) | Puy の不具合、不足、遅い箇所(再現コード付き) |
| [DECISIONS.md](DECISIONS.md) | 実装の判断 |
| [PROGRESS.md](PROGRESS.md) | 各段階の時刻 |
