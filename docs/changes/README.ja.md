# 差分の判断と制約変更の検証

[rowshape](../../README.ja.md)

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
行が数を持たない理由と、古くなった行で失敗する理由は、[docs/decisions/0020-decided-gaps-stay-decided.md](../../docs/decisions/0020-decided-gaps-stay-decided.md) に書いています。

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
どの分類を比べるか、片側にしかない特徴がなぜ差にならないかは、[docs/decisions/0019-files-of-two-versions-of-the-code.md](../../docs/decisions/0019-files-of-two-versions-of-the-code.md) に書いています。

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
制約を SQL で数え、スキーマをマイグレーションせずに読む理由は、[docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](../../docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md) に書いています。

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

件数をなぜ範囲として比べるのか、宣言をなぜ Markdown の表にしたのかは、[docs/decisions/0024-compare-prints-what-a-change-moves.md](../../docs/decisions/0024-compare-prints-what-a-change-moves.md) に書いています。
行がエラーの組ではなくエラーを数える理由は、[docs/decisions/0027-compare-prints-each-error.md](../../docs/decisions/0027-compare-prints-each-error.md) に書いています。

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
SQL で数えた一意性のバリデーションは 0.08 秒、スコープ付きで 0.10 秒、条件付きで 0.30 秒でした([docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](../../docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md))。
