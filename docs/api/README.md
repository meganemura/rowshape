# Ruby API

[rowshape](../../README.md)

## Ruby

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

The scan reads each table in key order, in batches, inside `ActiveRecord::Base.while_preventing_writes`. Run it against a copy, not against the primary: it reads every row, and with `rule` on it runs every validation, including the ones that query, but a uniqueness validator. That one asks the table for each row, and its error, `taken`, is about other rows, which the rule leaves out. It is skipped in the fiber that runs the scan alone, so a console the scan runs in validates as the app does. On the library copy that `bench/verdicts.rb` reads, a uniqueness validator on a column no two members share, with no index, cost 13 to 19 ms a row, about an hour for 200,000 members; the stricter rule of every member now takes 14.5 seconds ([docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md](../../docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md)).

`Rowshape.plant` is the one method of rowshape that writes. It builds the INSERT with Arel below the model's attribute types, so no validation, callback, `normalizes`, or enum runs, and a padded name stays padded, where `insert!` strips it. What the database refuses (a NOT NULL, a check, a foreign key) raises the error ActiveRecord raises for it. A time, as a `Time` or as the ISO 8601 text that `gaps` and `rows` print, is written as ActiveRecord writes the column's type. A row of a shape holds no column of the key, so give a key the database does not make, text or several columns, in the row: `Rowshape.plant(Hold, row.merge("member_id" => member.id, "item_id" => item.id))`. A row whose type names no class of the code, such as an item of type `a`, no find of the model can read, so it is given back as a record of the table's columns alone, with the key a child points at. Where `Rails.env.production?` is true, it raises `Rowshape::InProduction` and writes nothing. [docs/decisions/0002-plant-below-the-attribute-types.md](../../docs/decisions/0002-plant-below-the-attribute-types.md) records what `insert!` does to an old row.

---

[Japanese](README.ja.md)
