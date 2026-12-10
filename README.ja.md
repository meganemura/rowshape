# rowshape

rowshape は、本番のデータベースにはあってテストでは作られない行を見つけます。
古い版のコードが書いた行や、手で直した行、取り込んだ行のことです。
本物の値はデータベースの外に一切出さずに、そうした行の形をテストに渡します。

本番のコピーの各行を、**形** として読みます。
形とは、列ごとの値の分類(`nil`、`<min`、`len 2+ [ascii] pad`、`not listed` など)で、値そのものは含みません。
rowshape は形ごとの件数をシェイプファイルに残し、そのファイルからテストに次のものを渡します。

- 本番にはあってテストには無い形(`rowshape gaps`)
- 特徴のペアをすべて覆う少数の形と、それぞれの最小の行(`rowshape rows`)
- それらの形の中で行を引く hegeltest のジェネレーター(`Rowshape::Hegel.rows`)

## 見つかるもの

アプリのルートでスキャンを 2 回走らせます。
1 回は本番のコピーに対して、もう 1 回は今のコードが埋めたデータベース(フィクスチャを入れたテスト用データベースや、seeds で作ったもの)に対してです。
そのあと、2 つのファイルを比べます。

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

次の出力は、`test/fixtures/library` で実際に走らせたものです。
これは架空の図書館アプリで、会員(名前、プラン、延滞料)と貸し出し(書名、延長回数、紛失、返却日時)を持ちます。
このアプリの `config/environment.rb` は、`DATABASE_URL` の代わりに `LIBRARY_DATABASE` からデータベースのパスを読みます。
本番のコピーでは、11 行のうち 7 行が、今のコードでは作られない形で古いコードに残されています。

```
wrote prod.json
loans rows=5 shapes=5
members rows=6 shapes=6
```

```
loans feature renewals <min rows=1
loans feature rule renewals:greater_than_or_equal_to rows=1
loans candidate pair lost true + returned_at set rows=1
loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"returned_at":null}
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"returned_at":"2000-01-01T00:00:00Z"}
members feature fines_cents >max rows=1
members feature name empty rows=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1
members feature plan not listed rows=1
members feature rule fines_cents:less_than_or_equal_to rows=1
members feature rule name:blank rows=1
members feature rule name:too_long rows=1
members feature rule plan:inclusion rows=1
members row rule=name:blank {"name":"","plan":"plus","fines_cents":1}
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","fines_cents":5001}
members row rule=plan:inclusion {"name":"aa","plan":"a","fines_cents":1}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"plus","fines_cents":1}
members row rule=ok {"name":"a ","plan":"basic","fines_cents":0}
```

- `feature` の行は確かな差です。
  本番には、テストのどの行にも無い分類の値を持つ列があります。
  `rule` の特徴は、その行を今のバリデーションがどう拒むかを示します。
- `candidate pair` の行は、どちらのファイルにもある 2 つの特徴が、本番でだけ同じ行にそろっていることを示します。
  ここでは、紛失したのに返却もされた貸し出しです。
  ペアは候補であって、確かな差ではありません。
  テストが走るたびにランダムに埋める列(コードやトークン)があると、ペアは出たり消えたりします。
- `row` の行は、1 つの形の最小の行です。
  形は貪欲法で選ぶので、少ない行ですべての差が見えます。
  `rule=` は、その行を今のバリデーションがどう見るかで、`ok` か、報告された `attribute:error` の並びです。

テストがすべての特徴とペアを持っていれば、`gaps` は何も出さずに 0 で終わります。
差があれば 1 で終わるので、CI のジョブで走らせられます。

## テストで形を使う

シェイプファイルには、データベースの値を入れません。
例外は、取りうる値をコードが列挙している列(enum や inclusion バリデーション)の値だけです。
コミットする前にファイルを読んで確かめ、それからテストで読み込んでください。

`Rowshape::Hegel.rows` は、行を引く hegeltest のジェネレーターです。
引いた行は、どれも覆う形のどれか 1 つに入ります。
たとえば、アプリが `def initial = name[0].upcase` で会員の頭文字を表示しているとします。

```ruby
require "minitest/autorun"
require "rowshape/hegel"
require_relative "../config/environment"

class MemberTest < Minitest::Test
  include Hegel::Syntax::Methods

  MEMBERS = Rowshape.load("prod.json").table("members")

  def test_every_member_has_an_initial
    Hegel.test do |tc|
      row = tc.draw(Rowshape::Hegel.rows(MEMBERS))
      assert Member.instantiate(row).initial
    end
  end
end
```

`test.json` の形では、このテストは通ります。
`prod.json` の形では、古い版が空の名前を許した会員で落ちます。

```
Falsified after 4 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "fines_cents"=>1}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AAIAAAAACgEAAAACAQA="
...
NoMethodError: undefined method `upcase' for nil
    library.rb:15:in `initial'
```

`Model.instantiate` は、データベースから読んだときと同じやり方でレコードを作ります。
そのため、`normalizes` もバリデーションも行を書き換えません。
ジェネレーターは、今のルールが受け入れる形を拒む形より前に置き、それぞれの中では行の多い形を前に置きます。
失敗は、まだ落ちる中でいちばん単純な形と、その中のいちばん小さい値まで縮みます。
拒まれる形は、テストがほかの方法では作れないので、形を引く位置の半分以上を占めます。

hegeltest を使わずに同じ行を得るには `rowshape rows` を使います。
覆う形ごとに JSON を 1 行ずつ出します。

```
$ rowshape rows prod.json loans
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","returned_at":"set","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"returned_at":"2000-01-01T00:00:00Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","returned_at":"nil","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"returned_at":null}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ja]","renewals":"<min","lost":"false","returned_at":"nil","rule":"renewals:greater_than_or_equal_to"},"row":{"member_id":1,"title":"ああ","renewals":-1,"lost":false,"returned_at":null}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [digit]","renewals":"in","lost":"true","returned_at":"nil","rule":"ok"},"row":{"member_id":1,"title":"00","renewals":1,"lost":true,"returned_at":null}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","returned_at":"set","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"returned_at":"2000-01-01T00:00:00Z"}}
```

参照の列は、どの行でも 1 です。
テストが作った行を指すように書き換えてください。

## 値が分類になるまで

列の種類は、列の型とモデルでの宣言から決まります。
種類ごとに、保存された値の分類と、分類から値を作る向きの両方を 1 か所で持ちます。
そのため、形の最小の行も、ジェネレーターが引くどの行も、もとの形に戻ります。

| 種類 | 列 | 分類 | 最小の値 |
| --- | --- | --- | --- |
| reference | `belongs_to` の外部キー、または `_id` で終わる名前 | `nil`、`set` | `1` |
| time | datetime、date、time、timestamp | `nil`、`set`、`not time` | 2000-01-01 00:00:00 UTC、または `x` |
| boolean | boolean | `true`、`false`、`nil` | その値 |
| 範囲のある integer | リテラルの数を書いた numericality バリデーション | `<min`、`min`、`in`、`max`、`>max`、`nil`、`not integer` | 0 にいちばん近い値 |
| integer | 範囲なし | `neg`、`0`、`1`、`2+`、`nil`、`not integer` | 0 にいちばん近い値 |
| string | string、text | `empty`、`len 1 [kinds]`、`len 2+ [kinds]`、`len >MAX [kinds]`(値の前後に空白があれば ` pad` が付く)、`nil`、`not utf-8` | その分類でいちばん短い文字列 |
| 列挙された string | enum、またはリストを書いた inclusion バリデーション | `=value`、`not listed`、`nil` | その値、またはリストに無い単語 |
| other | float、decimal、JSON、binary など | `nil`、`set` | `0` |

- 文字列の文字の種類は `space`、`digit`、`ascii`、`ja`(ひらがな、カタカナ、漢字)、`other` です。
  前後の空白を除いた値から読みます。
  `MAX` は length バリデーションの `maximum` か `is` です。
- 保存された値が時刻として読めないとき、時刻は `not time` になります。
  単語、空の文字列、MySQL のゼロの日付などです。
  SQLite は datetime の列にどんな値でも保存し、取り込みがそうした値を残すことがあります。
- boolean は ActiveModel と同じように読みます。
  `0`、`"0"`、`"f"`、`"false"`、`"off"` は false です。
- メソッドやラムダで書いた範囲は、範囲として扱いません。
  走らせるまでコードの事実にならないからです。
- `created_at`、`updated_at`、主キーは除きます。
- `rule` の特徴は、`ok` か、今のバリデーションがその行の列について報告する `attribute:error` を並べたものです。
  `taken` と関連のエラーは、ほかの行によるので除きます。
  バリデーションが例外を出したときは `raised ErrorClass` になります。

ジェネレーターは、同じ分類のほかの値も引きます。
整数は範囲のどこからでも引き(上下が開いた範囲は 4 バイトの範囲で止めます)、文字列はその長さと文字の種類で引き、時刻は 2000 年以降から引きます。
古い行の値は範囲の端にあることが多いので、整数の選択の半分はいちばん小さいものを取ります。

## シェイプファイル

```json
{
  "version": 2,
  "tables": {
    "members": {
      "columns": [
        {"name":"name","kind":"string","min":null,"max":null,"max_length":20,"listed":null},
        {"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"]},
        {"name":"fines_cents","kind":"integer","min":0,"max":5000,"max_length":null,"listed":null}
      ],
      "shapes": [
        {"count":1,"features":[["name","empty"],["plan","=plus"],["fines_cents","in"],["rule","name:blank"]]},
        {"count":1,"features":[["name","len 2+ [ascii digit space]"],["plan","=basic"],["fines_cents",">max"],["rule","fines_cents:less_than_or_equal_to"]]},
        {"count":1,"features":[["name","len 2+ [ascii]"],["plan","not listed"],["fines_cents","in"],["rule","plan:inclusion"]]},
        {"count":1,"features":[["name","len 2+ [ascii] pad"],["plan","=basic"],["fines_cents","min"],["rule","ok"]]},
        {"count":1,"features":[["name","len 2+ [ja]"],["plan","=plus"],["fines_cents","min"],["rule","ok"]]},
        {"count":1,"features":[["name","len >20 [ascii]"],["plan","=plus"],["fines_cents","in"],["rule","name:too_long"]]}
      ]
    }
  }
}
```

- **5 未満の件数は 1 と書きます。**
  まれな形は特定の 1 人を指すことがあり、1 から 4 という件数は「まれ」以上のことを何も伝えません。
  ファイルから件数を足した値は、下限です。
- 列はコードの宣言で、データではありません。
  データベースから来る値は、`listed` の値と `=value` の分類だけで、どちらもコードがすでに持っています。
- テーブルと形は並べ替えてあり、1 行に 1 つの列か形を書きます。
  そのため、2 回のスキャンの差分を行ごとに読めます。

[docs/decisions/0001-the-shape-file-is-the-contract.md](docs/decisions/0001-the-shape-file-is-the-contract.md) に、このファイルを唯一の契約にした理由、値を分類にするのは列挙された列だけにした理由、覆う単位を形全体ではなくペアにした理由を書いています。

## ほかのコマンド

```
usage: rowshape scan MODEL... --out FILE [--no-rule]
       rowshape rows FILE TABLE
       rowshape gaps PROD_FILE TEST_FILE
       rowshape absent FILE TABLE [--min-expected N]
       rowshape results MODEL... [--no-rule]
```

`absent` は、1 つのファイルの中で一度も同じ行にそろわない特徴のペアを並べます。
どちらの特徴も、互いに無関係ならそろうはずの数だけ現れているものに限ります。
こうしたペアは、コードが口に出さずに守っているルールであることが多く、テストでコードがそれに頼っているかを確かめられます。
`--min-expected` は、2 つの特徴が無関係だった場合にそのペアが持つはずの件数の下限です(既定は 5)。
図書館アプリの `test.json` では次のようになります。

```
$ rowshape absent test.json loans --min-expected 0.7
loans never lost true + returned_at set expected=0.8
loans never renewals in + title len 2+ [ascii] expected=0.8
```

`results` は、1 行ごとに `{"table":..., "id":..., "key":[...]}` の JSON を 1 行出します。
キーはその行の特徴です。
変更の前後でコピーを比べるツールが、同じ流れを読みます。
行の id を含むので、出力はコピーのあるマシンの外に出さないでください。

`--no-rule` を付けると `rule` の特徴を除き、スキャンはバリデーションを走らせません。

## Ruby から使う

```ruby
file = Rowshape.scan([Member, Loan])   # in the app, against the copy
file.write("prod.json")

members = Rowshape.load("prod.json").table("members")   # a Rowshape::Census
members.cover                          # a few shapes, chosen greedily, that hold every pair of features
members.smallest_rows                  # {shape => row} for the cover
members.rejected                       # the shapes today's validations reject
members.absent_pairs(min_expected: 5)
(members - Rowshape.load("test.json").table("members")).lines   # the gap lines

Rowshape::Hegel.rows(members)                                  # rows of the cover
Rowshape::Hegel.rows(members, shapes: members.counts.keys)     # rows of every shape
```

スキャンは、`ActiveRecord::Base.while_preventing_writes` の中で、各テーブルを id の順にバッチで読みます。
本番のプライマリではなく、コピーに対して走らせてください。
すべての行を読み、`rule` が有効なら、問い合わせを伴うものも含めてすべてのバリデーションを走らせるからです。

## 入れ方

rowshape はまだ RubyGems にありません。
チェックアウトから、development と test のグループに足してください。

```ruby
gem "rowshape", path: "../rowshape"
```

Ruby 3.3 以上で動き、実行時の依存はありません。
スキャンはアプリ自身の ActiveRecord を使います。
`require "rowshape/hegel"` には、テストのバンドルに `hegeltest` が要ります。

## 限界

- 読めるのは ActiveRecord のモデルだけです。
- 分類は、その中の値については何も言いません。
  ある決まった値でだけ起きるバグには、別の特徴関数が要ります。
  `Rowshape::Features::_Function` がその継ぎ目です。
- 覆うのは特徴のペアすべてで、形全体すべてではありません。
  3 つの特徴がそろって初めて起きるバグには、`members.counts.keys` から引いてください。
- ほかの種類の列は `nil` か `set` だけで、最小の値は 0 です。
  0 がその型の値にならないところでは、テストが正しい型の値を入れてください。
- ライセンスはまだ決めていません。
