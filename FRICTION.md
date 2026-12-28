# FRICTION

Puy 0.3.0 で puy-rv を書いていて見つけた不具合、不足、遅い箇所。見つけた順に番号を振る。R-12 からは 0.4.0 で見つけた。
各項目の本文は 0.3.0 での記録で、0.4.0 で確かめ直した結果は次の表にある。
重要度順のまとめは `REPORT.md` にある。

- 種類: **不具合** / **不足** / **性能** / **書きにくさ**
- 影響: 高(設計を変えた) / 中(迂回できるが手間か損失がある) / 低
- 再現コードは `puy run ファイル` で動く。時間は開発機(4 コアの仮想マシン)での値

## Puy 0.4.0 での状態

| 番号 | 状態 | 0.4.0 で確かめたことと、puy-rv の対応 |
| --- | --- | --- |
| R-01 `case` | 解消 | 二分探索になった。100 個のラベルで先頭 44 ms、末尾 71 ms。命令ループは頻度の木のほうが約 5 % 速いので、生成を続ける(DECISIONS.md D-03) |
| R-02 `{$I}` | 残る | 同じ `E0210` |
| R-03 整数の配列 | 解消 | `TArray<Integer>` は 1 要素 4 バイト。RAM は復号の結果を入れるので `Int64` のまま(D-02) |
| R-04 端末 | 解消 | `TConsole.IsTerminal` と `WithRawMode` に替え、`stty` と `src/Rv/Terminal.pas` をやめた。R-12 が残る |
| R-05 算術右シフト | 解消 | `ShiftRightArithmetic` を復号などで使う。命令ループでは使わない(R-13) |
| R-06 一括変換 | 解消 | `Puy.Bytes`。カーネル、スナップショット、ELF の読み込みで使う |
| R-07 範囲検査 | 一部 | 既定の違いは同じ。切り詰めを明示する `Integer.Truncate` が入った。`Snapshot.pas` の `{$R-}` は要らなくなった |
| R-08 Web 版の大きさ | 残る | 6,383,739 バイト、`--compress` で 2,162,730 バイトに増えた |
| R-09 比較と分岐 | 残る | `case` の二分探索でも、離れた本体へは `Jmp` が 1 つ増える |
| R-10 外側の `Continue` | 残る | ラベルは `E3001` |
| R-11 ライセンス表示 | 解消 | `puy licenses --with-text --include-toolchain`。`puy build` も案内を出す。`scripts/fetch-notices.sh` をやめた |
| 配列の `Delete` / `Insert` | 変更履歴では解消 | puy-rv では使っていないので、確かめていない |

## R-01 性能・高: `case` が分岐表にならず、上から順の比較になる

整数の連続したラベルでも、`JmpIfEqIntI` がラベルの数だけ並ぶ(`puy check --dump bytecode`)。
100 個のラベルで、先頭は 50 ms、末尾は 1121 ms。命令を振り分けるインタープリターには致命的。

```pascal
program R01;
uses System.Diagnostics;
function Run(Selector: Integer): Integer;
begin
  Result := 0;
  for var I := 1 to 3000000 do
    case Selector of
      0: Inc(Result, 0);
      1: Inc(Result, 1);
      // 2 から 98 まで同じ形で続ける
      99: Inc(Result, 1);
    end;
end;
begin
  var Selectors: TArray<Integer> := [0, 99];
  for var S in Selectors do
  begin
    var Watch := TStopwatch.StartNew;
    Run(S);
    WriteLn('case ', S, ': ', Watch.ElapsedMilliseconds, ' ms');
  end;
end.
```

迂回: 実行の頻度から作ったハフマン木の `if` を生成する(`tools/genloop.pas`)。平均 4 回ほどの比較で済む。
せめて二分探索になれば、生成しなくても実用になる。

## R-02 書きにくさ・中: `{$I}` で宣言や文を取り込めない

取り込むファイルに書けるのは指令とコメントだけで、`E0210` になる(標準ライブラリの単位は取り込んでいる)。
生成したコードを別のファイルに置けない。

```pascal
program R02;
const
{$I numbers.inc} // 中身は「A = 1;」。E0210: include file must contain only directives and comments
begin
  WriteLn(A);
end.
```

迂回: 生成ツールが `Machine.pas` の目印の間を書き換える。生成したコードと手書きのコードが同じファイルに混ざる。

## R-03 性能・中: 整数の配列の 1 要素が 8 バイトになる

`TArray<Integer>` も `TArray<Word>` も 1 要素 8 バイト。詰めて持つのは `TArray<Byte>` だけ。64 MiB の RAM を
語の配列で持つと 128 MiB になる。

```pascal
program R03;
uses Puy.Runtime;
var
  A: TArray<Integer>;
begin
  var Before := TMemory.IsolateUsed;
  SetLength(A, 1000000);
  WriteLn((TMemory.IsolateUsed - Before) div 1000000); // 8
end.
```

迂回: 空いた上位 32 ビットに復号の結果を置いた(DECISIONS.md D-02)。puy-rv では偶然役に立ったが、普通は無駄になる。

## R-04 不足・中: 端末を raw モードにする API と、端末かどうかを調べる API がない

キー入力を改行を待たずに受け取れない。`Puy.Console` にも `Puy.OS` にも該当するものがない。

```pascal
program R04;
uses Puy.Console, System.SysUtils;
begin
  var B: TBytes;
  SetLength(B, 1);
  WriteLn(TConsole.Input.Read(B, 0, 1)); // 端末では、Enter を押すまで戻らない
end.
```

迂回: `stty` を実行する(`src/Rv/Terminal.pas`)。Windows では動かない。

## R-05 不足・低: 算術右シフトがない

`shr` は論理シフトだけ。符号を保つ右シフトは、`Int64` に広げて `Integer` に切り詰める形で書く。
範囲検査が有効だと例外になるので、`{$R-}` も必要。

```pascal
program R05;
begin
  var X := -8;
  WriteLn(X shr 1); // 2147483644
  WriteLn(Integer(Int64(X) shr 1)); // -4 がほしい。範囲検査があると ERangeError
end.
```

## R-06 不足・中: バイト列と整数の配列の間をまとめて変換する手段がない

`Move` も、`TBytes` を整数の配列として見る方法もない。4 バイトずつ組み立てると 4 MB に 74 ms かかり、
カーネルとスナップショットの読み込みの時間の大半を占める。

```pascal
program R06;
uses System.Diagnostics, System.SysUtils;
var
  B: TBytes;
  W: TArray<Integer>;
begin
  SetLength(B, 4000000);
  SetLength(W, 1000000);
  var Watch := TStopwatch.StartNew;
  for var I := 0 to High(W) do
    W[I] := B[I * 4] or (Integer(B[I * 4 + 1]) shl 8) or (Integer(B[I * 4 + 2]) shl 16) or
      (Integer(B[I * 4 + 3]) shl 24);
  WriteLn(Watch.ElapsedMilliseconds, ' ms');
end.
```

## R-07 書きにくさ・中: `puy run` / `puy test` と `puy build` で、同じ型変換の結果が違う

範囲検査の既定が、デバッグでは有効、リリースでは無効。`puy test` は例外、`puy build` した実行ファイルは
`-1` を表示して続く。テストで動かしたコードと配布するコードの動きが違い、どちらの向きにも見落としが起きる。
puy-rv では、スナップショットの保存が実行ファイルでは動き、単体テストで初めて失敗した。

```pascal
program R07;
begin
  var X: Int64 := 4294967295;
  WriteLn(Integer(X)); // puy run: ERangeError、puy build: -1
end.
```

迂回: 切り詰めるつもりの単位に `{$R-}` を書く。

## R-08 性能・中: Web 版の実行環境が、使う単位に関係なく 5.8 MB ある

`WriteLn('hi')` だけのプログラムでも `.wasm` は 5,786,961 バイト。`--compress` で約 2.0 MB になるが、
puy-rv の転送量のほぼ半分を占める。

```
printf "begin WriteLn('hi') end." > hello.pas
puy build --target web hello.pas -o hello && ls -l hello/hello.wasm
```

## R-09 性能・中: 分岐の比較に使える即値が 8 ビットで、届く距離も 127 命令

大きな `if` の木では、離れた側へ行くたびに比較とは別の `Jmp` が 1 つ増える。即値に収まらない定数はレジスターに
置かれ、その読み込みが手続きの先頭にすべて並ぶ(命令ループでは約 70 個)。短く何度も呼ぶ手続きでは損になる。
`case` を含む大きな手続きを `puy check --dump bytecode` で見ると分かる。

迂回: 頻度の高い側を近くに置き、命令ループをできるだけ抜けないようにした。

## R-10 書きにくさ・低: 外側のループを続ける `Continue` がない

ラベル付きの `Break` / `Continue` も `goto` もない。内側のループを抜けてから、抜けた理由を調べる比較が 1 つ増える。

```pascal
program R10;
begin
  for var I := 1 to 3 do
    for var J := 1 to 3 do
      if J = 2 then
        Continue; // 内側だけ。外側を続けるには変数がいる
end.
```

## R-11 不足・中: `puy build` の成果物に要る第三者のライセンス表示が分からない

成果物には Puy の実行環境と、その依存クレートが入る。`puy licenses` は自分のパッケージだけを表示し、実行環境の
表示が必要なことには触れない。表示の文書は、公式の配布アーカイブの中にだけある(`install.sh` は写さない)。

```
puy build && puy licenses --with-text    # 実行環境の NOTICE と THIRD-PARTY-NOTICES が出ない
ls ~/.puy/bin                            # puy puy-runtime puy-stub だけ
```

迂回: `scripts/fetch-notices.sh` が配布アーカイブから取り出す。

## R-12 不足・低: `WithRawMode` の間も、端末が改行を変換する(0.4.0)

`stty raw` と違い、出力の処理(termios の `OPOST`)が有効なまま残る。書いた LF は CR LF になり、桁を保って 1 行下へ
動かすつもりの LF が行頭へ戻る。端末の制御をゲストに任せるエミュレーターや、端末の中継では困る。選択肢もない
(`TRawModeOption` は `CtrlCAsByte` だけ)。

```pascal
program R12;
uses Puy.Console;
begin
  TConsole.WithRawMode(
    procedure
    begin
      Write('ab'#10'cd'); // cd が行頭に出る。stty raw なら ab の右下
    end
  );
end.
```

迂回: 出力先が端末のとき、CR に続かない LF を `ESC D`(桁を保って 1 行下へ)に替える(`src/Rv/Session.pas`)。

## R-13 性能・低: `ShiftRightArithmetic` が、`Int64` に広げる書き方より遅い(0.4.0)

インライン展開はされるが、値への参照を作って読む命令と、シフト量のマスクが加わる。2,000 万回で 236 ms、広げる書き方は
130 ms。

```pascal
program R13;
{$R-}
uses System.Diagnostics;
begin
  var X := -123456789;
  var Sum := 0;
  var Watch := TStopwatch.StartNew;
  for var I := 1 to 20000000 do
    Sum := Sum xor Integer(Int64(X) shr (I and 31));
  WriteLn(Sum, ' ', Watch.ElapsedMilliseconds, ' ms');
  Watch := TStopwatch.StartNew;
  for var I := 1 to 20000000 do
    Sum := Sum xor X.ShiftRightArithmetic(I and 31);
  WriteLn(Sum, ' ', Watch.ElapsedMilliseconds, ' ms');
end.
```

迂回: 命令ループでは、広げる書き方のままにした。

## 既知の不具合

(0.3.0)配列の `Delete` / `Insert` に変数を渡すと結果が壊れる不具合は、指示のとおり使わないことで避けた。
