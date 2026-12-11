# rowshape

rowshape は、本番のデータベースにはあってテストでは作られない行を見つけます。
古い版のコードが書いた行や、手で直した行、取り込んだ行のことです。
本物の値はデータベースの外に一切出さずに、そうした行の形をテストに渡します。

本番のコピーの各行を、**形** として読みます。
形とは、列ごとの値の分類(`nil`、`<min`、`len 2+ [ascii] pad`、`not listed` など)、時刻の組ごとの前後(`borrowed_at <=> returned_at after`)、`has_many` と `has_one` ごとの子の数(`loans count 2+`)です。
値そのものは含みません。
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
これは架空の図書館アプリで、会員(名前、プラン、延滞料、設定)と貸し出し(書名、延長回数、紛失、貸出日時、返却日時)を持ちます。
このアプリの `config/environment.rb` は、`DATABASE_URL` の代わりに `LIBRARY_DATABASE` からデータベースのパスを読みます。
本番のコピーでは、11 行のうち 9 行が、今のコードでは作られない形で古いコードに残されています。

```
wrote prod.json
loans rows=5 shapes=5
members rows=6 shapes=6
```

```
loans feature borrowed_at <=> returned_at after rows=1
loans feature renewals <min rows=1
loans feature returned_at <=> created_at before rows=1
loans feature returned_at <=> updated_at before rows=1
loans feature rule renewals:greater_than_or_equal_to rows=1
loans candidate pair lost true + returned_at set rows=1 echoes=3
loans row rule=ok {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"}
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}
loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}
members feature fines_cents >max rows=1
members feature name empty rows=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1
members feature plan not listed rows=1
members feature preferences string rows=1
members feature rule fines_cents:less_than_or_equal_to rows=1
members feature rule name:blank rows=1
members feature rule name:too_long rows=1
members feature rule plan:inclusion rows=1
members row rule=name:blank {"name":"","plan":"plus","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"1"}
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"1"}
members row rule=plan:inclusion {"name":"aa","plan":"a","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"0"}
members row rule=ok {"name":"a ","plan":"basic","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"plus","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} children={"loans":"1"}
```

- `feature` の行は確かな差です。
  本番には、テストのどの行にも無い分類の値を持つ列か、テストのどの行にも無い 2 つの時刻の前後があります。
  ここでは、借りる前に返された貸し出しで、行を作る前に返されたことにもなります。
  `rule` の特徴は、その行を今のバリデーションがどう拒むかを示します。
- `candidate pair` の行は、どちらのファイルにもある 2 つの特徴が、本番でだけ同じ行にそろっていることを示します。
  ここでは、紛失したのに返却もされた貸し出しです。
  ペアは候補であって、確かな差ではありません。
  テストが走るたびにランダムに埋める列(コードやトークン)があると、ペアは出たり消えたりします。
- 同じ行が持つペアは 1 行にまとめます。
  `echoes=3` は、同じ行を指すペアがほかに 3 つあることを示します。
  ここでは、紛失した貸し出しの返却時刻と、ほかの時刻との前後です。
  まとめた行には、前後を読む数が最も少ないペアを出します。
  時刻が `nil` なら、その前後は `nil` を繰り返すだけだからです。
  `gaps --all` は、ペアを 1 つずつ別の行に出します。
- `row` の行は、1 つの形の最小の行です。
  形は貪欲法で選び、1 つの形だけが持つ特徴やペアがあれば、その形を先に選びます。
  そのため、少ない行ですべての差が見えます。
  同じ形が持つ特徴とペアは 1 つと数えるので、`nil` の時刻を繰り返すだけの前後で行は増えません。
  行の時刻は、形のすべての前後を守ります。
  `rule=` は、その行を今のバリデーションがどう見るかで、`ok` か、報告された `attribute:error` の並びです。
  `children=` は、形が持つ子の数の分類です。
  テストは、行のそばにその数だけ子を作ります。

テストがすべての特徴とペアを持っていれば、`gaps` は何も出さずに 0 で終わります。
差があれば 1 で終わるので、CI のジョブで走らせられます。

## テストで形を使う

シェイプファイルには、データベースの値を入れません。
例外は、取りうる値をコードが列挙している列(enum や inclusion バリデーション)の値と、`--keys` で名前を挙げた JSON の列のキーだけです。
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
hegeltest は引いた値を `inspect` で表示します。
ここに載せた報告は Ruby 3.3 が表示したものです。
Ruby 3.4 以降は Hash を `{"name" => ""}` のように表示します。

```
Falsified after 10 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC} children={"loans"=>1}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXicrcmhEQAACAJAILqB+y8qQYpZAvccDafoEhcIGOgc+N4DQBAA2A=="
...
NoMethodError: undefined method `upcase' for nil
    app/models/member.rb:2:in `initial'
```

`Model.instantiate` は、データベースから読んだときと同じやり方でレコードを作ります。
そのため、`normalizes` もバリデーションも行を書き換えません。
ジェネレーターは、今のルールが受け入れる形を拒む形より前に置き、それぞれの中では行の多い形を前に置きます。
失敗は、まだ落ちる中でいちばん単純な形と、その中のいちばん小さい値まで縮みます。
拒まれる形は、テストがほかの方法では作れないので、形を引く位置の半分以上を占めます。

引いた行は Hash で、読み出しが 1 つ増えています。
`row.children` は、テーブルが数える関連ごとに、作る子の数を `{"loans" => 3}` のように返します。
その数は、行の分類の中で引きます(`2+` なら 2 から 5)。
子の数は列ではないので、行には入りません。
子はテストが作ります。

`Rowshape.plant(Model, row)` は、行を与えたとおりにテストのデータベースへ書き込み、読み直したレコードを返します。
バリデーションもコールバックも `normalizes` も通しません。
たとえば、アプリが `def days_out = returned_at && (returned_at - borrowed_at) / 86_400` で返却済みの貸し出しの日数を数え、`def days_borrowed = loans.filter_map(&:days_out).sum` で会員ごとの合計を出しているとします。
次のテストは、各形の会員を、行が示す数の貸し出しと一緒に書き込みます。

```ruby
require "minitest/autorun"
require "rowshape/hegel"
require_relative "../config/environment"

class MemberTest < Minitest::Test
  PROD = Rowshape.load("prod.json")
  MEMBERS = Rowshape::Hegel.rows(PROD.table("members"))
  LOANS = Rowshape::Hegel.rows(PROD.table("loans"))

  def test_no_member_has_borrowed_for_fewer_than_zero_days
    Hegel.test do |tc|
      row = tc.draw(MEMBERS)
      Member.transaction do
        member = Rowshape.plant(Member, row)
        row.children.fetch("loans").times do
          loan = tc.draw(LOANS)
          Rowshape.plant(Loan, loan.merge("member_id" => member.id))
        end
        assert_operator member.days_borrowed, :>=, 0
        raise ActiveRecord::Rollback
      end
    end
  end
end
```

`test.json` の形では、このテストは通ります。
`prod.json` の形では、借りた日の前日に返却されたと古い版が記録した貸し出しで落ちます。

```
Falsified after 1 test case (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC} children={"loans"=>1}
  loan = {"member_id"=>1, "title"=>"a a", "renewals"=>1, "lost"=>false, "borrowed_at"=>2000-01-02 00:00:01 UTC, "returned_at"=>2000-01-01 00:00:00 UTC, "created_at"=>2000-01-02 00:00:01 UTC, "updated_at"=>2000-01-03 00:00:02 UTC}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXictc6xCQAwCETR+6bLQNl/tFjEJiLYaCFPhOOOfDa+jAcFCNj30PSdGnSwKHM64AIBOQGx"
...
  1) Failure:
MemberTest#test_no_member_has_borrowed_for_fewer_than_zero_days [test/member_test.rb:19]:
Expected -1.000011574074074 to be >= 0.
```

失敗は貸し出し 1 件まで縮んだので、会員は貸し出しをちょうど 1 件持つ最初の形になります。
ここでは、古い版が空の名前を許した会員です。
貸し出しは、まだ落ちる中でいちばん単純な形です。
報告は、引いた値を、それを入れたローカル変数の名前で示します。
ここでは `row` と `loan` です。
式の中で引いた値は `draw` という名前になるので、引いた値はそれぞれ変数に入れてください。
ロールバックするので、あるテストケースの行は次のテストケースに残りません。
覆う形は表ごとに 1 度だけ選ばれて残ります。
そのため、最初の例のように `Rowshape::Hegel.rows` を `Hegel.test` の中で呼んでも重くなりません。

hegeltest を使わずに同じ行を得るには `rowshape rows` を使います。
覆う形ごとに JSON を 1 行ずつ出します。

```
$ rowshape rows prod.json loans
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"after","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"before","returned_at <=> updated_at":"before","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"before","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"after","returned_at <=> updated_at":"same","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [digit]","renewals":"in","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"ok"},"row":{"member_id":1,"title":"00","renewals":1,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ja]","renewals":"<min","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"renewals:greater_than_or_equal_to"},"row":{"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}}
```

参照の列は、どの行でも 1 です。
テストが作った行を指すように書き換えてください。
子を数えるテーブルでは、各行に `"children"` も付きます。
`gaps` と同じく、子の数ごとの分類です。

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
| JSON | json、jsonb | `null`、`bool`、`number`、`string`、`array 0`、`array 1`、`array 2+`、`object 0`、`object 1`、`object 2+`、`nil`、`not json` | `null`、`false`、`0`、`""`、`[]`、`[null]`、`{"a":null}` など、または `x` |
| other | float、decimal、binary など | `nil`、`set` | `0` |

- 文字列の文字の種類は `space`、`digit`、`ascii`、`ja`(ひらがな、カタカナ、漢字)、`other` です。
  前後の空白を除いた値から読みます。
  `MAX` は length バリデーションの `maximum` か `is` です。
- 保存された値が時刻として読めないとき、時刻は `not time` になります。
  単語、空の文字列、MySQL のゼロの日付などです。
  SQLite は datetime の列にどんな値でも保存し、取り込みがそうした値を残すことがあります。
- JSON の分類は、型と、配列やオブジェクトならその大きさの帯を表します。
  値は含まず、キーも、下で述べるように名前を挙げた列でなければ含みません。
  キーは、あるアプリでは名前でも、別のアプリではメールアドレスをキーにした対応表のように人のデータだからです。
  `null` は JSON の null で、`nil` は列に値が無いことです。
  `not json` は、パースできない保存されたテキストです。
- 行の中の JSON の値は、`JSON.parse` が返すもの(Hash、Array、数、真偽値)です。
  ただし JSON の文字列と null は、JSON のテキスト(`"\"\""` と `"null"`)のままにします。
  行の中の素の Ruby の文字列は JSON のテキストを表し、`nil` は値が無いことを表すからです。
  `Model.instantiate(row)` はすべての分類を読めます。
  `Rowshape.plant(Model, row)` はすべての分類を書けます。
- boolean は ActiveModel と同じように読みます。
  `0`、`"0"`、`"f"`、`"false"`、`"off"` は false です。
- メソッドやラムダで書いた範囲は、範囲として扱いません。
  走らせるまでコードの事実にならないからです。
- 主キーの列は、複数あればすべて除きます。
- `rule` の特徴は、`ok` か、今のバリデーションがその行の列について報告する `attribute:error` を並べたものです。
  `taken` と関連のエラーは、ほかの行によるので除きます。
  バリデーションが例外を出したときは `raised ErrorClass` になります。
- 複数のクラスが使うテーブルの継承の列(`type`、またはモデルの `inheritance_column`)は、列挙された string です。
  リストは、モデルと、コードが定義する各サブクラスの名前です。
  そのため、コードにもう無いクラスの行は `not listed` になります。
  各行はそれ自身のクラスとして読むので、ルールはそのクラスのバリデーションを走らせます。
  コードのどのクラスも指さない行のルールは、その行を find したときに出る `raised ActiveRecord::SubclassNotFound` です。
  基底クラスをスキャンしてください。
  サブクラスは自分の行しか読みません。
- モデルが `encrypts` する属性は other の種類で、`nil` か `set` です。
  暗号文の長さや文字は、値について何も言わないからです。
  この分類に鍵は要りません。
  ルールは値を読むので、アプリの鍵が無いところでは、値を持つ行のルールが `raised ActiveRecord::Encryption::Errors::Configuration` になります。
- `serialize` や `store` の列は、データベースが持つとおりに、列の型で分類します。
  text の列なら、モデルが読み戻す値ではなく、コーダーが書いた YAML や JSON の長さと文字で分類します。
- 形から作った行は、暗号化された列に `0` を、シリアライズされた列に `aa` のようなテキストを持ち、モデルはそれを読み戻せません。
  そうした属性を読むテストは、モデルを通して値を入れてください。
  [docs/decisions/0009-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](docs/decisions/0009-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md) を見てください。

### JSON の列のキー

JSON の分類は、ふつうキーを含みません。
ある列のキーがコードの書く名前だとスキャンに伝えたときだけ、キーを含めます。
伝え方は `--keys members.preferences`、または `Rowshape.scan(models, keys: ["members.preferences"])` です。
そのときオブジェクトの分類は、最上位のキーを並べ替えたもので、キーごとに値の型が付きます。
12 個より多いキーを持つオブジェクトは `object 13+ keys` になります。
それほど多いキーを持つものは、レコードよりも対応表であることが多いからです。
名前として読めないキーは、JSON の文字列として書きます。
その分類のいちばん小さいオブジェクトでは、各キーにその型のいちばん小さい値を入れます。
ファイルの中でその列には `"keys":true` が付くので、読む人はなぜキーがあるのかがわかります。
モデルの JSON の列ではない名前は、行を 1 つも読む前に拒みます。

名前を挙げるのは、コードがキーを書く列だけにしてください。
メールアドレスをキーにした対応表のように、人のデータをキーにした列では、キーそのものがデータです。

```
$ rowshape rows test.json members   # scanned with --keys members.preferences
{"count":1,"shape":{"name":"len 1 [ascii]","plan":"=plus","fines_cents":"in","preferences":"object {newsletter:bool}","created_at":"set","updated_at":"set","loans count":"1","rule":"ok"},"row":{"name":"a","plan":"plus","fines_cents":1,"preferences":{"newsletter":false},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"children":{"loans":"1"}}
```

### 2 つの時刻の前後

時刻の列の組ごとに、列の順で、形は `a <=> b` という特徴を持ちます。
分類は `before`、`same`、`after` のどれかで、どちらかの時刻が `nil` か `not time` なら `n/a` です。
除く組は `created_at` と `updated_at` の 1 つだけです。
Rails は作るときに両方を、そのあとは `updated_at` だけを書くので、この 2 つの前後は行がもう一度保存されたかどうかしか伝えません。
2 つのどちらも、ほかのすべての時刻とは組にします。

形の行は、すべての時刻を一度に作ります。
前後から時刻を順位に並べ、`same` の 2 つは同じ順位に置き、各順位を 1 つ前の順位の 1 日と 1 秒あとにします。
最初の順位は 2000-01-01 00:00:00 UTC です。
date の列は日を、time の列は時刻を残すので、行を書き込んだあとも前後はどちらでも保たれます。
どの行も持てない前後を持つ形、たとえば `before` が輪になる形では、別の形の行を作る代わりに `Rowshape::Unsatisfiable` を出します。
本物の行から読んだ形では、これは起きません。

ジェネレーターは、同じ分類のほかの値も引きます。
整数は範囲のどこからでも引き(上下が開いた範囲は 4 バイトの範囲で止めます)、文字列はその長さと文字の種類で引き、時刻は 2000 年以降から引きます。
1 つの行の時刻は、順位の順に 1 日から 1 年ほどの間をあけて引きます。
古い行の値は範囲の端にあることが多いので、整数の選択の半分はいちばん小さいものを取ります。
同じ形の行は、引いた値によらず同じ引き方をします。
そのため、落ちるプロパティは数千回ではなく数百回の実行で縮みます([docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md](docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md))。

### 行が持つ子の数

モデルの `has_many` と `has_one` ごとに、形は `<関連> count` という特徴を持ちます。
分類は `0`、`1`、`2+` のどれかで、子のテーブルのうち外部キーがその行を指す行の数です。
子が 2 つある `has_one` は `2+` です。
古いデータには、そうした形もありえます。
スキャンは、行のバッチごとに、関連 1 つにつきグループ化した問い合わせを 1 回走らせて子を数えます。
1 行ごとに問い合わせることはありません。
子のテーブルはほかのテーブルと同じくデフォルトスコープを外して読み、関連自身のスコープは並び順を除いて守ります。

次の 3 種類の関連は、グループ化した問い合わせ 1 回では数えられないので、数えません。
`through:` の子は、3 つ目のテーブルの行です。
`as:` の子は、親の id に加えて親の型も持ちます。
`->(member) { ... }` のようにオーナーを受け取るスコープは、オーナーごとに問い合わせが変わります。
`children: false` か `--no-children` を付けると、子を数えず、その問い合わせも走らせません。

子の数は列ではないので、形から作った行には入りません。
ファイルは、数えた関連の名前をテーブルの `children` に残します。
`gaps` と `rows` は、子の数ごとの分類を行のそばに出します。
`2+` の最小の数は 2 で、ジェネレーターは 2 から 5 を引きます。

## シェイプファイル

```json
{
  "version": 2,
  "tables": {
    "members": {
      "columns": [
        {"name":"name","kind":"string","min":null,"max":null,"max_length":20,"listed":null,"keys":false},
        {"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"],"keys":false},
        {"name":"fines_cents","kind":"integer","min":0,"max":5000,"max_length":null,"listed":null,"keys":false},
        {"name":"preferences","kind":"json","min":null,"max":null,"max_length":null,"listed":null,"keys":false},
        {"name":"created_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false},
        {"name":"updated_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false}
      ],
      "children": ["loans"],
      "shapes": [
        {"count":1,"features":[["name","empty"],["plan","=plus"],["fines_cents","in"],["preferences","object 2+"],["created_at","set"],["updated_at","set"],["loans count","1"],["rule","name:blank"]]},
        {"count":1,"features":[["name","len 2+ [ascii digit space]"],["plan","=basic"],["fines_cents",">max"],["preferences","nil"],["created_at","set"],["updated_at","set"],["loans count","1"],["rule","fines_cents:less_than_or_equal_to"]]},
        {"count":1,"features":[["name","len 2+ [ascii]"],["plan","not listed"],["fines_cents","in"],["preferences","nil"],["created_at","set"],["updated_at","set"],["loans count","0"],["rule","plan:inclusion"]]},
        {"count":1,"features":[["name","len 2+ [ascii] pad"],["plan","=basic"],["fines_cents","min"],["preferences","object 1"],["created_at","set"],["updated_at","set"],["loans count","2+"],["rule","ok"]]},
        {"count":1,"features":[["name","len 2+ [ja]"],["plan","=plus"],["fines_cents","min"],["preferences","string"],["created_at","set"],["updated_at","set"],["loans count","0"],["rule","ok"]]},
        {"count":1,"features":[["name","len >20 [ascii]"],["plan","=plus"],["fines_cents","in"],["preferences","object 1"],["created_at","set"],["updated_at","set"],["loans count","1"],["rule","name:too_long"]]}
      ]
    }
  }
}
```

- **5 未満の件数は 1 と書きます。**
  まれな形は特定の 1 人を指すことがあり、1 から 4 という件数は「まれ」以上のことを何も伝えません。
  ファイルから件数を足した値は、下限です。
- 列はコードの宣言で、データではありません。
  データベースから来る値は、`listed` の値と `=value` の分類(どちらもコードがすでに持っています)と、`keys` が true の JSON の列のキー(名前を挙げたのはあなたです)だけです。
- `children` は、形が数を持つ関連の名前です。
- テーブルと形は並べ替えてあり、1 行に 1 つの列か形を書きます。
  そのため、2 回のスキャンの差分を行ごとに読めます。

[docs/decisions/0001-the-shape-file-is-the-contract.md](docs/decisions/0001-the-shape-file-is-the-contract.md) に、このファイルを唯一の契約にした理由、値を分類にするのは列挙された列だけにした理由、覆う単位を形全体ではなくペアにした理由を書いています。

## ほかのコマンド

```
usage: rowshape scan [MODEL...] [--all] [--table NAME]... --out FILE [--no-rule] [--no-children]
                           [--keys TABLE.COLUMN]... [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N]
                           [--resume] [--pause MS]
       rowshape merge FILE... --out FILE
       rowshape rows FILE TABLE
       rowshape gaps PROD_FILE TEST_FILE [--all]
       rowshape absent FILE TABLE [--min-expected N] [--all]
       rowshape results MODEL... [--no-rule] [--no-children] [--keys TABLE.COLUMN]...
```

`absent` は、1 つのファイルの中で一度も同じ行にそろわない特徴のペアを並べます。
どちらの特徴も、互いに無関係ならそろうはずの数だけ現れているものに限ります。
こうしたペアは、コードが口に出さずに守っているルールであることが多く、テストでコードがそれに頼っているかを確かめられます。
同じ列を読む 2 つの特徴は組にしません。
そのため、`returned_at` の前後と `returned_at nil` のように、作り方からしてそろわないペアは出ません。
`--min-expected` は、2 つの特徴が無関係だった場合にそのペアが持つはずの件数の下限です(既定は 5)。
図書館アプリの `test.json` では次のようになります。

```
$ rowshape absent test.json loans --min-expected 0.7
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never renewals in + title len 2+ [ascii] expected=0.8
```

`gaps` と同じく、2 つの特徴を同じ 2 組の行が持つペアは 1 行にまとめます。
`echoes=3` は、同じ 2 組の行を指すペアがほかに 3 つあることを示します。
ここでは、紛失した貸し出しは返却されないという 1 つの事実を、返却時刻とほかの時刻との前後がそれぞれ繰り返しています。
`renewals max` の貸し出しは 1 件だけで、`title len 2+ [ja]` の貸し出しと同じ行です。
そのため、1 行目のペアの `renewals max` を題名に替えたペアも、同じ行にまとめます。
`absent --all` は、ペアを 1 つずつ別の行に出します。

`results` は、1 行ごとに `{"table":..., "id":..., "key":[...]}` の JSON を 1 行出します。
キーはその行の特徴です。
主キーが複数の列なら、id はその値の配列です。
変更の前後でコピーを比べるツールが、同じ流れを読みます。
行の id を含むので、出力はコピーのあるマシンの外に出さないでください。

`--no-rule` を付けると `rule` の特徴を除き、スキャンはバリデーションを走らせません。
`--no-children` を付けると子の数を除き、スキャンは子のテーブルに問い合わせません。
`--progress` を付けると、スキャンは 1 秒に 1 回まで、`members rows=104000 rows/s=20344` のような行を stderr に出します。
テーブル、そこまでに読んだ行数、そのテーブルを読み始めてからの毎秒の行数です。
stderr が端末のときは、付けなくても出します。
`--resume` を付けると、スキャンは場所を残し、止まっても続きから読めます(「大きなコピー」を見てください)。
図書館アプリの 80 万行のコピーでは、共有の 4 CPU のマシンで、スキャンはルールありで毎秒 22,788 行、ルールなしで毎秒 65,106 行を読みました。
1,000 万行なら、ルールありで約 7 分、ルールなしで 3 分足らずです。
ルールありの時間の半分は、アプリ自身のバリデーションです([docs/decisions/0003-read-each-row-of-a-copy-once.md](docs/decisions/0003-read-each-row-of-a-copy-once.md))。

## 大きなコピー

実際のサービスのコピーには数百のテーブルがあり、そのいくつかは数億の行を持ちます。
rowshape は、そうしたコピーを部分に分けて読み、そのファイルを合わせます。

### すべてのテーブル

`--all` は、名前を挙げたモデルのあとに、アプリのすべてのモデルを読みます。
各テーブルを 1 回ずつ、複数のクラスが使うテーブルは基底クラスで、名前の順に読みます。
Rails のアプリは先に丸ごと読み込むので、まだどのコードも名前を出していないモデルも含まれます。
`--table NAME` は、コードにモデルの無いテーブルを、スキャンが作るモデルを通して読みます。
列はデータベースが宣言するとおりに読み、名前が `_id` で終わる列は reference とします。
ルールと子の数は、コードだけが宣言するものなので、読みません。

読めないテーブルがあっても、スキャンは止まりません。
そのエラーはすぐに stderr に出し、要約とファイルにはテーブルの名前とエラーのクラスを書きます。
ほかのテーブルは読んで書き出し、最後にコマンドは 1 で終わります。
ファイルには、そのテーブルのそれ以外のものを何も入れません。
エラーの前に読んだ行はテーブル全体のように読めてしまい、エラーのメッセージにはデータベースが行の値を入れることがあるからです。
図書館アプリのカタログには、主キーの無いテーブル `visits`、コピーにテーブルの無いモデル `reviews`、古いコードが書いてどのモデルも読まないテーブル `legacy_fines` があります。

```
$ rowshape scan --all --table legacy_fines --out prod.json
reviews: ActiveRecord::StatementInvalid: Could not find table 'reviews'
visits: Rowshape::Error: visits has no primary key, and a scan pages by it
wrote prod.json
cards rows=6 shapes=2
holds rows=6 shapes=1
items rows=5 shapes=5
legacy_fines rows=2 shapes=2
loans rows=5 shapes=5
members rows=6 shapes=6
reviews error ActiveRecord::StatementInvalid
visits error Rowshape::Error
```

`gaps` は、どちらかのファイルが読めなかったテーブルを、`visits error Rowshape::Error in prod.json: its rows were not read` のように最初に出します。
そのテーブルの差は分からないので、差の行は出さず、1 で終わります。
`rows` と `absent` はそのテーブルを断り、`merge` はどれかのファイルが読めなかったテーブルを、読めなかったまま残します。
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
loans rows=5 shapes=5
members rows=6 shapes=6
```

この `prod.json` は、コピーを 1 回でスキャンしたファイルとバイト単位で同じです。
ファイルの件数は下限です。
5 未満の件数は 1 と書くからです。
合わせるときは、ファイルにある件数を足します。
そのため、合わせた件数が、ある形を持つ行の数を上回ることはなく、1 回のスキャンが書く件数を超えることもありません。
どの部分もその形を 2 から 4 件持っていなければ、1 回のスキャンが書く件数と同じになります([docs/decisions/0007-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](docs/decisions/0007-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md))。

テーブルを別のように書いたファイルは、足し合わせられないので、`merge` が断ります。
別のコードで読んだもの、`--keys` が違うもの、数えた子が違うものです。
`members differs: column preferences keys false in prod-1.json, true in keyed.json` のように出ます。
ファイルは自分が読んだ範囲を記録しません。
範囲は端をつないでください。
重なった範囲の 2 つのファイルは、重なった行を 2 回数えます。

### 止めて、続ける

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
loans rows=5 shapes=5
members rows=6 shapes=6
```

できるファイルは、一度も止まらなかったスキャンのファイルと同じです。
すべてのテーブルを読んでファイルを書いたら、フォルダーを消します。
読めなかったテーブルは場所を残すので、次に `--resume` で走らせると、そのテーブルだけを読みます。
`--resume` の無いスキャンは、場所が残っているところでは始めず、`prod.json.checkpoint holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again` と伝えます。
フラグを忘れただけで、何時間分もの行を読み直さないためです。
`--no-rule` や別の `--from` のように、特徴や列や行の違うスキャンが残した場所は、何が違うかを挙げて断ります。
続けるのは同じコピーに対してだけにしてください。
場所は、どのコピーを読んだかを何も言いません。

このフォルダーは、シェイプファイルが持たないものを持ちます。
正確な数と、最後に読んだ行のキーです。
キーは、コードやキーにしたメールアドレスのように、行の値のこともあります。
コピーのあるマシンの外に出さないでください。
場所を残す手間は小さなものです。
80 万行の図書館アプリのコピーで、ルールを外したとき、loans テーブルの場所は 369 の形で 40 kB、書くのに 0.46 ms でした。
1,000 行のバッチごとに場所を残しても、スキャンの 0.3% で、ばらつきの中に収まりました。
形 1 つあたりの手間が同じなら、形が 12,000 あるテーブルでは場所を書くのにバッチ 1 つ分の時間がかかるので、場所は 1 秒に 1 回書きます([docs/decisions/0011-a-scan-keeps-its-place-beside-the-file.md](docs/decisions/0011-a-scan-keeps-its-place-beside-the-file.md))。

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
loans rows=2 shapes=2 sample=1/2
members rows=2 shapes=2 sample=1/2
$ rowshape gaps prod-sample.json test.json
loans sample 1/2 in prod-sample.json: a shape few rows hold can be missing
members sample 1/2 in prod-sample.json: a shape few rows hold can be missing
loans feature borrowed_at <=> returned_at after rows=1
...
```

抜き出しは、すぐには読み切れないほど大きなテーブルを最初に眺めるためのものです。
よくある形と、すべてを読むのにかかる時間がわかります。
rowshape の本来の目的には向きません。
古い版が残した行はたいてい少なく、k 行が持つ形は、N 行に 1 行の抜き出しから、おおよそ e^(-k/N) の割合で漏れます。
1 行だけの形は、100 行に 1 行の抜き出しなら、100 回に 99 回は漏れます。
上の例では、抜き出しは 11 行のうち 4 行を残し、`gaps` はコピー全体の特徴とペアの 16 行のうち 9 行だけを出しました。
空白の付いた名前も、一覧にないプランも、紛失したのに返却された貸し出しも出ていません。
`bench/scan.rb` が読む 80 万行の図書館アプリのコピーでは、100 行に 1 行の抜き出しは、全体のスキャンが 28.9 秒かかるところを 3.3 秒で終え、1,017 の形のうち 336 を持っていました。
テスト側を抜き出すと、`gaps` は、テストが作っている形まで挙げます。
本番にある形の行がないと決める前に、必要なら部分に分けて合わせ、すべての行を読んでください([docs/decisions/0008-a-sample-is-chosen-by-key-and-named-first.md](docs/decisions/0008-a-sample-is-chosen-by-key-and-named-first.md))。

## Ruby から使う

```ruby
file = Rowshape.scan([Member, Loan])   # in the app, against the copy
file.write("prod.json")

every = Rowshape.scan(Rowshape::Source::ActiveRecord.models, tables: ["legacy_fines"], failed: ->(table, error) { warn "#{table}: #{error.message}" })
every.unread                           # {"reviews" => "ActiveRecord::StatementInvalid", "visits" => "Rowshape::Error"}

members = Rowshape.load("prod.json").table("members")   # a Rowshape::Census
members.cover                          # a few shapes, chosen greedily, that hold every pair of features
members.smallest_rows                  # {shape => row} for the cover
members.rejected                       # the shapes today's validations reject
members.absent_pairs(min_expected: 5)       # every absent pair, with the count it would have
members.absent_lines(min_expected: 5)       # one line per set of rows, as absent prints them; all: true gives each pair a line
(members - Rowshape.load("test.json").table("members")).lines   # the gap lines; lines(all: true) gives each pair a line

members.children(shape)                # {"loans" => "2+"}, the class of each child count

Rowshape::Hegel.rows(members)                                  # rows of the cover; row.children counts the children to make
Rowshape::Hegel.rows(members, shapes: members.counts.keys)     # rows of every shape

Rowshape.plant(Member, members.row(shape))   # in a test: writes the row as given, and gives Member.unscoped.find(id)
```

スキャンは、`ActiveRecord::Base.while_preventing_writes` の中で、各テーブルをキーの順にバッチで読みます。
本番のプライマリではなく、コピーに対して走らせてください。
すべての行を読み、`rule` が有効なら、問い合わせを伴うものも含めてすべてのバリデーションを走らせるからです。

`Rowshape.plant` は、rowshape で唯一書き込むメソッドです。
モデルの属性の型を通さずに Arel で INSERT を組むので、バリデーションもコールバックも `normalizes` も enum も動きません。
前後に空白のある名前は、空白を残したまま書きます。
`insert!` では、この空白が削られます。
データベースが拒むもの(NOT NULL、チェック制約、外部キー)は、ActiveRecord がその拒否に対して上げる例外になります。
時刻は、`Time` でも、`gaps` や `rows` が出す ISO 8601 のテキストでも、ActiveRecord がその列の型を書くときと同じ形で書きます。
形の行は主キーの列を持たないので、テキストや複数の列のように、データベースが作らないキーは行に入れてください。
`Rowshape.plant(Hold, row.merge("member_id" => member.id, "item_id" => item.id))` のように書きます。
`Rails.env.production?` が true のところでは、`Rowshape::InProduction` を上げて何も書きません。
[docs/decisions/0002-plant-below-the-attribute-types.md](docs/decisions/0002-plant-below-the-attribute-types.md) に、`insert!` が古い行をどう書き換えるかを記録しています。

## 入れ方

rowshape はまだ RubyGems にありません。
チェックアウトから、development と test のグループに足してください。

```ruby
gem "rowshape", path: "../rowshape"
```

Ruby 3.3 以上で動き、実行時の依存はありません。
スキャンはアプリ自身の ActiveRecord を使います。
`require "rowshape/hegel"` には、テストのバンドルに `hegeltest` が要ります。

スキャンと `Rowshape.plant` は、ActiveRecord 8.1 で SQLite、Postgres 16、MySQL 8.4 の上でテストしています。
同じ行からは、どのデータベースでも同じシェイプファイルができます（[docs/decisions/0005-the-same-shapes-on-every-database.md](docs/decisions/0005-the-same-shapes-on-every-database.md)）。

## エージェント向けのスキル

[skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) は、アプリの中での一巡りをコーディングエージェントに案内するスキルです。
本番のコピーと、テストが作るデータをスキャンし、`gaps` を読み、1 行ずつ扱いを決め、その行を失敗するテストに書き込むか、データの直しとして報告します。
gem にスキルが入っているので、`bundle install` のあと、アプリのルートで、アプリが使う版のスキルへのリンクを作ってください。

```sh
mkdir -p .claude/skills
ln -s "$(bundle info --path rowshape)/skills/rowshape" .claude/skills/rowshape
```

`.claude/skills/` は、Claude Code がプロジェクトのスキルを読む場所です。
ほかのエージェントでは、そのエージェントがスキルを読む場所にリンクを置いてください。

## 限界

- ActiveRecord を通して読みます。
  モデルの無いテーブルは、スキャンが作るモデルを通して読み(`--table`)、ルールと子の数は読みません。
  主キーの無いテーブルは読みません。
- 分類は、その中の値については何も言いません。
  ある決まった値でだけ起きるバグには、別の特徴関数が要ります。
  `Rowshape::Features::_Function` がその継ぎ目です。
- 覆うのは特徴のペアすべてで、形全体すべてではありません。
  3 つの特徴がそろって初めて起きるバグには、`members.counts.keys` から引いてください。
- ほかの種類の列は `nil` か `set` だけで、最小の値は 0 です。
  0 がその型の値にならないところでは、テストが正しい型の値を入れてください。
- 子の数は、行が持つ子の数だけを伝え、子が何を持つかは伝えません。
  子は、上の例のように、子のテーブル自身の形から引いてください。
- ライセンスはまだ決めていません。
