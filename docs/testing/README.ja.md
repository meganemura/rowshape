# 本番データの形をテストに使う

[rowshape](../../README.ja.md)

## 図書館アプリの出力例

次の出力は、`test/fixtures/library` で実際に走らせたものです。
これは架空の図書館アプリで、会員(名前、プラン、状態、延滞料、設定、論理削除した日時)と貸し出し(書名、延長回数、紛失、貸出日時、返却日時)を持ちます。
このアプリの `config/environment.rb` は、`DATABASE_URL` の代わりに `LIBRARY_DATABASE` からデータベースのパスを読みます。
本番のコピーでは、13 行のうち 11 行が、今のコードでは作られない形で古いコードに残されています。

```
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

```
loans feature borrowed_at <=> returned_at after rows=1 echoes=2
loans feature member parent missing rows=1 echoes=2
loans feature renewals <min rows=1 echoes=1
loans candidate pair lost true + returned_at set rows=1 echoes=3
loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10
loans row rule=ok {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"closed"}}
loans row rule=ok {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"} parents={"member":{"plan":"basic","status":"closed"}}
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"} parents={"member":{"plan":"basic","status":"active"}}
loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"active"}}
loans row rule=ok {"member_id":1,"title":"ああ","renewals":3,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":"missing"}
members feature fines_cents >max rows=1 echoes=1
members feature name empty rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
members row rule=name:blank {"name":"","plan":"plus","status":"active","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
members row rule=plan:inclusion {"name":"aa","plan":"a","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
```

- `feature` の行は確かな差です。
  本番には、テストのどの行にもない分類の値を持つ列か、2 つの時刻の前後か、親があります。
  ここでは、借りる前に返された貸し出しと、会員がもういない貸し出しと、名前が空の会員です。
- 同じ行が持ち、共通の列を読む特徴は 1 行にまとめます。
  `echoes=2` は、同じ行と同じ列を指す特徴がほかに 2 つあることを示します。
  ここでは、`borrowed_at <=> returned_at after` の陰に、返却時刻と、行を作った時刻や更新した時刻との前後があります。
  `member parent missing` の陰には `member.plan n/a` と `member.status n/a` があり、会員がいないことを会員の列について言い直しています。
  `rule` の特徴は、それが判定する分類の陰に入ります。
  `name empty` は `rule name:blank` の代わりでもあり、それはその行を今のバリデーションが拒む理由です。
  まとめた行には、前後を読まない特徴があればそれを、規則より分類を出すので、分類そのものが行になります。
  1 つの行がたまたま持つ 2 つの列の特徴は、2 行のままです。
  決めることが 2 つあるからです。
- `candidate pair` の行は、どちらのファイルにもある 2 つの特徴が、本番でだけ同じ行にそろっていることを示します。
  ここでは、紛失したのに返却もされた貸し出しと、退会した会員への貸し出しがまだ返っていないものです。
  今のコードは、貸し出し中のものがないときにだけ会員を退会させるので、後者を残しません。
  ペアは候補であって、確かな差ではありません。
  テストが走るたびにランダムに埋める列(コードやトークン)があると、ペアは出たり消えたりします。
- 同じ行が持つペアは 1 行にまとめます。
  `echoes=3` は、同じ行を指すペアがほかに 3 つあることを示します。
  ここでは、紛失した貸し出しの返却時刻と、ほかの時刻との前後です。
  まとめた行には、前後を読む数が最も少ないペアを出します。
  時刻が `nil` なら、その前後は `nil` を繰り返すだけだからです。
  `gaps --all` は、特徴とペアを 1 つずつ別の行に出します。
- `row` の行は、1 つの形の最小の行です。
  形は貪欲法で選び、1 つの形だけが持つ特徴やペアがあれば、その形を先に選びます。
  そのため、少ない行ですべての差が見えます。
  同じ形が持つ特徴とペアは 1 つと数えるので、`nil` の時刻を繰り返すだけの前後で行は増えません。
  行の時刻は、形のすべての前後を守ります。
  `rule=` は、その行を今のバリデーションがどう見るかで、`ok` か、報告された `attribute:error` の並びです。
  `children=` は、形が持つ子の数の分類です。
  テストは、行のそばにその数だけ子を作ります。
  `parents=` は、`belongs_to` ごとに行が要る親です。
  親の状態の列ごとのいちばん小さい値か、行に親がない理由(`"missing"`)を示します。
  テストは、親を先に書き込みます。

テストがすべての特徴とペアを持っていれば、`gaps` は何も出さずに 0 で終わります。
差があれば 1 で終わるので、CI のジョブで走らせられます。
読んだ特徴の違うスキャンの 2 つのファイルは断ります。
テストの側を `--no-rule` でスキャンしたなら `scan differs: rule true in prod.json, false in test.json` と出ます。
片方が読まなかった特徴は、スイッチだけで差になってしまうからです。
両方を同じスイッチでスキャンしてください。

### 1 テーブルずつ読む

テーブルの多いアプリでは、`gaps` を初めて読むと何百行にもなります。
`--summary` は、代わりにテーブルごとに 1 行を出し、差を持つ行が最も多いテーブルを先にします。

```
$ rowshape gaps prod.json test.json --summary
members rows=6 features=6 pairs=1
loans rows=5 features=3 pairs=2
```

- `rows=` は、そのテーブルの差のどれかの特徴かペアを持つ本番の行の数です。
  ファイルのどの数とも同じく、下限です。
  ファイルが数を隠しているときは `rows=` が無く、行の多いテーブルが先に来ます。
- `features=` と `pairs=` は、そのテーブルについて `gaps` が出す行の数です。
  `--all` では、特徴とペアを 1 つずつ数えます。
- どちらかのファイルが読めなかったテーブルは、`visits unread=Rowshape::Error` のように最初に来ます。
  コードの宣言に違いがあるテーブル(「2 つの版のコードが書いたファイル」を見てください)には `differences=` が付き、抜き出したテーブルには `sample=1/N` が付きます。
  `--decided` では、テーブルごとに `decided=` が付き、古くなった行があれば `stale=` が付きます(「決めた差」を見てください)。

次に、読むテーブルを 1 つか少しずつ名前で渡します。
`gaps PROD_FILE TEST_FILE TABLE...` は、それらのテーブルの行だけを、そのために選んだ `row` の行と一緒に出します。
終わりのコードも、それらのテーブルだけについての `gaps` と同じです。

```
$ rowshape gaps prod.json test.json members | grep -v ' row '
members feature fines_cents >max rows=1 echoes=1
members feature name empty rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
```

行のないテーブルは、まとめにも出ません。
本番のファイルにないテーブルの名前は、`no table visits in prod.json` と断ります。
打ち間違いが、差のないテーブルに見えてしまうからです。
大きなアプリで特徴の行をどうまとめたかと、断った案は、[docs/decisions/0028-gaps-reads-one-table-at-a-time.md](../../docs/decisions/0028-gaps-reads-one-table-at-a-time.md) に書いています。

## テストで形を使う

シェイプファイルには、データベースの値を入れません。
例外は、取りうる値をコードが列挙している列(enum や inclusion バリデーション)の値と、`--keys` で名前を挙げた JSON の列のキーだけです。
コミットする前に `rowshape audit` をファイルに走らせ、挙がったものを読んで確かめてください([ファイルに入れてよいもの](../formats/README.ja.md#ファイルに入れてよいもの)を参照)。
それからテストで読み込んでください。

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
Falsified after 34 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "status"=>"active", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC, "deleted_at"=>nil} children={"loans"=>1}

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
Falsified after 11 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "status"=>"active", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC, "deleted_at"=>nil} children={"loans"=>1}
  loan = {"member_id"=>1, "title"=>"a a", "renewals"=>1, "lost"=>false, "borrowed_at"=>2000-01-02 00:00:01 UTC, "returned_at"=>2000-01-01 00:00:00 UTC, "created_at"=>2000-01-02 00:00:01 UTC, "updated_at"=>2000-01-03 00:00:02 UTC} parents={"member"=>{"plan"=>"basic", "status"=>"closed"}}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXictc6xDQAgCETR+9g5kPuPJoU0GhMooCCPkEtuyWfiyzhQgIBdD/Xc/BtkMJ54CWwBuAGy"
...
  1) Failure:
MemberTest#test_no_member_has_borrowed_for_fewer_than_zero_days [test/member_test.rb:19]:
Expected -1.000011574074074 to be >= 0.
```

失敗は貸し出し 1 件まで縮んだので、会員は貸し出しをちょうど 1 件持つ最初の形になります。
ここでは、古い版が空の名前を許した会員です。
貸し出しは、まだ落ちる中でいちばん単純な形です。
貸し出しの `parents=` は、本番でのその会員が退会していたことを示します。
このテストが問うのは会員なので、どの貸し出しも引いた会員の下に置きます。
報告は、引いた値を、それを入れたローカル変数の名前で示します。
ここでは `row` と `loan` です。
式の中で引いた値は `draw` という名前になるので、引いた値はそれぞれ変数に入れてください。
ロールバックするので、あるテストケースの行は次のテストケースに残りません。
覆う形は表ごとに 1 度だけ選ばれて残ります。
そのため、最初の例のように `Rowshape::Hegel.rows` を `Hegel.test` の中で呼んでも重くなりません。

引いた行には `row.parents` もあります。
テーブルが読む `belongs_to` ごとに、先に書き込む親を示します。
中身は、`{"member" => {"plan" => "basic", "status" => "closed"}}` のように親の状態の列ごとに分類の中で引いた値か、行に親がない理由(`"missing"`、`"n/a"`、`"unknown type"`)です。
行はあるのにコードが関連から読めない親は `Rowshape::Parent::Hidden` で、その `state` が状態の列を持ちます。
親は列ではないので、行には入りません。
たとえば、アプリが `def borrower = member.name` で貸し出しごとに借りた人の名前を表示しているとします。
次のテストは、各貸し出しの会員を先に書き込みます。
その会員は、引いた会員に貸し出しが示す状態を入れたものです。
会員が `"missing"` なら、どの行も持たないキーで貸し出しを書き込みます。

```ruby
require "minitest/autorun"
require "rowshape/hegel"
require_relative "../config/environment"

class LoanTest < Minitest::Test
  PROD = Rowshape.load("prod.json")
  LOANS = Rowshape::Hegel.rows(PROD.table("loans"))
  MEMBERS = Rowshape::Hegel.rows(PROD.table("members"))

  def test_every_loan_names_its_borrower
    Hegel.test do |tc|
      loan = tc.draw(LOANS)
      member = tc.draw(MEMBERS)
      Loan.transaction do
        member_id =
          case loan.parents.fetch("member")
          in Hash => state then Rowshape.plant(Member, member.merge(state)).id
          in "missing" then Member.unscoped.maximum(:id).to_i + 1
          end
        assert Rowshape.plant(Loan, loan.merge("member_id" => member_id)).borrower
        raise ActiveRecord::Rollback
      end
    end
  end
end
```

`test.json` の形では、このテストは通ります。
`prod.json` の形では、古い版が会員を削除して残した貸し出しで落ちます。

```
Falsified after 8 test cases (0 discarded):

  loan = {"member_id"=>1, "title"=>"ああ", "renewals"=>3, "lost"=>false, "borrowed_at"=>2000-01-01 00:00:00 UTC, "returned_at"=>nil, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC} parents={"member"=>"missing"}
  member = {"name"=>"a ", "plan"=>"basic", "status"=>"active", "fines_cents"=>0, "preferences"=>{"a"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC, "deleted_at"=>nil} children={"loans"=>2}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXiclYyxCQAACMOs4OIn/v+gDjqJQjuUQCAhNUedoUEGMKBLfXAJrkJ0E4pEATs="
...
NoMethodError: undefined method `name' for nil
    app/models/loan.rb:2:in `borrower'
```

`"n/a"` は外部キーが `nil` だということなので、`nil` を入れます。
rowshape には、親を書き込むメソッドがありません。
`Rowshape.plant` は与えた 1 行だけを書くので、テストが書く行はすべてテストの中に見えます。
テスト用データベースに外部キーがあれば、会員のいない貸し出しの書き込みは `ActiveRecord::InvalidForeignKey` を上げます。
その拒否が見つけたことです。
本番はスキーマが拒む行を持っているので、キーが行よりあとにできたか、本番がキーを確かめていません。
その行はデータの直しです([skills/rowshape/SKILL.md](../../skills/rowshape/SKILL.md) に実際の実行を載せています)。

hegeltest を使わずに同じ行を得るには `rowshape rows` を使います。
覆う形ごとに JSON を 1 行ずつ出します。

```
$ rowshape rows prod.json loans
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"present","member.plan":"=basic","member.status":"=closed","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"parents":{"member":{"plan":"basic","status":"closed"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"present","member.plan":"=basic","member.status":"=active","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"},"parents":{"member":{"plan":"basic","status":"active"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"after","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"before","returned_at <=> updated_at":"before","member parent":"present","member.plan":"=basic","member.status":"=closed","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"},"parents":{"member":{"plan":"basic","status":"closed"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ja]","renewals":"<min","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"present","member.plan":"=basic","member.status":"=active","rule":"renewals:greater_than_or_equal_to"},"row":{"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"parents":{"member":{"plan":"basic","status":"active"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"before","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"after","returned_at <=> updated_at":"same","member parent":"present","member.plan":"=basic","member.status":"=active","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"},"parents":{"member":{"plan":"basic","status":"active"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [digit]","renewals":"in","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"present","member.plan":"=plus","member.status":"=active","rule":"ok"},"row":{"member_id":1,"title":"00","renewals":1,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"},"parents":{"member":{"plan":"plus","status":"active"}}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ja]","renewals":"max","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"missing","member.plan":"n/a","member.status":"n/a","rule":"ok"},"row":{"member_id":1,"title":"ああ","renewals":3,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"parents":{"member":"missing"}}
```

参照の列は、どの行でも 1 です。
テストが作った行を指すように書き換えてください。
子を数えるテーブルでは、各行に `"children"` も付きます。
`gaps` と同じく、子の数ごとの分類です。
親を読むテーブルでは、`gaps` と同じく `"parents"` も付きます。

## テストが作るものを記録する

多くのテストスイートは、行をテストごとにファクトリやアプリ自身のコマンドで作り、テストが終わるとロールバックします。
スイートのあとでテスト用データベースをスキャンしても、見つかるのは seeds とフィクスチャだけです。
すると `gaps` は、テストが作る形をすべて欠けていると言います。
`require "rowshape/recorder"` は、各テストが作った行の形を、ロールバックの前に記録します。
`test/test_helper.rb` の、アプリ自身の行のあとに次の行を足してください。

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

class ActiveSupport::TestCase
  teardown { ROWSHAPE.record }
  parallelize_teardown { |_| ROWSHAPE.write }
end
Minitest.after_run { ROWSHAPE.write }
```

- `watch` は、INSERT、REPLACE、UPDATE のそれぞれが書くテーブルを書き留めます。
  `insert_all` で作った行や、テストが手で走らせた SQL で作った行も、モデルを通して作った行と同じように数えます。
  文から読むのはテーブルの名前だけです。
- `record` は、各テストが終わるとき、そのトランザクションがロールバックする前に走ります。
  前の `record` のあとに書かれたテーブルと、その特徴がそれらを読むテーブルを、スキャンと同じコードでまるごと読みます。
  たとえば貸し出しが増えると、その会員の `loans count` が変わります。
  最初の `record` はすべてのテーブルを読むので、seeds とフィクスチャもファイルに入ります。
- `write` は、スイートが終わるときにファイルを書きます。
  並列のワーカーの中では、そのワーカーの部分をファイルの隣に書きます。
  スイート自身のプロセスでは、記録したものに部分を足してファイルを書き、部分を消します。
  そのため、同じ呼び出しを、各ワーカーが走らせる `parallelize_teardown` と、スイートのプロセスが走らせる `Minitest.after_run` の両方に置きます。
- `like:` は、本番のファイルからスイッチ、`--keys` の列、親の列を取ります。
  そのため 2 つのファイルは同じ特徴を持ち、`gaps` に断られません。
  記録するのは、ファイルのテーブルごとに 1 つのモデルです。
  `Member` のほかに管理画面用の会員のモデルがあるときのように、1 つのテーブルを複数のモデルが読むときは、テーブルの名前に合うモデルを選びます。
  ファイルが書くのはテーブルの名前で、モデルの名前ではありません。
  スキャンが別のモデルを読んだときは、`models:` を渡してください。
  スキャンが何を外したかもファイルに書かれないので、`except:` はスキャンの `--except` と同じものを渡してください。
  `like:` がないときは、スキャンと同じオプションを取ります。
  `models:`、`rule:`、`keys:`、`children:`、`parents:`、`parent_columns:`、`except:`、`counts:` です。

図書館アプリのスイート `test/fixtures/library/suite/` は、会員と貸し出しをモデルで作り、`insert_all` で貸し出しを 2 つ作り、SQL で会員を退会させます。
さらに、最初の例の名前が空の会員を `Rowshape.plant` で植えます。
その `test_helper.rb` は、アプリ自身の行と上の行です。
スイートのあと、最初の例の `prod.json` と比べると次のようになります。

```
$ rowshape gaps tmp/prod.json tmp/test.json | grep -v ' row '
loans feature borrowed_at <=> returned_at after rows=1 echoes=2
loans feature member parent missing rows=1 echoes=2
loans feature renewals <min rows=1 echoes=1
loans candidate pair lost true + returned_at set rows=1 echoes=3
loans candidate pair member.status =closed + returned_at nil rows=1 echoes=10
members feature fines_cents >max rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=4
members candidate pair loans count 1 + name empty rows=1 echoes=3
```

- `members feature name empty` と、それが代わりになる規則 `name:blank` は消えました。
  テストがその会員を植え、ロールバックの前にレコーダーがそれを読んだからです。
- `loans count 1 + name empty` は新しく出ました。
  本番の名前が空の会員は貸し出しを 1 つと 2 つのキーの設定を持ちますが、テストは会員だけを植えました。
  その陰にあるのは、同じ会員の規則と設定です。
  最初の例で、この会員の `row` の行は `children={"loans":"1"}` と言っているので、貸し出しも植えてください。
- `deleted_at set + loans count 2+` の `echoes=` が 1 つ減りました。
  テストが、貸し出し中の本を 2 冊持ち、設定のない会員を作ったからです。
  seeds はそういう会員を作りません。

行は、そのテーブルを読むテストのたびに数え直されます。
seeds とフィクスチャは、そのテーブルに書くテストのたびに数えられます。
そのため、記録したファイルの数は行の数ではありません。
形があるかないかだけが確かで、`gaps` がテストの側に問うのもそれだけです。
同じ理由で、各ペアをその特徴を持つ行の数で重み付けする `absent` は、記録したファイルではなく、データベースからスキャンしたファイルに対して走らせてください。

会員と貸し出しを 1 つずつ作る小さなテスト 300 個の図書館アプリのスイートでは、レコーダーのコストはテスト 1 つあたり 2.3 から 2.7 ms でした。
`bench/recorder.rb` を 3 回走らせた値で、それぞれ 5 回の中央値です。
共有の 4 CPU のマシンで、SQLite の上で測りました。

```
$ bundle exec ruby bench/recorder.rb
300 tests, 1 worker(s), median of 5 runs, on ruby 3.3.6 and sqlite
without  wall 1.14s  tests 0.51s
with     wall 1.85s  tests 1.28s
cost     0.77s of tests, 2.7 ms a test
```

ワーカー 2 つでは、テスト 1 つあたり 1.0 から 1.3 ms でした。
テストは、書いたテーブルの行をまるごと読む分を払います。
seeds が大きなテーブルを埋めるスイートでは、そのテーブルに書くテストのたびに、それだけ多く払います。

1 つのプロセスから fork したのではない複数のプロセスでスイートを走らせるときは、プロセスごとに別の `out:` を渡し、ファイルを合わせてください。
`rowshape merge tmp/test-1.json tmp/test-2.json --out tmp/test.json` のようにします。
RSpec では、同じ 3 つの呼び出しを `spec/rails_helper.rb` の、アプリ自身の行のあとに置きます。

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

RSpec.configure do |config|
  config.after { ROWSHAPE.record }
  config.after(:suite) { ROWSHAPE.write }
end
```

この RSpec の行は走らせていません。
rowshape の開発用バンドルに RSpec がないからです。
この行が書いたファイルを信じる前に、1 つの example だけが作る形がファイルにあるかを確かめてください。
レコーダーが文ではなくテーブルを読む理由と、その数が行の数でない理由は、[docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md](../../docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md) に書いています。
