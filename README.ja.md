# rowshape

rowshape は、本番データベースには存在してもテストでは作成されない行を見つけます。
たとえば、旧バージョンのコードが書き込んだ行や、手作業で修正した行、外部から取り込んだ行です。
実際の値をデータベースの外に出さずに、こうした行の特徴をテストで使えるようにします。

rowshape は本番データベースのコピーを読み取り、次の特徴の組み合わせを行の**形**として扱います。
形に値そのものは含まれません。

- 各列の値の分類（`nil`、`<min`、`len 2+ [ascii] pad`、`not listed` など）
- 時刻のペアごとの前後関係（`borrowed_at <=> returned_at after`）
- `has_many` と `has_one` の関連ごとの子の数（`loans count 2+`）
- `belongs_to` の関連ごとの親の有無や状態（`member parent missing`、`member.status =closed`）

形ごとの件数をシェイプファイルに記録すると、テストで次のものを利用できます。

- 本番にだけ存在し、テストでは作成されない形（`rowshape gaps`）
- 特徴のペアをすべて網羅する少数の形と、各形を再現する最小限の行（`rowshape rows`）
- それらの形に合う行を生成する hegeltest のジェネレーター（`Rowshape::Hegel.rows`）

同じコピーを使って、ルールの変更をリリースする前に、新しいルールに違反する本番の行が何件あるかも確認できます。
対象はバリデーション、NOT NULL 制約、一意インデックス、チェック制約、外部キー制約です。
変更前と変更後のコードでそれぞれ `rowshape verdicts` を実行し、`rowshape compare` で結果を比較します。

## 見つかるもの

アプリのルートでスキャンを 2 回走らせます。
1 回は本番のコピーに対して、もう 1 回は今のコードが埋めたデータベース(フィクスチャを入れたテスト用データベースや、seeds で作ったもの)に対してです。
そのあと、2 つのファイルを比べます。

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

行をテストごとに作ってロールバックするテストスイートは、スキャンできるデータベースにその行を残しません。
その場合は、テストが走るあいだに記録してください(「テストが作るものを記録する」を見てください)。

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
大きなアプリで特徴の行をどうまとめたかと、断った案は、[docs/decisions/0028-gaps-reads-one-table-at-a-time.md](docs/decisions/0028-gaps-reads-one-table-at-a-time.md) に書いています。

## テストで形を使う

シェイプファイルには、データベースの値を入れません。
例外は、取りうる値をコードが列挙している列(enum や inclusion バリデーション)の値と、`--keys` で名前を挙げた JSON の列のキーだけです。
コミットする前に `rowshape audit` をファイルに走らせ、挙がったものを読んで確かめてください(「ファイルに入れてよいもの」を参照)。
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
その行はデータの直しです([skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) に実際の実行を載せています)。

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
| 列挙された string | enum、またはリストを書いた inclusion バリデーション | `=value`、`not listed`、`nil` | その値、またはリストにない単語 |
| 列挙された integer | integer の enum、またはリストを書いた inclusion バリデーション | `=value`、`not listed`、`nil`、`not integer` | その値、またはリストにない 0 以上でいちばん小さい整数 |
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
  `null` は JSON の null で、`nil` は列に値がないことです。
  `not json` は、パースできない保存されたテキストです。
- 行の中の JSON の値は、`JSON.parse` が返すもの(Hash、Array、数、真偽値)です。
  ただし JSON の文字列と null は、JSON のテキスト(`"\"\""` と `"null"`)のままにします。
  行の中の素の Ruby の文字列は JSON のテキストを表し、`nil` は値がないことを表すからです。
  `Model.instantiate(row)` はすべての分類を読めます。
  `Rowshape.plant(Model, row)` はすべての分類を書けます。
- 列挙された列の分類は、データベースが持つ値です。
  行もその値で作ります。
  `enum :state, {open: 0, closed: 1}` なら `=0` と `=1` になります。
- boolean は ActiveModel と同じように読みます。
  `0`、`"0"`、`"f"`、`"false"`、`"off"` は false です。
- メソッドやラムダで書いた範囲は、範囲として扱いません。
  走らせるまでコードの事実にならないからです。
- 主キーの列は、複数あればすべて除きます。
- `rule` の特徴は、`ok` か、今のバリデーションがその行の列について報告する `attribute:error` を並べたものです。
  `taken` と関連のエラーは、ほかの行によるので除きます。
  一意性のバリデーションは、スキャンが `rule` を読むあいだは動かないので、問い合わせを送りません。
  使用済みになる行は、代わりに `rowshape verdicts` が 1 回の問い合わせで数えます(「ルールを厳しくする前に」を見てください)。
  バリデーションが例外を出したときは `raised ErrorClass` になります。
  例外のクラスに名前がないときは、継承元のうち名前のある最初のクラスの名前になります。
  エラーの種類がシンボルでないときは `attribute:invalid` になります。
  たとえば `errors.add(:name, "#{name} is reserved")` の種類はメッセージで、値を含むことがあるからです。
  `:"#{name} is reserved"` のように識別子でないシンボルも、同じ理由で `invalid` になります。
- 複数のクラスが使うテーブルの継承の列(`type`、またはモデルの `inheritance_column`)は、列挙された string です。
  リストは、モデルと、コードが定義する各サブクラスの名前です。
  そのため、コードにもうないクラスの行は `not listed` になります。
  各行はそれ自身のクラスとして読むので、ルールはそのクラスのバリデーションを走らせます。
  コードのどのクラスも指さない行のルールは、その行を find したときに出る `raised ActiveRecord::SubclassNotFound` です。
  基底クラスをスキャンしてください。
  サブクラスは自分の行しか読みません。
- モデルが `encrypts` する属性は other の種類で、`nil` か `set` です。
  暗号文の長さや文字は、値について何も言わないからです。
  この分類に鍵は要りません。
  ルールは値を読むので、アプリの鍵がないところでは、値を持つ行のルールが `raised ActiveRecord::Encryption::Errors::Configuration` になります。
- `serialize` や `store` の列は、データベースが持つとおりに、列の型で分類します。
  text の列なら、モデルが読み戻す値ではなく、コーダーが書いた YAML や JSON の長さと文字で分類します。
- 形から作った行は、暗号化された列に `0` を、シリアライズされた列に `aa` のようなテキストを持ち、モデルはそれを読み戻せません。
  そうした属性を読むテストは、モデルを通して値を入れてください。
  [docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md) を見てください。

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
{"count":1,"shape":{"name":"len 1 [ascii]","plan":"=basic","status":"=active","fines_cents":"in","preferences":"object {newsletter:bool}","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"1","rule":"ok"},"row":{"name":"a","plan":"basic","status":"active","fines_cents":1,"preferences":{"newsletter":false},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"1"}}
```

### 2 つの時刻の前後関係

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

### 子レコードの数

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

### 親レコード

モデルの `belongs_to` ごとに、形は `<関連> parent` という特徴を持ちます。
分類は、外部キーが `nil` なら `n/a`、コードが関連から読める行を指していれば `present`、どの行も指していなければ `missing` です。
指す行はあっても、親のモデルのデフォルトスコープか関連自身のスコープがその行を外すなら `hidden` です。
コピーには行があるのに、コードは `nil` を読みます。
ポリモーフィックな `belongs_to` では、アプリのどのモデルも指さない型は `unknown type` になります。
型は行のテキストなので、分類には含めません。

親の状態の列ごとに、`<関連>.<列>` という特徴が増えます。
分類は、親自身のスキャンがその列に付ける分類(`member.status =closed` など)で、行に親が無ければ `n/a` です。
状態の列は、取りうる値をコードが列挙している親の列と、親の boolean の列です。
ほかの列は、`--parents TABLE.ASSOCIATION.COLUMN` か、Ruby では `parent_columns:` で名前を挙げます。
たとえば論理削除が書く時刻なら `--parents loans.member.deleted_at` です。
親の列ではない名前は、行を 1 つも読む前に拒みます。
ポリモーフィックな親は複数のテーブルの行なので、状態の列を持ちません。

図書館アプリの 2 回のスキャンに `--parents loans.member.deleted_at` を付けると、退会した会員の候補のペアは、論理削除した会員のペアに替わります。
退会した会員のペアは、その行の `echoes=` に数えられます。

```
loans candidate pair member.deleted_at set + returned_at nil rows=1 echoes=15
```

スキャンは、行のバッチごとに、関連 1 つにつき 1 回の問い合わせで親を探します。
1 行ごとに問い合わせることはありません。
ポリモーフィックな関連では、バッチが挙げる型ごとに 1 回です。
親のテーブルはほかのテーブルと同じくスコープを付けずに読むので、キーが指す行はすべて見つかります。
親のモデルにデフォルトスコープがあるか、関連が自分のスコープを持つときは、関連とバッチごとにもう 1 回問い合わせます。
デフォルトスコープの次に関連のスコープを並び順を除いて当て、見つかった行のうち関連から読めるものを尋ねます。
読めない行は、論理削除で隠れた親のように `hidden` です。
どちらのスコープもない親では、2 回目の問い合わせはしません。
オーナーを受け取るスコープと、複数の列からなる外部キーはたどりません。
`parents: false` か `--no-parents` を付けると、親を読まず、その問い合わせも走らせません。

親は、`belongs_to` が挙げる列で、その型にかかわらず探します。
そのため、`holds` の行は `cards` の行を、テキストのキーであるカードの番号で見つけます。
複数のクラスの行を持つテーブルの親は、そのクラスにかかわらず見つけます。
その型の列は、コードが値を列挙している列と同じく、親の状態の列の 1 つです。
コードがもう持たないクラスの `items` の行を指す `holds` の行は、`item.type not listed` になります。
親の暗号化された列は、コードが値を列挙していても、状態の列にはなりません。
スキャンはその列を、値があるかないかでしか読まないからです。
`--parents` で名前を挙げると、`nil` か `set` になります。
図書館アプリのカタログでは、コピーの `holds` に、テストの `holds` にない特徴が 4 つあります。

```
holds feature card parent hidden rows=1
holds feature card parent missing rows=1
holds feature item.type not listed rows=1
holds feature member.plan not listed rows=1
holds row rule=ok {"placed_at":"2000-01-01T00:00:00Z","card_number":1} parents={"member":{"plan":"basic","status":"active"},"item":{"type":"a"},"card":{}}
holds row rule=ok {"placed_at":"2000-01-01T00:00:00Z","card_number":1} parents={"member":{"plan":"basic","status":"closed"},"item":{"type":"Disc"},"card":"missing"}
holds row rule=ok {"placed_at":"2000-01-01T00:00:00Z","card_number":1} parents={"member":{"plan":"plus","status":"active"},"item":{"type":"Book"},"card":{"hidden":{}}}
holds row rule=ok {"placed_at":"2000-01-01T00:00:00Z","card_number":1} parents={"member":{"plan":"a","status":"active"},"item":{"type":"Book"},"card":{}}
```

親は列ではないので、形から作った行には入りません。
ファイルは関連の名前をテーブルの `parents` に残し、`gaps`、`rows`、`row.parents` は親を行のそばに出します。
[docs/decisions/0008-a-rows-parent-is-a-feature.md](docs/decisions/0008-a-rows-parent-is-a-feature.md) に、親を特徴にした理由と、親を書き込むメソッドを置かない理由を書いています。

## シェイプファイル

```json
{
  "version": 8,
  "scan": {"columns":true,"rule":true,"children":true,"parents":true,"counts":"banded"},
  "tables": {
    "members": {
      "columns": [
        {"name":"name","kind":"string","min":null,"max":null,"max_length":20,"listed":null,"keys":false},
        {"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"],"keys":false},
        {"name":"status","kind":"string","min":null,"max":null,"max_length":null,"listed":["active","closed"],"keys":false},
        {"name":"fines_cents","kind":"integer","min":0,"max":5000,"max_length":null,"listed":null,"keys":false},
        {"name":"preferences","kind":"json","min":null,"max":null,"max_length":null,"listed":null,"keys":false},
        {"name":"created_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false},
        {"name":"updated_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false},
        {"name":"deleted_at","kind":"time","min":null,"max":null,"max_length":null,"listed":null,"keys":false}
      ],
      "children": ["loans"],
      "parents": [],
      "constraints": [],
      "shapes": [
        {"count":1,"features":[["name","empty"],["plan","=plus"],["status","=active"],["fines_cents","in"],["preferences","object 2+"],["created_at","set"],["updated_at","set"],["deleted_at","nil"],["created_at <=> deleted_at","n/a"],["updated_at <=> deleted_at","n/a"],["loans count","1"],["rule","name:blank"]]},
        {"count":1,"features":[["name","len 2+ [ascii digit space]"],["plan","=basic"],["status","=closed"],["fines_cents",">max"],["preferences","nil"],["created_at","set"],["updated_at","set"],["deleted_at","set"],["created_at <=> deleted_at","before"],["updated_at <=> deleted_at","same"],["loans count","2+"],["rule","fines_cents:less_than_or_equal_to"]]},
        {"count":1,"features":[["name","len 2+ [ascii]"],["plan","not listed"],["status","=active"],["fines_cents","in"],["preferences","nil"],["created_at","set"],["updated_at","set"],["deleted_at","nil"],["created_at <=> deleted_at","n/a"],["updated_at <=> deleted_at","n/a"],["loans count","0"],["rule","plan:inclusion"]]},
        {"count":1,"features":[["name","len 2+ [ascii] pad"],["plan","=basic"],["status","=active"],["fines_cents","min"],["preferences","object 1"],["created_at","set"],["updated_at","set"],["deleted_at","nil"],["created_at <=> deleted_at","n/a"],["updated_at <=> deleted_at","n/a"],["loans count","2+"],["rule","ok"]]},
        {"count":1,"features":[["name","len 2+ [ja]"],["plan","=plus"],["status","=active"],["fines_cents","min"],["preferences","string"],["created_at","set"],["updated_at","set"],["deleted_at","nil"],["created_at <=> deleted_at","n/a"],["updated_at <=> deleted_at","n/a"],["loans count","0"],["rule","ok"]]},
        {"count":1,"features":[["name","len >20 [ascii]"],["plan","=basic"],["status","=active"],["fines_cents","in"],["preferences","object 1"],["created_at","set"],["updated_at","set"],["deleted_at","nil"],["created_at <=> deleted_at","n/a"],["updated_at <=> deleted_at","n/a"],["loans count","1"],["rule","name:too_long"]]}
      ]
    }
  }
}
```

- **5 未満の件数は 1 と書きます。**
  まれな形は特定の 1 人を指すことがあり、1 から 4 という件数は「まれ」以上のことを何も伝えません。
  ファイルから件数を足した値は、下限です。
  `scan --counts hidden` はすべての件数を 1 と書きます。
  そのときファイルは、コピーにどの形があるかだけを伝え、それぞれの形を何行が持つかは伝えません。
- `scan` は、スキャンを走らせたときのスイッチです。
  形が列ごとの分類を持つか、ルールを走らせたか、子を数えたか、親を読んだか、件数が `banded` か `hidden` かを書きます。
  これはコードではなく人が選ぶものなので、ファイルの先頭に 1 回だけ書きます。
  スイッチの違う 2 つのファイルは、`merge` も `gaps` も断ります。
- 列はコードの宣言で、データではありません。
  データベースから来る値は、`listed` の値と `=value` の分類(どちらもコードがすでに持っています)と、`keys` が true の JSON の列のキー(名前を挙げたのはあなたです)だけです。
- `children` は、形が数を持つ関連の名前です。
- `parents` には、形が親を持つ `belongs_to` ごとに、外部キー、ポリモーフィックなら型の列、親自身のテーブルが宣言するとおりの親の状態の列を書きます。
  会員にはありません。
  図書館の貸し出しには 1 つあります。

```json
"parents": [
  {"name":"member","foreign_key":"member_id","foreign_type":null,"columns":[{"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"],"keys":false},{"name":"status","kind":"string","min":null,"max":null,"max_length":null,"listed":["active","closed"],"keys":false}]}
]
```

- `constraints` には、形にはないけれど行が破りうる決まりと、それを破る行の数を書きます。
  スキャンは何も数えないので、スキャンのファイルでは空のリストです。
- テーブルと形は並べ替えてあり、1 行に 1 つの列か親か形を書きます。
  そのため、2 回のスキャンの差分を行ごとに読めます。
- `version` は、ファイルの形か分類の意味が変わると変わります。
  ファイルを読むコマンドはどれも、ほかのバージョンのファイルを `old.json: not a rowshape file: version 7, expected 8` のようにパスを付けて断ります。
  ないファイルには `no file nothing.json` と伝えます。
  スキャンし直してください。

[docs/decisions/0001-the-shape-file-is-the-contract.md](docs/decisions/0001-the-shape-file-is-the-contract.md) に、このファイルを唯一の契約にした理由、値を分類にするのは列挙された列だけにした理由、覆う単位を形全体ではなくペアにした理由を書いています。

### ファイルに入れてよいもの

シェイプファイルの文字列は、どれも次の 3 つのどれかです。
rowshape 自身の語(種類や、`nil`、`set`、`len 2+ [ascii]`、`before`、`2+`、`missing` のような分類)。
コードが宣言する名前(テーブル、列、関連、例外のクラス、バリデーションのエラーの種類)。
宣言した 2 つの例外(コードが列挙する列の値と、`--keys` で挙げた JSON の列のキー)。
それ以外を含むファイルは、どのコマンドもテーブルと特徴と文字列を挙げて断ります。
そのため、手で書き換えたファイルや、バグのあるスキャンが書いたファイルは読みません。

```
$ rowshape audit edited.json
edited.json: members plan has no class "Mei Tanaka"
```

レイアウトにない項目や、ファイルが書かない件数も断ります。
件数を丸めるファイルの 2 から 4、件数を隠すファイルの 1 以外がそれです。

`rowshape audit FILE` は、2 つめと 3 つめにあたる文字列をすべて、まとめて数えて表示します。
テーブル、列、関連、エラーの種類、例外を先に、続けて列ごとに列挙された値、最後に JSON の列ごとのキーです。
ファイルだけを読み、アプリもデータベースも使いません。
ファイルが文法に従っていれば 0 で、従っていなければ断る理由を出して 1 で終わります。

```
$ rowshape scan Member Loan --keys members.preferences --out prod.json
$ rowshape audit prod.json
tables 2: loans, members
columns loans 8: borrowed_at, created_at, lost, member_id, renewals, returned_at, title, updated_at
columns loans.member 2: plan, status
columns members 8: created_at, deleted_at, fines_cents, name, plan, preferences, status, updated_at
associations loans 1: member
associations members 1: loans
errors loans 1: greater_than_or_equal_to
errors members 4: blank, inclusion, less_than_or_equal_to, too_long
listed loans.member.plan 2: basic, plus
listed loans.member.status 2: active, closed
listed members.plan 2: basic, plus
listed members.status 2: active, closed
keys members.preferences 2: language, newsletter
```

ファイルがコピーのあるマシンを出る前に、これを読んでください。
コードが宣言する名前がデータかどうかは、文法では見分けられません。
`inclusion: {in: Plan.pluck(:name)}` のように、起動時にデータベースからリストを作るコードなら、そのリストはテーブルの値です。
JSON の列のキーが名前か人のデータかも、データの持ち主にしか決められません。
空白やカンマや改行を含む文字列は JSON で表示するので、見ればわかります。
文法と、それが見つけた 2 か所(スキャンが書くべきでない文字列を書いていたところ)は、[docs/decisions/0018-the-file-has-a-closed-grammar.md](docs/decisions/0018-the-file-has-a-closed-grammar.md) に書いています。

### テーブルや列を除外する

分類は値より伝えることが少なくても、何も伝えないわけではありません。
名前の長さや、自由に書く列がどの文字で書かれているかは伝わります。
`--except NAME` を付けると、テーブルや列や特徴をファイルから外せます。
取るのは、テーブル `members`、列 `members.name`、関連(子の数なら `members.loans`、親なら `loans.member`)、親の状態の列 `loans.member.plan` です。
挙げたものはどの形にも入らず、その名前もファイルに書きません。
それを読む特徴も一緒に外れます。
ほかの時刻との前後、外部キーか型の列かテーブルが外れた親、子のテーブルか外部キーが外れた子の数、その列についてのルールのエラーです。
バリデーションは走りますが、外した列だけにエラーがある行は `ok` になります。

```
$ rowshape scan Member Loan --except members.name --except loans.member.plan --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

何も指さない名前は、どの行も読む前に `no table, column, or association members.nmae to leave out of members, loans` と断ります。
綴りを間違えた名前を通すと、外したつもりの列がファイルに残るからです。
外したテーブルはまったく読まないので、`--all` ではコピーにないテーブルや読めないテーブルも外せます。

```
$ rowshape scan --all --table legacy_fines --except reviews --except visits --except cards.holder --out prod.json
wrote prod.json
cards rows=6 shapes=5
holds rows=7 shapes=7
items rows=5 shapes=5
legacy_fines rows=2 shapes=2
loans rows=7 shapes=7
members rows=6 shapes=6
```

何を外したかはファイルに書きません。
書けば、その名前がファイルに入るからです。
外した名前の違う部分は合わせられず、そういうスキャンが残した位置も断ります。
どちらも、違う列を挙げて断ります。
ファイルから作った行は、外した列の値を持ちません。
その列が `NOT NULL` で既定値もないときは、テストで値を与えてください。
与えないと、`Rowshape.plant` はデータベースの `NotNullViolation` で止まります。
特徴がそれを読むものと一緒に外れる理由は、[docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md](docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md) に書いています。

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
レコーダーが文ではなくテーブルを読む理由と、その数が行の数でない理由は、[docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md](docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md) に書いています。

## 決めた差

`gaps` の行の多くは、一度決めたらそのままです。
データの修正として報告した行は、修正が走るまで残ります。
偶然のペアは、ずっと偶然です。
`--decided FILE` は、そうした決定をテキストファイルから読みます。
1 行に 1 つの差を、`gaps` が出すとおりに `rows=` と `echoes=` を除いて書き、続けて ` # ` と理由を書きます。
理由は必須です。
空の行と `#` で始まる行はコメントです。
図書館アプリの `decided.txt` は次のとおりです。

```
# Gaps of the library app that the team decided. One gap per line, as
# rowshape gaps prints it without rows= and echoes=, then " # " and why.

loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix, with a check that returned_at >= borrowed_at
loans feature member parent missing # should not exist: reported as a data fix, with the foreign key loans lack
loans candidate pair member.status =closed + returned_at nil # should not exist: a loan out to a closed member, reported as a data fix
members feature name empty # today's code must handle it: test/models/member_test.rb plants it
```

```
$ rowshape gaps prod.json test.json --decided decided.txt
loans feature renewals <min rows=1 echoes=1
loans candidate pair lost true + returned_at set rows=1 echoes=3
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"} parents={"member":{"plan":"basic","status":"active"}}
loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"active"}}
members feature fines_cents >max rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
members row rule=plan:inclusion {"name":"aa","plan":"a","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
4 decided
```

- 決めた行は出ません。
  `row` の行は残った行のために選び直すので、最初の例の 11 行が 7 行になります。
  データの修正の行は、ほかのどの行も必要としなかったからです。
  最後の行は、ファイルが決めた行の数です。
- 1 つの行は、それと同じ行を指す特徴やペアの代わりでもあるので、それらも一緒に外れます。
  `member parent missing` を決めると、`member.plan n/a` と `member.status n/a` も決まります。
  `gaps --all` が出すとおりに陰の特徴やペアを書いた行は、それが陰に入っている行を決めます。
  そのため、特徴が 1 つずつ別の行だったころに書いたファイルも、同じ差を決めます。
  `--all` では特徴とペアごとに 1 行なので、それぞれを別に決めます。
- 2 つの版のコードの違いの行(下を見てください)も、差と同じように決められます。
  エラーの行と抜き出しの行は決められません。
  それが表す差がわからないからです。
- `gaps --decided` は、数の行のほかに何も残らなければ 0 で終わるので、ビルドで走らせられます。

どの差も決めない行は、古くなった行です。
テストがその行を作るようになったか、データがもうその行を持たないかです。
`gaps` はその行を `stale` に続けて書いたとおりに出し、1 で終わります。
こうしてファイルは縮みます。
名前が空の会員をテストが植え、レコーダーがスイートを記録し直したあとは、次のようになります。

```
$ rowshape gaps tmp/prod.json tmp/test.json --decided decided.txt | tail -2
stale members feature name empty # today's code must handle it: test/models/member_test.rb plants it
3 decided
```

理由のない行は、`decided.txt:4: no reason: write the gap, then " # " and why it is decided` と行番号を付けて断ります。
2 回決めた差と、数を付けたまま貼った行も断ります。
数はスキャンのたびに動くからです。
どちらかのファイルが読めなかったテーブルの行は、決めたことにも古くなったことにもなりません。
ふつうの理由は、エージェント向けのスキルの 3 つの判断です。
今日のコードがその行を扱うべき(植えるテストを書きます)、その行はあってはならない(どこに報告したかを書きます)、偶然(その列を書きます)です。

ファイルは特徴を分類で書くので、シェイプファイルが持ってよいもの以外の値は持ちません。
データベースから来るのは、リストされた値と JSON のキーだけです。
シェイプファイルを置いてよい場所に置いてください。
データの持ち主がシェイプファイルのコミットを認めるならアプリのリポジトリに、認めないならシェイプファイルの隣にです。
行が数を持たない理由と、古くなった行で失敗する理由は、[docs/decisions/0020-decided-gaps-stay-decided.md](docs/decisions/0020-decided-gaps-stay-decided.md) に書いています。

### テーブルや列をまとめて決める

今はテストしないと決めたテーブルや列は、まとめて決められます。
`TABLE *` はそのテーブルの差の行をすべて決め、`TABLE.COLUMN *` は、行そのものの特徴がその列を読む行をすべて決めます。
特徴はその列を読み、前後は 2 つの時刻を読み、親の特徴は親を見つけるキーを読み、規則はそのエラーが名指す属性を読みます。
子の数はどの列も読みません。
図書館アプリのファイル `wild.txt` は次のとおりです。

```
loans * # not tested now: the loans screen is being rewritten
members.name * # not tested now: names come from the sign-up form
members.nickname * # not tested now
```

```
$ rowshape gaps prod.json test.json --decided wild.txt | grep -v ' row '
members feature fines_cents >max rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
stale members.nickname * # not tested now
8 decided
$ rowshape gaps prod.json test.json --decided wild.txt --summary
members rows=3 features=3 pairs=1 decided=3 stale=1
loans rows=0 features=0 pairs=0 decided=5
8 decided
```

- ワイルドカードは大ざっぱな道具です。
  今届く行に加えて、次のスキャンが見つけるそのテーブルや列の行も、誰も読まないまま決めてしまいます。
  できるところでは 1 行ずつ決め、ワイルドカードはチームがテストしないと決めたものに、理由を添えて使ってください。
- 数は決めた行の数なので、`loans *` は 5 と数えます。
- 退会した会員のペアは残ります。
  その陰のペアの 1 つは名前を読みますが、出ているペアはどちらも名前を読みません。
  列のワイルドカードが決めるのは、行が名指すものであって、その陰のものではありません。
- ワイルドカードは、コードの宣言の違いを決めません。
  違いはコードのことで、データのことではないからです。
  ここでは `members.nickname *` がどの行にも届かないので、ふつうの行と同じく古くなった行です。
- ワイルドカードにも、行と同じく理由が要ります。

## 2 つの版のコードが書いたファイル

本番は誰かがコピーに触れられるときに、そのときデプロイされていたコードでスキャンします。
テストは今日のブランチのコードでスキャンします。
すると 2 つのファイルは、同じテーブルを 2 つの版のコードとして宣言します。
分類の意味も、それぞれの側の宣言に従います。
上限が 5000 から 9000 に動いた列の `max` や、リストに値が 1 つ増えた列の `not listed` がそうです。
`gaps` は宣言の違いを先に 1 行ずつ挙げ、残りは両側が分類で同じ値を指すところだけを比べます。

`test/fixtures/library/next.rb` は、1 か月後の図書館アプリです。
`plan` に `gold` が加わり、延滞料は 9000 まで認め、会員にニックネームがあります。
本番を最初の例と同じく先月のコードでスキャンし、テストを 1 か月後のコードでスキャンすると、次のようになります。

```
$ rowshape gaps prod.json test.json
loans.member.plan listed +gold only in TEST
members.plan listed +gold only in TEST
members.fines_cents max 5000 in PROD, 9000 in TEST
members column nickname only in TEST
...
members feature name empty rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=5
members row rule=name:blank {"name":"","plan":"plus","status":"active","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
```

`...` は `loans` の行です。
貸し出しは変わっていないので、最初の例と同じ行が並びます。

- 違いの行は、テーブルと、それを持つ側を挙げます。
  片側にしかない列、`children`、`parent`。
  分類の意味を動かす属性(`kind`、`min`、`max`、`max_length`、`keys`、親の `foreign_key` と `foreign_type`)。
  片側のリストにしかない値(テーブルの列でも、親の状態の列でも同じです)。
  片側だけがルールを走らせたときの `rule only in PROD` です。
- 最初の例にあった `fines_cents >max`、`plan not listed`、その 2 つの列についてのルールのエラーは、ここにはありません。
  上限 5000 での `>max` は、6000 と 12000 を見分けられません。
  `not listed` は `gold` のプランで、テストのコードはそれをリストに持っています。
  数の帯は上下限が同じときだけ、文字列の長さは上限が同じときだけ比べます。
  `not listed` は両方のリストが同じ値を持つときだけ、`=value` は相手のリストにその値があるときに比べます。
  `nil` と、種類が同じなら `not integer`、`empty`、`not utf-8` は、両側で同じ意味です。
  別の宣言を持つ列についてのルールのエラーは比べません。
  両側にある列のどれかの宣言が違うときは、`rule ok` も比べません。
  `ok` はすべてのバリデーションの判定だからです。
- 片側にしか持てない特徴は差ではありません。
  本番のどの行もニックネームを持ちませんが、`nickname` の行はありません。
- `row` の行は、本番自身の形を、本番のコードの宣言どおりに作ったものです。
  `"fines_cents":5001` は先月の上限での `>max` の最小値で、`deleted_at set + loans count 2+` を示すためにまだ出ます。

違いがあると、差と同じく `gaps` は 1 で終わります。
別の版の rowshape が書いたファイルは今までどおり断ります。
スイッチの違うファイルも断ります。
それはコードではなく、人の選択で別の特徴を持つからです。

### 2 回の本番スキャンの結果を比較する

本番の 2 回のスキャンを新しい方を先にして比べると、その月に何が増えたかの報告になります。
1 か月後のコピーで、コードがニックネームと貸し出しのある gold の会員も作ったときは、次のとおりです。

```
$ rowshape gaps prod-now.json prod.json
loans.member.plan listed +gold only in PROD
members.plan listed +gold only in PROD
members.fines_cents max 9000 in PROD, 5000 in TEST
members column nickname only in PROD
loans candidate pair lost false + renewals min rows=1 echoes=3
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"gold","status":"active"}}
members candidate pair loans count 1 + name len 2+ [ascii] rows=1 echoes=1
members row rule=ok {"name":"aa","plan":"gold","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null,"nickname":"aa"} children={"loans":"1"}
```

違いの行は、コードが今は宣言していて以前はしていなかったことを示します。
差は、新しい会員とその貸し出しです。
古いコードが残した gold の会員は今では `=gold` で `ok` になり、延滞料 9000 の会員は今では `max` で `ok` になりました。
どちらも変わったのはコードだけなので、差にはなりません。
どの分類を比べるか、片側にしかない特徴がなぜ差にならないかは、[docs/decisions/0019-files-of-two-versions-of-the-code.md](docs/decisions/0019-files-of-two-versions-of-the-code.md) に書いています。

## ルールを厳しくする前に

同じコピーは、もう 1 つの問いにも答えます。
変更がバリデーション、NOT NULL、一意のインデックス、チェック制約、外部キーを足すとき、本番が持つ行のうちいくつがそれで不正になるか、という問いです。
`rowshape verdicts` は、変更の片側のコードでコピーを読みます。
`rowshape compare` は、その変更が動かすものを出します。

```
git switch main && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out base.json
git switch stricter-members && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out head.json
bundle exec rowshape compare base.json head.json
```

それぞれの側は自分のコードで別のプロセスとして走るので、相手の側のコードを必要としません。
どちらの側も同じコピーを読みます。
各側のスキーマは、その側のテスト用データベースが持つものです。
`db:test:prepare` が、その側の `db/schema.rb` から読み込みます。

`test/fixtures/library/stricter.rb` は、図書館アプリのルールを変えたものです。
会員は設定を持たなければならず、延滞料は 200 までで、名前は大文字と小文字を問わずほかの会員と重なってはいけません。
古い版が延長回数を 0 未満で残した貸し出しは、確かめる前に延長 0 回として読みます。
会員が一度に予約できる資料は 1 つです。
そのスキーマは、会員の設定への NOT NULL、会員の名前と予約の会員への一意のインデックス、延長回数が 0 から 3 であるというチェック制約、貸し出しから会員への外部キーを足します。
コピーは、最初の例のものにカタログの予約を加えたものです。
`config/environment.rb` は、テスト用データベースのパスを `LIBRARY_SCHEMA` から読みます。
1 つ目のコマンドは今のルールで、2 つ目は厳しいルールで走らせます。

```
$ rowshape verdicts Member Loan Hold --out base.json
wrote base.json
wrote base.json.rows
holds rows=7 shapes=1
loans rows=7 shapes=2
members rows=6 shapes=5
$ rowshape verdicts Member Loan Hold --out head.json
wrote head.json
wrote head.json.rows
holds rows=7 shapes=1
loans rows=7 shapes=1
members rows=6 shapes=5
$ rowshape compare base.json head.json
holds unique member_id: 0 -> 1-4
holds uniqueness member_id: 0 -> 1-4
loans check renewals_in_range: 0 -> 1-4
loans error renewals:greater_than_or_equal_to: 1-4 -> 0
loans foreign key member_id: 0 -> 1-4
members error preferences:blank: 0 -> 2-8
members uniqueness name: 0 -> not counted (type)
members.preferences not null: 0 -> 1-4
```

- `<table> error <error>` の行は、判定がそのエラーを含むテーブルの行を、変更の前と後で数えます。
  判定はスキャンの `rule` の特徴と同じで、`ok` か、その側のバリデーションが報告する `attribute:error` です。
  エラーはそのうちの 1 つか、`raised Class` です。
  エラーが増えた行も、前からのエラーは持ったままです。
  そのため、ルールを 1 つ足す変更は、その行がほかに何を破っていても、新しいエラーの 1 行になります。
  両側で同じように不正な行は、行になりません。
  名前が空の会員がその例で、これはこの変更のせいではありません。
- エラーの件数は、そのエラーを含む判定の件数を、ファイルが書いたとおりに足したものです。
  変更の後、設定のない会員は 2 人です。
  1 人は新しい延滞料の上限を超え、もう 1 人は上限を超えたうえに、もう挙げられていないプランを持っています。
  1 から 4 行の判定が 2 つなので、2 から 8 行です。
  ファイルはエラーごとの件数を書きません。
  その件数があると、同じエラーを含むほかの判定の件数との引き算で、5 未満の判定の件数が戻ってしまうからです。
  そのため、`members error fines_cents:less_than_or_equal_to` は行になりません。
  前は 5000 を超える会員が 1 人、今は 200 を超える会員が 2 人で、1 から 4 と 2 から 8 は同じ件数でありうるからです。
- `--combinations` を付けると、判定の行 `<table> rule <verdict>` も出します。
  それぞれ、ちょうどそのエラーの組を持つ行の件数です。
  判定が変わった行は、ある行から抜けて別の行に入るので、1 つのルールがいくつもの行を動かします。

```
$ rowshape compare base.json head.json --combinations | grep rule
loans rule renewals:greater_than_or_equal_to: 1-4 -> 0
members rule fines_cents:less_than_or_equal_to: 1-4 -> 0
members rule fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank: 0 -> 1-4
members rule fines_cents:less_than_or_equal_to,preferences:blank: 0 -> 1-4
members rule plan:inclusion: 1-4 -> 0
```

- 判定は、その側のコードが読んだとおりの行について、コードが言うことです。
  つまり、`before_validation` のコールバックを含めた `valid?` です。
  行を書き換えるコールバックはそのまま走りますが、何も書き込みません。
  スキャンが書き込みを断るからです。
  厳しい `Loan` は、延長回数が 0 未満の貸し出しを延長 0 回として読みます。
  そのため、延長回数 -1 の貸し出しは変更の後では `ok` になり、`renewals:greater_than_or_equal_to` の行は 0 になります。
  コピーには -1 のまま残っていて、スキーマが足すチェック制約がその貸し出しを数えます(`loans check renewals_in_range: 0 -> 1-4`)。
  判定は、次にその行を保存するときにコードが受け付けるかを示します。
  制約は、保存されているとおりの行をデータベースが受け付けるかを示します。
  その制約を足すマイグレーションが見つけるのと同じものです。
- ほかの行は制約です。
  制約は、保存された行が破るルールのうち、`valid?` が走らせないものです。
  テーブルの行を読んだあとに、コピーへの SQL 1 回で数えます。
  制約になるのは、まずコードの一意性のバリデーションです(`members uniqueness name`)。
  スコープがあれば ` scope a,b` が、サブクラスが宣言するものには ` of Class` が付きます。
  次に、その側のスキーマが宣言していてコピーにない NOT NULL(`members.preferences not null`)、一意のインデックス(`holds unique member_id`)、チェック制約(`loans check renewals_in_range`)、外部キー(`loans foreign key member_id`)です。
  条件付きの一意のインデックスと式への一意のインデックスは、`holds unique index NAME` と名前で呼びます。
  チェック制約も名前で呼び、式では呼びません。
  式にはリテラルが入りうるからです。
  同じ名前になる 2 つの制約、たとえば条件の違う同じ列への一意性のバリデーション 2 つには、番号を付けます(`members uniqueness name 2`)。
- その側のスキーマは、アプリのテスト環境のデータベースです。
  接続自身の `columns`、`indexes`、`check_constraints`、`foreign_keys` で読みます。
  マイグレーションは走らせないので、マイグレーションが最初に止まる 1 つだけでなく、すべての制約を数えます。
  コピーが一部の列への一意のインデックスで覆っている一意のインデックスは、制約になりません。
  名前が違っても式が同じチェック制約も、制約になりません。
  コピーにあっても検証済みでないチェック制約や外部キーは、制約になります。
  その行は一度も確かめられていないからです。
  `--schema-from NAME` はアプリのデータベース設定の別の環境を、`--schema-from URL` は URL で指したデータベースを読みます。
  `--no-schema` はどれも読まず、一意性のバリデーションだけを数えます。
  スキーマのデータベースは、コピーと同じアダプターでなければなりません。
  アダプターが違うと、スキーマの書き方も違うからです。
- 一意性のバリデーションは、スキャンが `rule` を読むあいだは問い合わせを送りません(「値が分類になるまで」を見てください)。
  その制約は、バリデーション自身の問い合わせが使用済みとする行を、バリデーションと同じ比べ方で数えます。
  `case_sensitive` にはアダプターの比べ方を使い、`scope` の各列は `nil` 同士を等しいとして比べ、レコードを取らない `conditions` も守ります。
  素の SQL でたどれないものは数えず、理由を示します。
  上の `not counted (type)` は、厳しい `Member` が、バリデーションが比べる前に名前を整える(`normalizes`)からです。
  理由には次のものがあります。
  `if`、`unless`、レコードを取る `conditions`、`allow_blank`。
  関連の名前で指した属性には `association`。
  `normalizes`、enum、`encrypts` が型を飾る属性には `type`。
  コピーにないものには `no column` と `no table`。
  式への一意のインデックスと列の先頭部分への一意のインデックスには `expression` と `lengths`。
  コピーが断った問い合わせには `raised CLASS`。
  制約が比べるのは保存されている値で、`before_validation` が書くはずの値ではありません。
- `compare` は、前と後の 2 つの値が 1 つの件数になりえない対象を、対象の順に `<target>: <before> -> <after>` と出します。
  1 行でも出せば 1 で終わります。
  値はファイルが書いたとおりで、`0`、5 以上の件数、ファイルが帯にした件数の `1-4`、ファイルが隠した件数の `>0`、`not counted (reason)` のどれかです。
  エラーの値は、その判定の値の和です。
  たとえば `2-8` で、隠した件数 2 つなら `>1` です。
  ファイルが挙げない対象は `0` です。
  そのため、1 から 4 のあいだで動いた件数は行になりません。
  隠した件数の横にある 7 も行になりません。
  隠した件数も 7 でありうるからです。
  同じ 2 つの側を `--counts hidden` で読んだファイルのあいだでは、行はエラーや制約が現れたか消えたかを示します。

```
$ rowshape compare base-hidden.json head-hidden.json | grep error
loans error renewals:greater_than_or_equal_to: >0 -> 0
members error preferences:blank: 0 -> >1
```

どちらかのファイルが読めなかったテーブルは、`<table> error <Class> in <file>: its rows were not read` と最初に挙げ、それ以上は比べません。
`compare` は、`scan` のファイルを `scan.json is no file of rowshape verdicts: its scan read the columns` と断ります。
テーブルの抜き出し方が違うファイルも断ります。
制約を SQL で数え、スキーマをマイグレーションせずに読む理由は、[docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md) に書いています。

### 宣言した違い

行を不正にするつもりの変更は、コードの横でそう書きます。
プルリクエストの説明や、変更が足すファイルに書く Markdown の表です。
`compare --declared FILE` は、FILE の中で見出しが `| Target | Observation | Before | After |` である最初の表を読みます。

```
| Target | Observation | Before | After |
| --- | --- | --- | --- |
| members.preferences not null | x_constraint_broken | 0 | >0 |
| members error preferences:blank | x_row_invalid | 0 | >0 |
| members error fines_cents:less_than_or_equal_to | x_row_invalid | any | >0 |
| members uniqueness name | x_constraint_broken | 0 | any |
| loans error renewals:greater_than_or_equal_to | x_row_invalid | any | 0 |
| loans check renewals_in_range | x_constraint_broken | 0 | 1-4 |
| loans foreign key member_id | x_constraint_broken | 0 | 0 |
```

```
$ rowshape compare base.json head.json --declared declared.md
holds unique member_id: 0 -> 1-4
holds uniqueness member_id: 0 -> 1-4
mismatch loans foreign key member_id: 0 -> 1-4, declared 0 -> 0
6 declared
```

- Target は、`compare` が出すとおりの対象です。
  バッククォートで囲んでもかまいません。
  Observation は、エラーと判定なら `x_row_invalid`、制約なら `x_constraint_broken` です。
  ほかの Observation の行はほかのツールのものとして、そのままにします。
  そのため、1 つの表に両方を書けます。
- 変更のルールが出すエラーを、ルール 1 つにつき 1 行で宣言します。
  その行がほかに何を破っていてもかまいません。
  チームは、コピーを読む前に表を書けます。
  `--combinations` の行である判定を書いてもかまいません。
  どの行も宣言していない判定は、`--combinations` のときだけ出します。
  出ないものを宣言してもかまいません。
  `members error fines_cents:less_than_or_equal_to` は、変更の後の件数が 0 より多くありうるので、合っています。
- Before と After は、件数、`1-4` のような範囲、`>N`、`any` のどれかです。
  コピーは毎日変わります。
  件数が動くところは範囲か `>0` で、気にしないところは `any` で宣言します。
  `not counted` に合うのも `any` だけです。
- ファイルが書いた値と宣言した値の両方でありうる件数があれば、その宣言は合っています。
  `1-4` は `2`、`0-2`、`>0` に合い、`>0` は 0 以外のすべての件数に合います。
- どの行も宣言していない違いは、`--declared` がないときと同じく出します。
  ファイルが合わない宣言は、両方の値を書いた `mismatch` の行になります。
  最後の行は、合った宣言の数です。
  宣言していない違いか合わない宣言があると、`compare` は 1 で終わります。
  ここでは、チームは 2 つの資料を予約している会員を考えておらず、すべての貸し出しに会員がいると思っていました。
- 次のものは、行番号を添えて断ります。
  ファイルが別の Observation で見る対象(`declared.md:3: members unique name is observed as x_constraint_broken, not x_row_invalid`)。
  2 回宣言した対象。
  どの形でもない値(`declared.md:3: "few" is no count, range such as 1-4, >N, or any`)。
  そうした表のないファイル。

`compare --json` は、違いを 1 つずつ JSON の 1 行で出します。
宣言を独自の形式で読むツールのためです。
隠した件数は `"max":null`、数えなかった制約は `{"not_counted":"type"}`、どちらかのファイルが読めなかったテーブルは `{"table":...,"unread":...,"file":...}` です。

```
$ rowshape compare base.json head.json --json | head -2
{"target":"holds unique member_id","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"min":1,"max":4}}
{"target":"holds uniqueness member_id","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"min":1,"max":4}}
```

件数をなぜ範囲として比べるのか、宣言をなぜ Markdown の表にしたのかは、[docs/decisions/0024-compare-prints-what-a-change-moves.md](docs/decisions/0024-compare-prints-what-a-change-moves.md) に書いています。
行がエラーの組ではなくエラーを数える理由は、[docs/decisions/0027-compare-prints-each-error.md](docs/decisions/0027-compare-prints-each-error.md) に書いています。

### コピーの外に出るもの

判定のファイルはシェイプファイルなので、同じ守りがあります。
入っている文字列は、コードとスキーマが宣言した名前と rowshape 自身の言葉だけで、`audit` がそれを並べます。
5 未満の件数は 1 と書き、`--counts hidden` はすべての件数を 1 と書きます。

```
$ rowshape audit head.json
tables 3: holds, loans, members
columns holds 3: card_number, member_id, placed_at
columns loans 8: borrowed_at, created_at, lost, member_id, renewals, returned_at, title, updated_at
columns members 8: created_at, deleted_at, fines_cents, name, plan, preferences, status, updated_at
constraints loans 1: renewals_in_range
errors members 4: blank, inclusion, less_than_or_equal_to, too_long
listed members.plan 2: basic, plus
listed members.status 2: active, closed
```

横にある `FILE.rows` には、判定が ok でない行のキーを、1 行に 1 つの JSON で書きます。
データを直す人が、件数の指す行を見つけるためのものです。

```
$ cat head.json.rows
{"table":"members","id":2,"verdict":"name:blank"}
{"table":"members","id":3,"verdict":"fines_cents:less_than_or_equal_to,preferences:blank"}
{"table":"members","id":4,"verdict":"name:too_long"}
{"table":"members","id":5,"verdict":"fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank"}
```

キーは値でありうる(キーになっているメールアドレスなど)ので、このファイルはチェックポイントと同じく、コピーのあるマシンに置いておいてください。
制約の問い合わせは行を数えるだけで、どの行かは挙げません。
そのため、制約だけを破る行はここに現れません。

### 大きなコピーで、前と後

`verdicts` は `scan` と同じようにコピーを読みます。
`--all`、`--table`、`--except`、`--from` と `--to`、`--sample`、`--batch`、`--resume`、`--pause`、`--counts hidden`、`--progress` が使え、`merge` は部分のファイルを足し合わせます。
制約は、`--sample` を付けても部分のすべての行で数えます。
抜き出しはキーのダイジェストで選ぶので、SQL では計算できないからです。
再開したスキャンは、各テーブルの制約を 1 回だけ数え、`FILE.rows` を続きの場所まで切り詰めます。
`--table NAME` は、モデルのないテーブルについてスキーマの制約だけを読みます。
ルールを宣言するのはコードだけだからです。
`verdicts` が読まない特徴のスイッチ(`--no-rule`、`--no-children`、`--no-parents`、`--keys`、`--parents`)は断ります。

`bench/verdicts.rb` が読む 80 万行の図書館のコピーでは、厳しいルールでの `verdicts Member Loan` は、3 回の実行で 30 秒から 36 秒かかりました。
ルールだけのスキャンは 40 秒から 43 秒でした。
判定のほうが速いのは、判定のファイルが列の分類を持たないからです。
5 つの制約は合わせて 0.2 秒ほどで、1 つあたり 0.01 秒から 0.09 秒でした。
SQL で数えた一意性のバリデーションは 0.08 秒、スコープ付きで 0.10 秒、条件付きで 0.30 秒でした([docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md))。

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
`absent` はペアを特徴ごとの行数で重みづけするので、このファイルを `prod.json hides its counts, and absent weighs each pair by them` と断ります([docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md](docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md))。
`--progress` を付けると、スキャンは 1 秒に 1 回まで、`members rows=100000 rows/s=16182` のような行を stderr に出します。
テーブル、そこまでに読んだ行数、そのテーブルを読み始めてからの毎秒の行数です。
stderr が端末のときは、付けなくても出します。
`--resume` を付けると、スキャンは場所を残し、止まっても続きから読めます(「大きなコピー」を見てください)。
図書館アプリの 80 万行のコピーでは、共有の 4 CPU のマシンで、スキャンはルールありで毎秒 19,288 行、ルールも子もなしで毎秒 47,916 行を読みました。
1,000 万行なら、ルールありで約 9 分、ルールなしで 4 分足らずです。
ルールありの時間の半分は、アプリ自身のバリデーションです([docs/decisions/0003-read-each-row-of-a-copy-once.md](docs/decisions/0003-read-each-row-of-a-copy-once.md))。
60 万件の貸出の親を読むのに、600 回の問い合わせと 5 秒から 6 秒がかかりました。
`--no-parents` を付けると、ルールありで毎秒 22,771 行、ルールも子もなしで毎秒 68,786 行を読みました([docs/decisions/0008-a-rows-parent-is-a-feature.md](docs/decisions/0008-a-rows-parent-is-a-feature.md))。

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
どの部分もその形を 2 から 4 件持っていなければ、1 回のスキャンが書く件数と同じになります([docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md))。

スイッチの違うファイルは足し合わせられないので、`merge` がスイッチを挙げて断ります。
`--no-rule` でスキャンしたファイルなら `scan differs: rule true in prod-1.json, false in bare.json` と出ます。
`--no-children`、`--no-parents`、`--counts hidden` も同じです。
テーブルを別のように書いたファイルも足し合わせられないので、`merge` がテーブルを挙げて断ります。
別のコードで読んだもの、`--keys` が違うもの、親の列が違うものです。
`members differs: column preferences keys false in prod-1.json, true in keyed.json` のように出ます。
`--parents loans.member.deleted_at` を付けてスキャンしたファイルなら、`loans differs: parent member columns plan, status in prod-1.json, plan, status, deleted_at in deleted.json` と出ます。
部分のスキャンは、行の親を親のテーブル全体から探します。
そのため、ある範囲の貸し出しは別の範囲の会員を見つけ、部分は親を含めて 1 回のスキャンのファイルに合わさります([docs/decisions/0015-parents-in-a-scan-of-parts.md](docs/decisions/0015-parents-in-a-scan-of-parts.md))。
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
形 1 つあたりの手間が同じなら、形が 12,000 あるテーブルでは場所を書くのにバッチ 1 つ分の時間がかかるので、場所は 1 秒に 1 回書きます([docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md](docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md))。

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
本番にある形の行がないと決める前に、必要なら部分に分けて合わせ、すべての行を読んでください([docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md](docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md))。

## Ruby から使う

```ruby
file = Rowshape.scan([Member, Loan])   # in the app, against the copy
file.write("prod.json")
file.scan                              # the switches it ran with: rule, children, parents, counts
Rowshape.scan([Member, Loan], counts: :hidden)   # every count written as 1
Rowshape.scan([Member, Loan], except: ["members.name", "loans.member.plan"])   # in no shape, and not named in the file
Rowshape::Grammar.audit(Rowshape.load("prod.json"))   # the lines rowshape audit prints; load refuses a file outside the grammar
Rowshape.scan([Loan], parent_columns: ["loans.member.deleted_at"])   # a state column the code does not list; parents: false reads no parent

every = Rowshape.scan(Rowshape::Source::ActiveRecord.models, tables: ["legacy_fines"], failed: ->(table, error) { warn "#{table}: #{error.message}" })
every.unread                           # {"reviews" => "ActiveRecord::StatementInvalid", "visits" => "Rowshape::Error"}

keys = Rowshape::Verdicts::RowsFile.new("prod.json.rows")   # the key of each row whose verdict is not ok, which stays with the copy
verdicts = Rowshape.verdicts([Member, Loan], schema: "test", rows: keys)   # in the app, against the copy; takes scan's from:, to:, sample:, checkpoint:, pause:, counts:, except:
verdicts.table("members").constraints.map(&:name)   # ["members unique name", "members uniqueness name", "members.preferences not null"]
Rowshape::Verdicts.compare(Rowshape.load("base.json"), Rowshape.load("head.json")).map(&:line)   # the lines compare prints; combinations: true adds the verdicts; to_h gives a line of compare --json

members = Rowshape.load("prod.json").table("members")   # a Rowshape::Census
members.cover                          # a few shapes, chosen greedily, that hold every pair of features
members.smallest_rows                  # {shape => row} for the cover
members.rejected                       # the shapes today's validations reject
members.absent_pairs(min_expected: 5)       # every absent pair, with the count it would have
members.absent_lines(min_expected: 5)       # one line per set of rows, as absent prints them; all: true gives each pair a line
(members - Rowshape.load("test.json").table("members")).lines   # the gap lines; lines(all: true) gives each feature and each pair a line
tests = Rowshape.load("test.json").table("members")
Rowshape::Comparison.differences(members, tests)                                    # the difference lines of two versions of the code
members.gap(tests, comparable: Rowshape::Comparison.comparable(members, tests)).lines   # the gaps where both sides mean the same values, as gaps prints them
gap = members - tests
gap.rows                               # the rows of production that hold any line of the gap, as gaps --summary prints them
decided, stale = Rowshape::Decided.read("decided.txt").judge(gap.keys, echoes: gap.echoes, reads: gap.reads)   # the lines the file decides, by an echo or a wildcard too, and the file's lines that decide none
gap.without(decided).lines                                              # the gap lines left, with the row lines chosen again

require "rowshape/recorder"
recorder = Rowshape::Recorder.new(like: "prod.json", out: "test.json").watch   # notes the tables each statement writes
recorder.record                        # as a test ends, before it rolls back: reads the tables it wrote, and those whose features read them
recorder.file                          # a Rowshape::ShapeFile of what was recorded
recorder.write                         # at the end: a worker writes its part, the suite's process adds the parts and writes test.json
recorder.unwatch

members.children(shape)                # {"loans" => "2+"}, the class of each child count

loans = Rowshape.load("prod.json").table("loans")
loans.parents(shape)                   # {"member" => {"plan" => "basic", "status" => "closed"}}, or {"member" => "missing"}

Rowshape::Hegel.rows(members)                                  # rows of the cover; row.children counts the children to make
Rowshape::Hegel.rows(members, shapes: members.counts.keys)     # rows of every shape
Rowshape::Hegel.rows(loans)                                    # row.parents names the parent to plant first

Rowshape.plant(Member, members.row(shape))   # in a test: writes the row as given, and gives Member.unscoped.find(id)
```

スキャンは、`ActiveRecord::Base.while_preventing_writes` の中で、各テーブルをキーの順にバッチで読みます。
本番のプライマリではなく、コピーに対して走らせてください。
すべての行を読み、`rule` が有効なら、問い合わせを伴うものも含めてすべてのバリデーションを走らせるからです。
ただし一意性のバリデーションは除きます。
これは行ごとにテーブルに問い合わせ、そのエラー `taken` はほかの行によるもので、`rule` には入らないからです。
飛ばすのはスキャンを走らせるファイバーの中だけなので、スキャンを走らせたコンソールでは、アプリのとおりにバリデーションが動きます。
`bench/verdicts.rb` が読む図書館のコピーでは、どの 2 人の会員も同じ値を持たずインデックスもない列への一意性のバリデーションが、1 行あたり 13 ms から 19 ms かかっていました。
20 万人の会員で 1 時間ほどです。
厳しいルールで全会員のルールを読むのは、今は 14.5 秒です([docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md](docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md))。

`Rowshape.plant` は、rowshape で唯一書き込むメソッドです。
モデルの属性の型を通さずに Arel で INSERT を組むので、バリデーションもコールバックも `normalizes` も enum も動きません。
前後に空白のある名前は、空白を残したまま書きます。
`insert!` では、この空白が削られます。
データベースが拒むもの(NOT NULL、チェック制約、外部キー)は、ActiveRecord がその拒否に対して上げる例外になります。
時刻は、`Time` でも、`gaps` や `rows` が出す ISO 8601 のテキストでも、ActiveRecord がその列の型を書くときと同じ形で書きます。
形の行は主キーの列を持たないので、テキストや複数の列のように、データベースが作らないキーは行に入れてください。
`Rowshape.plant(Hold, row.merge("member_id" => member.id, "item_id" => item.id))` のように書きます。
型が `a` の `items` の行のように、型がコードのどのクラスも指さない行は、モデルの find では読めません。
そのような行は、テーブルの列だけを持つレコードとして返し、子が指すキーを読めるようにします。
`Rails.env.production?` が true のところでは、`Rowshape::InProduction` を上げて何も書きません。
[docs/decisions/0002-plant-below-the-attribute-types.md](docs/decisions/0002-plant-below-the-attribute-types.md) に、`insert!` が古い行をどう書き換えるかを記録しています。

## インストール

development と test のグループに足してください。

```ruby
gem "rowshape", group: [:development, :test]
```

Ruby 3.3 以上で動き、実行時の依存はありません。
スキャンはアプリ自身の ActiveRecord を使います。
`require "rowshape/hegel"` には、テストのバンドルに `hegeltest` が要ります。

Steep のターゲットに `library "rowshape"` と書くと、本体の RBS を読み込めます。
`rowshape/hegel` を使うときは、さらに `library "hegeltest"` と `signature "path/to/rowshape/sig-hegel"` を加え、`path/to/rowshape` を `bundle info --path rowshape` の出力に置き換えてください。
hegeltest 0.5.8 では、これで `Rowshape::Hegel.rows` の戻り値の型が `Hegel::Generator[Rowshape::Hegel::Row]` になります。
0.1.1 のように `Generator` が型パラメーターを取らない版では、読み込むディレクトリの指定を `signature "path/to/rowshape/sig-hegel/generated", "path/to/rowshape/sig-hegel-legacy"` に替えてください。

スキャンと `Rowshape.plant` は、ActiveRecord 8.1 で SQLite、Postgres 16、MySQL 8.4、MariaDB 12.3 の上でテストしています。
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
  モデルのないテーブルは、スキャンが作るモデルを通して読み(`--table`)、ルール、子の数、親は読みません。
  主キーのないテーブルは読みません。
- 分類は、その中の値については何も言いません。
  ある決まった値でだけ起きるバグには、別の特徴関数が要ります。
  `Rowshape::Features::_Function` がその継ぎ目です。
- 覆うのは特徴のペアすべてで、形全体すべてではありません。
  3 つの特徴がそろって初めて起きるバグには、`members.counts.keys` から引いてください。
- ほかの種類の列は `nil` か `set` だけで、最小の値は 0 です。
  0 がその型の値にならないところでは、テストが正しい型の値を入れてください。
- 子の数は、行が持つ子の数だけを伝え、子が何を持つかは伝えません。
  子は、上の例のように、子のテーブル自身の形から引いてください。
- 親について読むのは状態の列だけです。
  親のほかの列や、親の親は読みません。
- レコーダーが読むのは、テストが終わるときに残っている行です。
  テストが作って消した行や、変えて元に戻した行は記録しません。
- デフォルトスコープが隠す親は `hidden` です。
  ただし、その親に必須の `belongs_to` が出すエラーを、ルールは入れません。
  ほかの行を読むエラーをすべて入れないのと同じです。
  今のテナントのようにリクエストを読むデフォルトスコープは、リクエストのないスキャンのプロセスの中で読みます。
  そのスコープがすべての行を隠すなら、それを通る親はすべて `hidden` になります。
- `--from` と `--to` は、どのテーブルも同じキーで区切ります。
  そのため `--all` の部分の大きさは、テーブルのキーの分かれ方しだいでそろいません。
  `bench/billing/` の請求の代わりのデータベースでは、4 つの部分の最初が `line_items` 以外のすべてのテーブルと `line_items` の 4 分の 1 を読み、710 秒かかりました。
  ほかの部分はそれぞれ 245 秒でした。
  いちばん大きいテーブルはそれだけの範囲に分けてスキャンし、ほかのテーブルはもう 1 つの部分にしてください。

## ライセンス

MIT です。[LICENSE](LICENSE) を見てください。
