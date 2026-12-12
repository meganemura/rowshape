# 大規模なデータベースのスキャンとファイル管理

[rowshape](../../README.ja.md)

## ほかのコマンド

```
usage: rowshape scan [MODEL...] [--all] [--table NAME]... --out FILE [--no-rule] [--no-children] [--no-parents]
                     [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]... [--except NAME]... [--counts hidden]
                     [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
       rowshape verdicts [MODEL...] [--all] [--table NAME]... --out FILE [--schema-from NAME] [--no-schema] [--except NAME]... [--counts hidden]
                         [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
       rowshape compare BASE_FILE HEAD_FILE [--combinations] [--declared FILE | --json]
       rowshape merge FILE... --out FILE
       rowshape audit FILE
       rowshape rows FILE TABLE
       rowshape gaps PROD_FILE TEST_FILE [TABLE...] [--summary] [--all] [--decided FILE]
       rowshape absent FILE TABLE [--min-expected N] [--all]
       rowshape results MODEL... [--no-rule] [--no-children] [--no-parents] [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]...
```

`absent` は、1 つのファイルの中で一度も同じ行にそろわない特徴のペアを並べます。
どちらの特徴も、互いに無関係ならそろうはずの数だけ現れているものに限ります。
こうしたペアは、コードが口に出さずに守っているルールであることが多く、テストでコードがそれに頼っているかを確かめられます。
同じ列を読む 2 つの特徴は組にしません。
そのため、`returned_at` の前後と `returned_at nil` のように、作り方からしてそろわないペアは出ません。
外部キーが `nil` で親が `present` というペアも出ません。
`--min-expected` は、2 つの特徴が無関係だった場合にそのペアが持つはずの件数の下限です(既定は 5)。
図書館アプリの `test.json` では次のようになります。

```
$ rowshape absent test.json loans --min-expected 0.7
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never member.plan =basic + title len 2+ [digit] expected=0.8
loans never member.status =active + title len 2+ [ascii space] expected=0.8
loans never renewals in + title len 2+ [ascii] expected=0.8
```

`gaps` と同じく、2 つの特徴を同じ 2 組の行が持つペアは 1 行にまとめます。
`echoes=3` は、同じ 2 組の行を指すペアがほかに 3 つあることを示します。
ここでは、紛失した貸し出しは返却されないという 1 つの事実を、返却時刻とほかの時刻との前後がそれぞれ繰り返しています。
`renewals max` の貸し出しは 1 件だけで、`title len 2+ [ja]` の貸し出しと同じ行です。
そのため、1 行目のペアの `renewals max` を題名に替えたペアも、同じ行にまとめます。
会員の状態と題名の 2 つのペアは、5 件の貸し出しがたまたまそろわなかっただけです。
`absent --all` は、ペアを 1 つずつ別の行に出します。

`results` は、1 行ごとに `{"table":..., "id":..., "key":[...]}` の JSON を 1 行出します。
キーはその行の特徴で、差の行や形の行をコピーの中で見つけるために使います。
主キーが複数の列なら、id はその値の配列です。
行の id を含むので、出力はコピーのあるマシンの外に出さないでください。
ルールの変更が不正にする行を数えるには、各側で `verdicts` を走らせて `compare` します(「ルールを厳しくする前に」を見てください)。

`--no-rule` を付けると `rule` の特徴を除き、スキャンはバリデーションを走らせません。
`--no-children` を付けると子の数を除き、スキャンは子のテーブルに問い合わせません。
`--no-parents` を付けると親を除き、スキャンは親のテーブルに問い合わせません。
`--counts hidden` を付けると、すべての件数を 1 と書きます。
スキャンの要約は `shapes=` だけを出し、`gaps` は `rows=` を出さず、`rows` は `"count"` を出しません。
`absent` はペアを特徴ごとの行数で重みづけするので、このファイルを `prod.json hides its counts, and absent weighs each pair by them` と断ります([docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md](../../docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md))。
`--progress` を付けると、スキャンは 1 秒に 1 回まで、`members rows=100000 rows/s=16182` のような行を stderr に出します。
テーブル、そこまでに読んだ行数、そのテーブルを読み始めてからの毎秒の行数です。
stderr が端末のときは、付けなくても出します。
`--resume` を付けると、スキャンは場所を残し、止まっても続きから読めます(「大きなコピー」を見てください)。
図書館アプリの 80 万行のコピーでは、共有の 4 CPU のマシンで、スキャンはルールありで毎秒 19,288 行、ルールも子もなしで毎秒 47,916 行を読みました。
1,000 万行なら、ルールありで約 9 分、ルールなしで 4 分足らずです。
ルールありの時間の半分は、アプリ自身のバリデーションです([docs/decisions/0003-read-each-row-of-a-copy-once.md](../../docs/decisions/0003-read-each-row-of-a-copy-once.md))。
60 万件の貸出の親を読むのに、600 回の問い合わせと 5 秒から 6 秒がかかりました。
`--no-parents` を付けると、ルールありで毎秒 22,771 行、ルールも子もなしで毎秒 68,786 行を読みました([docs/decisions/0008-a-rows-parent-is-a-feature.md](../../docs/decisions/0008-a-rows-parent-is-a-feature.md))。

## 大きなコピー

実際のサービスのコピーには数百のテーブルがあり、そのいくつかは数億の行を持ちます。
rowshape は、そうしたコピーを部分に分けて読み、そのファイルを合わせます。

### すべてのテーブル

`--all` は、名前を挙げたモデルのあとに、アプリのすべてのモデルを読みます。
各テーブルを 1 回ずつ、複数のクラスが使うテーブルは基底クラスで、名前の順に読みます。
Rails のアプリは先に丸ごと読み込むので、まだどのコードも名前を出していないモデルも含まれます。
`--table NAME` は、コードにモデルのないテーブルを、スキャンが作るモデルを通して読みます。
列はデータベースが宣言するとおりに読み、名前が `_id` で終わる列は reference とします。
ルール、子の数、親は、コードだけが宣言するものなので、読みません。

読めないテーブルがあっても、スキャンは止まりません。
そのエラーはすぐに stderr に出し、要約とファイルにはテーブルの名前とエラーのクラスを書きます。
ほかのテーブルは読んで書き出し、最後にコマンドは 1 で終わります。
ファイルには、そのテーブルのそれ以外のものを何も入れません。
エラーの前に読んだ行はテーブル全体のように読めてしまい、エラーのメッセージにはデータベースが行の値を入れることがあるからです。
図書館アプリのカタログには、主キーのないテーブル `visits`、コピーにテーブルのないモデル `reviews`、古いコードが書いてどのモデルも読まないテーブル `legacy_fines` があります。

```
$ rowshape scan --all --table legacy_fines --out prod.json
reviews: ActiveRecord::StatementInvalid: Could not find table 'reviews'
visits: Rowshape::Error: visits has no primary key, and a scan pages by it
wrote prod.json
cards rows=6 shapes=5
holds rows=7 shapes=7
items rows=5 shapes=5
legacy_fines rows=2 shapes=2
loans rows=7 shapes=7
members rows=6 shapes=6
reviews error ActiveRecord::StatementInvalid
visits error Rowshape::Error
```

`gaps` は、どちらかのファイルが読めなかったテーブルを、`visits error Rowshape::Error in prod.json: its rows were not read` のように最初に出します。
そのテーブルの差は分からないので、差の行は出さず、1 で終わります。
`rows` と `absent` はそのテーブルを断り、`merge` はどれかのファイルが読めなかったテーブルを、読めなかったまま残します。
親のテーブルが読めないテーブルも読まず、親を読んだときのエラーで名前を挙げます。
コピーにないのは親のテーブルで、キーが指す行ではありません。
すべての行の親を `missing` とすると、本番にはない差になってしまうからです。
テーブルが受け取れない引数、つまり JSON の列でない `--keys` の列や、整数のキーが読めない範囲は、行を 1 つも読む前にスキャンを止めます。

### キーと部分

スキャンは、テーブルをプライマリキーのページに分けて、キーの順に読みます。
キーは数でも、uuid のような文字列でも、複数の列からなるキーでもかまいません。
複数の列からなるキーは、列の順にページを分けます。
キーはどの行にもあるので、形の列には入れません。
プライマリキーのないテーブルは、`visits has no primary key, and a scan pages by it` のように名前を挙げて断ります。
ほかの列でページを分けると、行を読み飛ばしたり、2 回読んだりすることがあるからです。

`--from KEY` と `--to KEY` を付けると、キーが `--from` 以上で `--to` 未満の行だけを読みます。
どちらか一方だけでもかまいません。
`--to 4` と `--from 4` のように端をつないだ範囲は、すべての行を 1 回ずつ読みます。
複数の列からなるキーでは、最初の列で範囲を切ります。
整数のキーの範囲には、整数を渡してください。
範囲はスキャンが読むすべてのテーブルのキーにかかります。
uuid のキーに数を渡すように、キーの型が受け取れない範囲は、どの行も読む前に `api_tokens.id holds uuid keys, and 100 is none` のように断ります。
そのテーブルは範囲を切ったスキャンから `--except` で外し、別の 1 回のスキャンで読んでください。
`--batch N` は、1 回の問い合わせで読む行数です(既定は 1000)。

```
$ rowshape scan Member Loan --to 4 --out prod-1.json
wrote prod-1.json
loans rows=3 shapes=3
members rows=3 shapes=3
```

### 合わせる

`rowshape merge FILE... --out FILE` は、ファイルの各テーブルの件数を足し合わせて、1 つのファイルにします。
1 つのテーブルの範囲、シャード、テナントごとのデータベース、前のスキャンのあとに増えた行は、どれも 1 つのコピーの部分です。
それぞれをスキャンしてから、合わせてください。

```
$ rowshape scan Member Loan --from 4 --out prod-2.json
$ rowshape merge prod-1.json prod-2.json --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

この `prod.json` は、コピーを 1 回でスキャンしたファイルとバイト単位で同じです。
ファイルの件数は下限です。
5 未満の件数は 1 と書くからです。
合わせるときは、ファイルにある件数を足します。
そのため、合わせた件数が、ある形を持つ行の数を上回ることはなく、1 回のスキャンが書く件数を超えることもありません。
どの部分もその形を 2 から 4 件持っていなければ、1 回のスキャンが書く件数と同じになります([docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](../../docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md))。

スイッチの違うファイルは足し合わせられないので、`merge` がスイッチを挙げて断ります。
`--no-rule` でスキャンしたファイルなら `scan differs: rule true in prod-1.json, false in bare.json` と出ます。
`--no-children`、`--no-parents`、`--counts hidden` も同じです。
テーブルを別のように書いたファイルも足し合わせられないので、`merge` がテーブルを挙げて断ります。
別のコードで読んだもの、`--keys` が違うもの、親の列が違うものです。
`members differs: column preferences keys false in prod-1.json, true in keyed.json` のように出ます。
`--parents loans.member.deleted_at` を付けてスキャンしたファイルなら、`loans differs: parent member columns plan, status in prod-1.json, plan, status, deleted_at in deleted.json` と出ます。
部分のスキャンは、行の親を親のテーブル全体から探します。
そのため、ある範囲の貸し出しは別の範囲の会員を見つけ、部分は親を含めて 1 回のスキャンのファイルに合わさります([docs/decisions/0015-parents-in-a-scan-of-parts.md](../../docs/decisions/0015-parents-in-a-scan-of-parts.md))。
ファイルは自分が読んだ範囲を記録しません。
範囲は端をつないでください。
重なった範囲の 2 つのファイルは、重なった行を 2 回数えます。

### スキャンの中断と再開

`--resume` は、スキャンの場所を、ファイルの隣のフォルダー `prod.json.checkpoint` に残します。
テーブルごとに、最後に読んだ行のキー、読んだ行の数、テーブルを読み終えたか、そこまでの分類の組ごとの数を残します。
テーブルの場所は、別の名前で丸ごと書いてから前の場所の上に名前を変えて置き、1 秒に 1 回まで、そしてテーブルを読み終えたときに書きます。
そのため、Ctrl-C、kill、接続が切れたことなどでスキャンがいつ止まっても、たどり着いた場所が残ります。
同じコマンドをもう一度走らせてください。
読み終えたテーブルは読み直さず、読みかけのテーブルは残したキーの次の行から読みます。
Ctrl-C はスキャンを終了コード 130 で止め、そう伝えます。

```
$ rowshape scan Member Loan --resume --batch 1 --pause 500 --out prod.json
stopped: run the same command to go on from prod.json.checkpoint
$ rowshape scan Member Loan --resume --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

できるファイルは、一度も止まらなかったスキャンのファイルと同じです。
すべてのテーブルを読んでファイルを書いたら、フォルダーを消します。
読めなかったテーブルは場所を残すので、次に `--resume` で走らせると、そのテーブルだけを読みます。
コピーにないテーブルのように、どの回にも読めないテーブルがあると、フォルダーは正確な数を持ったままファイルの隣に残ります。
そのテーブルは `--except` で外してください。
`--resume` のないスキャンは、場所が残っているところでは始めず、`prod.json.checkpoint holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again` と伝えます。
フラグを忘れただけで、何時間分もの行を読み直さないためです。
`--no-rule`、`--no-parents`、別の `--parents`、別の `--from` のように、特徴や列や親や行の違うスキャンが残した場所は、何が違うかを挙げて断ります。
親の状態の列は親のテーブルが宣言するとおりに読むので、コードが別の状態を列挙する前に残した場所も断ります。
続けるのは同じコピーに対してだけにしてください。
場所は、どのコピーを読んだかを何も言いません。

このフォルダーは、シェイプファイルが持たないものを持ちます。
正確な数と、最後に読んだ行のキーです。
キーは、コードやキーにしたメールアドレスのように、行の値のこともあります。
コピーのあるマシンの外に出さないでください。
場所を残す手間は小さなものです。
80 万行の図書館アプリのコピーで、ルールを外したとき、loans テーブルの場所は 369 の形で 40 kB、書くのに 0.46 ms でした。
1,000 行のバッチごとに場所を残しても、スキャンの 0.3% で、ばらつきの中に収まりました。
形 1 つあたりの手間が同じなら、形が 12,000 あるテーブルでは場所を書くのにバッチ 1 つ分の時間がかかるので、場所は 1 秒に 1 回書きます([docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md](../../docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md))。

`--pause MS` は、バッチごとに MS ミリ秒待ちます。
レプリカをスキャンするとき、ほかの問い合わせに余地を残せます。
`--batch N` は、1 回の問い合わせで読む行の数を決めます。

### 抜き出しと、それが向かないとき

`--sample N` は、N 行に 1 行を、キーのダイジェストで選んで読みます。
そのため、どの範囲でも、再開したスキャンでも、どのデータベースでも、同じ行を選びます。
抜き出したテーブルの部分どうしも合わせられます。
スキャンは、ページを読むたびにほかの行を捨て、その分類を求めることも、バリデーションを走らせることもしません。
ファイルは、そうしたテーブルの最初に `"sample": N` と書きます。
`scan` と `merge` は `sample=1/N` と出し、`gaps` は、どちらかのファイルで抜き出したテーブルを、何よりも先に挙げます。

```
$ rowshape scan Member Loan --sample 2 --out prod-sample.json
wrote prod-sample.json
loans rows=3 shapes=3 sample=1/2
members rows=2 shapes=2 sample=1/2
$ rowshape gaps prod-sample.json test.json
loans sample 1/2 in prod-sample.json: a shape few rows hold can be missing
members sample 1/2 in prod-sample.json: a shape few rows hold can be missing
loans feature borrowed_at <=> returned_at after rows=1 echoes=2
...
```

抜き出しは、すぐには読み切れないほど大きなテーブルを最初に眺めるためのものです。
よくある形と、すべてを読むのにかかる時間がわかります。
rowshape の本来の目的には向きません。
古い版が残した行はたいてい少なく、k 行が持つ形は、N 行に 1 行の抜き出しから、おおよそ e^(-k/N) の割合で漏れます。
1 行だけの形は、100 行に 1 行の抜き出しなら、100 回に 99 回は漏れます。
上の例では、抜き出しは 13 行のうち 5 行を残し、`gaps` はコピー全体の特徴とペアの 12 行のうち 5 行だけを出しました。
空白の付いた名前も、一覧にないプランも、紛失したのに返却された貸し出しも出ていません。
`bench/scan.rb` が読む 80 万行の図書館アプリのコピーでは、100 行に 1 行の抜き出しは、全体のスキャンが 28.9 秒かかるところを 3.3 秒で終え、1,017 の形のうち 336 を持っていました。
テスト側を抜き出すと、`gaps` は、テストが作っている形まで挙げます。
本番にある形の行がないと決める前に、必要なら部分に分けて合わせ、すべての行を読んでください([docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md](../../docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md))。
