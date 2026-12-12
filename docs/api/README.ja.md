# Ruby API

[rowshape](../../README.ja.md)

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
厳しいルールで全会員のルールを読むのは、今は 14.5 秒です([docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md](../../docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md))。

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
[docs/decisions/0002-plant-below-the-attribute-types.md](../../docs/decisions/0002-plant-below-the-attribute-types.md) に、`insert!` が古い行をどう書き換えるかを記録しています。
