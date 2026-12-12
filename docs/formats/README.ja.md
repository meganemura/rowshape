# 値の分類とシェイプファイル

[rowshape](../../README.ja.md)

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
  [docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](../../docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md) を見てください。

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
そのため、落ちるプロパティは数千回ではなく数百回の実行で縮みます([docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md](../../docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md))。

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
[docs/decisions/0008-a-rows-parent-is-a-feature.md](../../docs/decisions/0008-a-rows-parent-is-a-feature.md) に、親を特徴にした理由と、親を書き込むメソッドを置かない理由を書いています。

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

[docs/decisions/0001-the-shape-file-is-the-contract.md](../../docs/decisions/0001-the-shape-file-is-the-contract.md) に、このファイルを唯一の契約にした理由、値を分類にするのは列挙された列だけにした理由、覆う単位を形全体ではなくペアにした理由を書いています。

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
文法と、それが見つけた 2 か所(スキャンが書くべきでない文字列を書いていたところ)は、[docs/decisions/0018-the-file-has-a-closed-grammar.md](../../docs/decisions/0018-the-file-has-a-closed-grammar.md) に書いています。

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
特徴がそれを読むものと一緒に外れる理由は、[docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md](../../docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md) に書いています。
