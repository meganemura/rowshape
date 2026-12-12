# rowshape

rowshape finds the rows that your production database holds and your tests never make: rows an older version of the code wrote, manual fixes, imports. It gives the tests those rows' shapes, without any real value leaving the database.

It reads each row of a production copy as a **shape**: for each column, the class of its value (`nil`, `<min`, `len 2+ [ascii] pad`, `not listed`), never the value, for each pair of times, their order (`borrowed_at <=> returned_at after`), for each `has_many` and `has_one`, how many children the row has (`loans count 2+`), and for each `belongs_to`, what the row's parent is (`member parent missing`, `member.status =closed`). It keeps the count of each shape in a shape file, and from that file it gives the tests:

- the shapes production has and the tests do not (`rowshape gaps`),
- the smallest row of each of the few shapes that cover every pair of features (`rowshape rows`),
- a hegeltest generator that draws rows inside those shapes (`Rowshape::Hegel.rows`).

The same copy answers a second question before a change of the rules ships: how many of the rows production holds a new validation, NOT NULL, unique index, check, or foreign key turns wrong (`rowshape verdicts` on each side, then `rowshape compare`).

## What it finds

Run the scan in the root of the app, once against a copy of production and once against a database today's code filled (the test database with its fixtures, or one the seeds made). Then compare the two files:

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

A suite that makes its rows in each test and rolls them back leaves none of them in a database to scan: record them while the tests run instead (see "Record what the tests make").

This is a real run on `test/fixtures/library`, an invented library app with members (a name, a plan, a status, fines, preferences, the time a member was discarded) and their loans (a title, renewals, lost, borrowed at, returned at). Its `config/environment.rb` reads the database path from `LIBRARY_DATABASE` in place of `DATABASE_URL`. In its production copy, older code left eleven of the thirteen rows in a shape today's code does not make:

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

- A `feature` line is certain: production holds a class of a column, an order of two times, or a parent that no row of the tests holds. Here, a loan returned before it was borrowed, a loan whose member is gone, and a member whose name is empty.
- The features that the same rows hold and that read a column in common are one line. `echoes=2` says that two more features name the same rows and the same column: here, the returned time's orders with the times the row was created and updated, behind `borrowed_at <=> returned_at after`, and `member.plan n/a` and `member.status n/a`, which say again of the member's columns that the member is gone. The `rule` feature is an echo of the class it judges: `name empty` stands for `rule name:blank`, what today's validations reject in that row. The line names a feature that reads no order where one does, and a class before the rule, so it names the class itself. Features of two columns that one row happens to hold stay two lines, because they are two things to decide.
- A `candidate pair` line names two features that both files hold, but only production holds together. Here, a lost loan that was also returned, and a loan still out to a closed member, which today's code never leaves: it closes a member only when no loan of theirs is out. A pair is a candidate, not a certainty: a column the tests fill at random on each run (a code, a token) makes pairs come and go.
- The pairs that the same rows hold are one line. `echoes=3` says that three more pairs name the same rows: here, the orders of the returned time with the other times of the lost loan. The line names the pair that reads the fewest orders, because an order with a `nil` time only repeats the `nil`. `gaps --all` prints each feature and each pair on a line of its own.
- A `row` line is the smallest row of one shape. The shapes are chosen greedily, a shape that alone holds a feature or a pair first, so that a few rows show every gap. Features and pairs that the same shapes hold count once, so the orders that repeat a `nil` time add no row. Its times keep every order of the shape. `rule=` is what today's validations say about the row: `ok`, or each `attribute:error` they report. `children=` is the class of each child count of the shape: a test makes that many children beside the row. `parents=` is the parent the row needs through each `belongs_to`, the least value of each of the parent's state columns, or why the row has none (`"missing"`): a test plants the parent first.

`gaps` prints nothing and exits 0 when the tests hold every feature and pair. It exits 1 when there is a gap, so a CI job can run it. It refuses two files whose scans read other features, `scan differs: rule true in prod.json, false in test.json` for a scan of the tests with `--no-rule`, because a feature one side never read would be a gap by the switch alone. Scan both sides with the same switches.

### One table at a time

On an app of many tables, the first reading of `gaps` is hundreds of lines. `--summary` prints one line per table instead, the table whose gaps the most rows hold first:

```
$ rowshape gaps prod.json test.json --summary
members rows=6 features=6 pairs=1
loans rows=5 features=3 pairs=2
```

- `rows=` is the rows of production that hold any feature or pair of the table's gaps, a lower bound as each count of a file is. Where the file hides its counts, there is no `rows=`, and the most lines come first.
- `features=` and `pairs=` count the lines `gaps` prints for the table, and with `--all` each feature and each pair.
- A table either file could not read comes first, as `visits unread=Rowshape::Error`. A table with a difference of the declarations (see "Files of two versions of the code") adds `differences=`, and a sampled table `sample=1/N`. With `--decided`, each table adds `decided=`, and `stale=` where it has a stale line (see "Decided gaps").

Then name the tables to read, one or a few at a time. `gaps PROD_FILE TEST_FILE TABLE...` prints the lines of those tables alone, the row lines chosen for them, and exits as `gaps` does on them alone:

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

A table with no line is no line of the summary either. A name that is no table of production's file is refused, `no table visits in prod.json`, because a typo would read as a table with no gap. [docs/decisions/0028-gaps-reads-one-table-at-a-time.md](docs/decisions/0028-gaps-reads-one-table-at-a-time.md) records how the feature lines were grouped on a large app, and what was refused.

## Use the shapes in a test

The shape file holds no value from the database, except the values of a column whose values the code lists (an enum or an inclusion validator), and the keys of a JSON column you name with `--keys`. Run `rowshape audit` on the file and read what it lists before you commit it (see "What a file may hold"), then load it in the tests.

`Rowshape::Hegel.rows` is a hegeltest generator of rows, each inside one of the covering shapes. Say the app shows each member's initial with `def initial = name[0].upcase`:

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

With the shapes of `test.json`, the test passes. With the shapes of `prod.json`, it fails on the member whose name an older version let be empty. hegeltest prints each drawn value with `inspect`, and Ruby 3.3 printed the reports here: Ruby 3.4 and later print a Hash as `{"name" => ""}`.

```
Falsified after 34 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "status"=>"active", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC, "deleted_at"=>nil} children={"loans"=>1}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXicrcmhEQAACAJAILqB+y8qQYpZAvccDafoEhcIGOgc+N4DQBAA2A=="
...
NoMethodError: undefined method `upcase' for nil
    app/models/member.rb:2:in `initial'
```

`Model.instantiate` builds the record the way a read from the database does, so neither `normalizes` nor a validation changes the row. The generator puts the shapes today's rules accept before the ones they reject, and in each group the shapes more rows have first. A failure shrinks to the simplest shape that still fails, and to the smallest values in it. The rejected shapes take at least half the positions the generator draws a shape from, because the tests cannot make them any other way.

A drawn row is a Hash with one more reader: `row.children` says how many children to make through each association the table counts, such as `{"loans" => 3}`, drawn inside the row's class (`2+` draws 2 to 5). A child count is no column, so the row leaves it out, and the test makes the children.

`Rowshape.plant(Model, row)` writes a row into the test database exactly as given, with no validation, no callback, and no `normalizes`, and gives the record read back. Say the app counts the days a returned loan was out with `def days_out = returned_at && (returned_at - borrowed_at) / 86_400`, and a member's total with `def days_borrowed = loans.filter_map(&:days_out).sum`. This test plants a member of each shape with as many loans as the row says:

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

With the shapes of `test.json`, the test passes. With the shapes of `prod.json`, it fails on the loan an older version recorded as returned a day before it was borrowed:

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

The failure shrank to one loan, so the member is the first shape that has exactly one, here the member whose name an older version let be empty. The loan is the simplest shape that still fails. Its `parents=` says that its member in production was closed; this test puts each loan under the member it drew, because the member is the row it asks about. The report names each drawn value after the local variable it goes into, here `row` and `loan`, so draw a value into a variable of its own: hegeltest names one drawn inside an expression `draw`. The rollback keeps each test case's rows out of the next one. A census works out its cover once and keeps it, so `Rowshape::Hegel.rows` costs little inside `Hegel.test` too, as in the first example.

A drawn row has `row.parents` too: through each `belongs_to` its table reads, the parent to plant first, as `{"member" => {"plan" => "basic", "status" => "closed"}}`, each state column of the parent drawn inside its class, or why the row has none: `"missing"`, `"n/a"`, or `"unknown type"`. A parent whose row is there and that the code's read of the association does not find is a `Rowshape::Parent::Hidden`, whose `state` holds its state columns. A parent is no column, so the row leaves it out. Say the app shows each loan with its borrower's name, `def borrower = member.name`. This test plants each loan's member first, a drawn member with the loan's member state put in, or, for a missing member, plants the loan with a key no row has:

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

With the shapes of `test.json`, the test passes. With the shapes of `prod.json`, it fails on the loan whose member an older version deleted:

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

`"n/a"` is a foreign key that is `nil`: merge `nil`. rowshape has no method that plants a parent: `Rowshape.plant` writes the one row it is given, so a test shows every row it writes. Where the test database has the foreign key, the plant of the loan with no member raises `ActiveRecord::InvalidForeignKey`. That refusal is the finding: production holds a row that the schema refuses, so the key came after the row or production does not check it, and the row is a data fix ([skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) shows the run).

The same rows without hegeltest come from `rowshape rows`, one JSON line per covering shape:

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

A reference column holds 1 in every row. Point it at a row the test made. For a table that counts children, each line also has `"children"`, the class of each count, and for a table that reads parents, `"parents"`, each as `gaps` prints it.

## How a value becomes a class

The kind of a column comes from its type and its declarations in the model. Each kind owns both directions: the class of a stored value, and the values of a class. So the smallest row of a shape, and every row the generator draws, has that shape again.

| Kind | Columns | Classes | Smallest value |
| --- | --- | --- | --- |
| reference | a `belongs_to` foreign key, or a name that ends in `_id` | `nil`, `set` | `1` |
| time | datetime, date, time, timestamp | `nil`, `set`, `not time` | 2000-01-01 00:00:00 UTC, or `x` |
| boolean | boolean | `true`, `false`, `nil` | the value |
| integer with bounds | a numericality validator with literal numbers | `<min`, `min`, `in`, `max`, `>max`, `nil`, `not integer` | the value nearest 0 |
| integer | no bounds | `neg`, `0`, `1`, `2+`, `nil`, `not integer` | the value nearest 0 |
| string | string, text | `empty`, `len 1 [kinds]`, `len 2+ [kinds]`, `len >MAX [kinds]`, each with ` pad` when whitespace pads the value, `nil`, `not utf-8` | the shortest string of the class |
| listed string | an enum, or an inclusion validator with a list | `=value`, `not listed`, `nil` | the value, or a word not in the list |
| listed integer | an integer enum, or an inclusion validator with a list | `=value`, `not listed`, `nil`, `not integer` | the value, or the least integer from 0 not in the list |
| JSON | json, jsonb | `null`, `bool`, `number`, `string`, `array 0`, `array 1`, `array 2+`, `object 0`, `object 1`, `object 2+`, `nil`, `not json` | `null`, `false`, `0`, `""`, `[]`, `[null]`, `{"a":null}`, and so on, or `x` |
| other | float, decimal, binary, and the rest | `nil`, `set` | `0` |

- The kinds of character in a string are `space`, `digit`, `ascii`, `ja` (hiragana, katakana, kanji), and `other`, read from the value with its padding stripped. `MAX` is the length validator's `maximum` or `is`.
- A time is `not time` when the stored value reads as no time, such as a word, an empty string, or MySQL's zero date. SQLite stores any value in a datetime column, and an import can leave one.
- A JSON class says the type and, for an array or an object, the size band. It holds no value, and no key unless you name the column, as below: keys are names in one app and people's data in another, such as a map keyed by email. `null` is JSON null, and `nil` is no value in the column. `not json` is stored text that does not parse.
- In a row, a JSON value is what `JSON.parse` gives (a Hash, an Array, a number, or a boolean), except a JSON string and JSON null, which stay JSON text (`"\"\""` and `"null"`): a bare Ruby string in a row is JSON text, and `nil` is no value. `Model.instantiate(row)` reads every class, and `Rowshape.plant(Model, row)` writes every class.
- A listed class holds the value the database holds, which a row is built with: `enum :state, {open: 0, closed: 1}` gives `=0` and `=1`.
- A boolean is read the way ActiveModel reads it: `0`, `"0"`, `"f"`, `"false"`, and `"off"` are false.
- A bound given as a method or a lambda is not a bound: it is not a fact of the code until it runs.
- Every column of the primary key is left out.
- The `rule` feature is `ok`, or the sorted `attribute:error` that today's validations report on the row's own columns. `taken` and errors on associations are left out, because they depend on other rows. A uniqueness validator does not run at all while the scan reads the rule, so it sends no query; `rowshape verdicts` counts the rows it would find taken with one query instead (see "Before you tighten a rule"). A validation that raises gives `raised ErrorClass`, or the name of the first named class it descends from when its class has none. An error whose type is no symbol, such as one a validator adds as `errors.add(:name, "#{name} is reserved")`, gives `attribute:invalid`, because that type is a message that can hold the value, and so does a symbol that is no identifier, such as `:"#{name} is reserved"`.
- The inheritance column of a table of several classes (`type`, or the model's `inheritance_column`) is a listed string. The list is the names of the model and of each subclass the code defines, so a row of a class the code no longer has is `not listed`. Each row is read as its own class, so the rule runs that class's validations, and the rule of a row that names no class of the code is `raised ActiveRecord::SubclassNotFound`, what a find of it raises. Scan the base class: a subclass reads its own rows only.
- An attribute the model `encrypts` is of the kind other, `nil` or `set`, because the length and characters of ciphertext say nothing of the value. Its class needs no key. The rule reads the value, so where the app's keys are missing, the rule of each row that holds one is `raised ActiveRecord::Encryption::Errors::Configuration`.
- A `serialize`d or `store` column is classed by its type, as the database holds it: a text column by the length and characters of the YAML or JSON its coder wrote, not by the value the model reads back.
- A row built from a shape holds `0` in an encrypted column and text such as `aa` in a serialized one, which the model cannot read back. A test that reads such an attribute sets it through the model. See [docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md).

### The keys of a JSON column

A JSON class holds no key unless you tell the scan that a column's keys are names the code writes: `--keys members.preferences`, or `Rowshape.scan(models, keys: ["members.preferences"])`. An object's class is then its top-level keys, sorted, each with its value's type, and an object of more than 12 keys is `object 13+ keys`, because that many keys make a map more often than a record. A key that does not read as a name is written as a JSON string. The smallest object of the class gives each key the smallest value of its type. The column says `"keys":true` in the file, so a reader knows why keys are there. A name that is no JSON column of the models is refused before any row is read.

Name only a column whose keys the code writes. In a column keyed by people's data, such as a map keyed by email, the keys are the data.

```
$ rowshape rows test.json members   # scanned with --keys members.preferences
{"count":1,"shape":{"name":"len 1 [ascii]","plan":"=basic","status":"=active","fines_cents":"in","preferences":"object {newsletter:bool}","created_at":"set","updated_at":"set","deleted_at":"nil","created_at <=> deleted_at":"n/a","updated_at <=> deleted_at":"n/a","loans count":"1","rule":"ok"},"row":{"name":"a","plan":"basic","status":"active","fines_cents":1,"preferences":{"newsletter":false},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null},"children":{"loans":"1"}}
```

### The order of two times

For each pair of time columns, in column order, a shape holds a feature `a <=> b` with the class `before`, `same`, or `after`, or `n/a` when either time is `nil` or `not time`. `created_at` with `updated_at` is the one pair left out: Rails sets both on create and only `updated_at` after, so their order says only whether a row was saved again. Each of the two is paired with every other time.

A row of a shape gets all its times at once. The orders put the times in ranks, `same` holding two times on one rank, and each rank is a day and a second after the one before it, from 2000-01-01 00:00:00 UTC. A date column keeps the day and a time-of-day column keeps the time, so either keeps the order once the row is written. A shape whose orders no row can have, such as a cycle of `before`, raises `Rowshape::Unsatisfiable` rather than build a row of another shape. A shape read from real rows never does.

The generator draws other values of the same class: an integer anywhere in its band (an open end stops at the 4-byte range), a string of the band's length and character kinds, a time from 2000 on, and the times of a row a day to a year apart in the order of their ranks. Half of its integer choices take the least one, because an old row's value tends to sit at the edge of its band. Every row of one shape makes the same draws, whatever values it draws, so a failing property shrinks in hundreds of runs, not thousands ([docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md](docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md)).

### How many children a row has

For each `has_many` and `has_one` of the model, a shape holds a feature `<association> count` with the class `0`, `1`, or `2+`: the rows of the child table whose foreign key names the row. A `has_one` with two children is `2+`, a shape that old data can have. The scan counts the children of each batch of rows with one grouped query per association, never one per row. It reads the child table as it reads any table, without the default scope, and keeps the association's own scope but its order.

Three kinds of association are not counted, because one grouped query cannot count them: `through:`, whose children are rows of a third table; `as:`, whose children name the parent's type as well; and a scope that takes the owner, such as `->(member) { ... }`. `children: false` and `--no-children` count no children and run none of those queries.

A count is not a column, so a row built from a shape leaves it out. The file names the associations it counted as the table's `children`, and `gaps` and `rows` print the class of each count beside the row. The smallest count of `2+` is 2, and the generator draws 2 to 5.

### What a row's parent is

For each `belongs_to` of the model, a shape holds a feature `<association> parent`: `n/a` when the foreign key is `nil`, `present` when it names a row the code reads through the association, `hidden` when it names a row that the parent model's default scope or the association's own scope leaves out, so the code reads `nil` where the copy holds a row, and `missing` when it names no row at all. For a polymorphic `belongs_to`, a type that names no model of the app is `unknown type`. The type is the row's text, so the class never holds it.

Each state column of the parent adds a feature `<association>.<column>` with the class the parent's own scan gives that column, such as `member.status =closed`, or `n/a` when the row has no parent. The state columns are the parent's columns whose values the code lists, and its booleans. Name any other column with `--parents TABLE.ASSOCIATION.COLUMN`, or `parent_columns:` in Ruby, such as the time a soft delete sets: `--parents loans.member.deleted_at`. A name that is no column of a parent is refused before any row is read. A polymorphic parent has no state columns, because its parents are rows of more than one table.

With `--parents loans.member.deleted_at` on both scans of the library app, the candidate pair of the closed member becomes the one of the discarded member, and the closed member's pair is among its echoes:

```
loans candidate pair member.deleted_at set + returned_at nil rows=1 echoes=15
```

The scan finds the parents of each batch of rows with one query per association, never one per row: for a polymorphic association, one per type the batch names. It reads the parent table as it reads any table, with no scope, so it finds every row the key names. Where the parent model has a default scope, or the association a scope of its own, one more query per association and batch asks which of those rows the association's read finds, under the default scope and then the association's scope, without their order; a row it does not find is `hidden`, such as a parent a soft delete hides. A parent with neither scope costs no second query. A scope that takes the owner and a foreign key of more than one column are not followed. `parents: false` and `--no-parents` read no parent and run none of those queries.

A parent is found by the column its `belongs_to` names, of whatever type, so a hold finds its card by the card's number, a key of text. A parent in a table of several classes is found whatever its class, and its type column is one of its state columns, as any column whose values the code lists is: a hold on an item of a class the code no longer has is `item.type not listed`. An encrypted column of the parent is never a state column, even where the code lists its values, because the scan reads it only as there or not; named with `--parents`, it is `nil` or `set`. On the catalog of the library app, the holds of the copy show four features that the holds of the tests lack:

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

A parent is not a column, so a row built from a shape leaves it out. The file names each association as the table's `parents`, and `gaps`, `rows`, and `row.parents` give the parent beside the row. [docs/decisions/0008-a-rows-parent-is-a-feature.md](docs/decisions/0008-a-rows-parent-is-a-feature.md) records why a parent is a feature, and why no method plants it.

## The shape file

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

- **A count under 5 is written as 1.** A rare shape can point at one person, and a count from 1 to 4 adds nothing to "rare". A sum of counts from the file is a lower bound. `scan --counts hidden` writes every count as 1, so the file says which shapes the copy holds and not how many rows hold each.
- `scan` names the switches the scan ran with: whether its shapes hold the class of each column, whether it ran the rule, counted children, and read parents, and whether its counts are `banded` or `hidden`. They are the person's choices, not the code's, so the file says them once, and `merge` and `gaps` refuse two files whose switches differ.
- The columns are the code's declarations, not the data. The only values from the database are the `listed` values and the `=value` classes, which the code already holds, and the keys of a JSON column whose `keys` is true, which you named.
- `children` names the associations whose counts the shapes hold.
- `parents` names each `belongs_to` whose parent the shapes hold: its foreign key, its type column when it is polymorphic, and the parent's state columns as the parent's own table declares them. Members have none; the library's loans have one:

```json
"parents": [
  {"name":"member","foreign_key":"member_id","foreign_type":null,"columns":[{"name":"plan","kind":"string","min":null,"max":null,"max_length":null,"listed":["basic","plus"],"keys":false},{"name":"status","kind":"string","min":null,"max":null,"max_length":null,"listed":["active","closed"],"keys":false}]}
]
```

- `constraints` names the rules a row can break that its shape does not hold, each with the number of rows that break it. A scan counts none, so its file holds an empty list.
- Tables and shapes are sorted, one column, parent, or shape per line, so the diff of two scans reads line by line.
- `version` changes with the layout or the meaning of a class. Every command that reads a file refuses one of another version with its path, `old.json: not a rowshape file: version 7, expected 8`, and a file that is not there with `no file nothing.json`. Scan again.

[docs/decisions/0001-the-shape-file-is-the-contract.md](docs/decisions/0001-the-shape-file-is-the-contract.md) records why the file is the one contract, why a value is a class only for a listed column, and why the cover holds pairs and not whole shapes.

### What a file may hold

Every string of a shape file is one of three things: a word of rowshape's own, such as a kind or a class (`nil`, `set`, `len 2+ [ascii]`, `before`, `2+`, `missing`); a name the code declares (a table, a column, an association, an exception class, a validation error's type); or one of the two declared exceptions, a value the code lists for a column and a key of a JSON column named with `--keys`. Every command refuses a file that holds anything else, with the table, the feature, and the text, so a file edited by hand, or one written by a scan with a bug, is not read:

```
$ rowshape audit edited.json
edited.json: members plan has no class "Mei Tanaka"
```

It also refuses a field the layout does not have, and a count a file would not write: 2 to 4 in a file of banded counts, and any but 1 in one that hides them.

`rowshape audit FILE` lists every string of the second and third kinds, grouped and counted: tables, columns, associations, error types, and exceptions, then the values each column lists, then the keys of each JSON column. It reads the file alone, with no app and no database. It exits 0 when the file holds to the grammar, and 1 with the refusal when it does not:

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

Read it before the file leaves the machine that holds the copy. The grammar cannot tell whether a name the code declares is data: a list the code builds from the database at boot, such as `inclusion: {in: Plan.pluck(:name)}`, is a list of values from a table, and only the owner of the data can say whether the keys of a JSON column are names or people's data. A string with a space, a comma, or a line break is printed as JSON, so it shows. [docs/decisions/0018-the-file-has-a-closed-grammar.md](docs/decisions/0018-the-file-has-a-closed-grammar.md) records the grammar and the two places it showed a scan writing text it should not.

### Leave a table or a column out

A class says less than a value, but it still says something: the length of a name, or the scripts a column of free text is written in. `--except NAME` keeps a table, a column, or a feature out of the file. It takes a table, `members`; a column, `members.name`; an association, `members.loans` for a child count or `loans.member` for a parent; or a parent's state column, `loans.member.plan`. What it names is in no shape, and its name is not in the file. A feature that reads it goes with it: a time's orders with the other times, a parent whose foreign key, type column, or table is left out, a child count whose child table or foreign key is left out, and the rule's errors on the column. The validations still run, but a row whose only error is on a column left out is `ok`.

```
$ rowshape scan Member Loan --except members.name --except loans.member.plan --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

A name that names nothing is refused before any row is read, because a misspelt name would leave the column in: `no table, column, or association members.nmae to leave out of members, loans`. A table left out is not read at all, so with `--all` it can also be a table the copy lacks or cannot read:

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

The file does not say what was left out, because that would put the names in it. Parts that left out other names do not merge, and a place kept by such a scan is refused, by the columns that differ. A row built from the file has no value for a column left out: give it one in the test when the column is `NOT NULL` with no default, or `Rowshape.plant` stops at the database's `NotNullViolation`. [docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md](docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md) records why each feature that reads a name goes with it.

## Record what the tests make

Most suites make their rows in each test, through factories or the app's own commands, and roll them back when the test ends. A scan of the test database after the suite finds the seeds and fixtures alone, and `gaps` then names as missing every shape the tests make. `require "rowshape/recorder"` records the shapes of the rows each test makes, before they roll back. Add these lines to `test/test_helper.rb`, after the app's own:

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

class ActiveSupport::TestCase
  teardown { ROWSHAPE.record }
  parallelize_teardown { |_| ROWSHAPE.write }
end
Minitest.after_run { ROWSHAPE.write }
```

- `watch` notes the table each INSERT, REPLACE, and UPDATE names, so a row made by `insert_all` or by SQL a test runs by hand counts as one made through a model. It reads a statement for its table alone.
- `record`, as each test ends and before its transaction rolls back, reads each table written since the last record whole, with the scan's own code, and each table whose features read one of them: a loan added changes its member's `loans count`. The first record reads every table, so the seeds and fixtures are in the file too.
- `write` writes the file when the suite ends. In a parallel worker it writes the worker's part beside the file, and in the suite's own process it adds the parts to what it recorded, writes the file, and deletes the parts. So the same call goes in `parallelize_teardown`, which each worker runs, and in `Minitest.after_run`, which the suite's process runs.
- `like:` takes the switches, the `--keys` columns, and the parent columns from production's file, so the two files hold the same features and `gaps` does not refuse them. It records a model of each of the file's tables: where several models read one table, such as an admin's model of members beside `Member`, the one named after the table. The file names tables, not models, so pass `models:` when the scan named another. The file does not say what a scan left out either, so give `except:` as the scan was given `--except`. Without `like:`, the recorder takes the scan's own options: `models:`, `rule:`, `keys:`, `children:`, `parents:`, `parent_columns:`, `except:`, and `counts:`.

The library app's suite, `test/fixtures/library/suite/`, makes members and loans through the models, two loans with `insert_all`, closes a member with SQL, and plants the member with an empty name from the first example with `Rowshape.plant`. Its `test_helper.rb` is the app's own lines and the lines above. Against the first example's `prod.json`, after the suite:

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

- `members feature name empty`, and the rule `name:blank` it stands for, are gone: a test planted that member, and the recorder read it before it rolled back.
- `loans count 1 + name empty` is new: production's member with an empty name has a loan and preferences of two keys, and the test planted the member alone. Its echoes are the same member's rule and preferences. The row line of the first example says `children={"loans":"1"}`: plant the loan too.
- `deleted_at set + loans count 2+` has one echo fewer: a test made a member with two loans out and no preferences, which the seeds do not.

A row is counted again by each test that reads its table, and the seeds and fixtures by every test that writes theirs, so the counts of a recorded file are not counts of rows. A shape is there, or it is not, and that is all `gaps` asks of the tests' side. For the same reason, run `absent`, which weighs each pair by the rows that hold its features, on a file scanned from a database, not on a recorded one.

On the library app's suite of 300 small tests, each of which makes a member and a loan, the recorder cost 2.3 to 2.7 ms a test, over three runs of `bench/recorder.rb`, each the median of 5 runs, on SQLite on a shared 4-CPU machine:

```
$ bundle exec ruby bench/recorder.rb
300 tests, 1 worker(s), median of 5 runs, on ruby 3.3.6 and sqlite
without  wall 1.14s  tests 0.51s
with     wall 1.85s  tests 1.28s
cost     0.77s of tests, 2.7 ms a test
```

With two workers it cost 1.0 to 1.3 ms a test. A test pays for the rows of each table it writes, read whole, so a suite whose seeds fill a large table pays more at each test that writes it.

A suite run in processes that no one process forked gives each process an `out:` of its own and merges the files: `rowshape merge tmp/test-1.json tmp/test-2.json --out tmp/test.json`. With RSpec, the same three calls go in `spec/rails_helper.rb`, after the app's own lines:

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

RSpec.configure do |config|
  config.after { ROWSHAPE.record }
  config.after(:suite) { ROWSHAPE.write }
end
```

These RSpec lines were not run: rowshape's development bundle has no RSpec. Before you trust a file they write, check that it holds a shape that only one example makes. [docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md](docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md) records why the recorder reads tables rather than statements, and why its counts are not row counts.

## Decided gaps

Most lines of `gaps` are decided once and stay: a row reported as a data fix stays until the fix runs, and a pair of chance stays chance. `--decided FILE` reads those decisions from a text file, one gap per line as `gaps` prints it without `rows=` and `echoes=`, then ` # ` and the reason, which is required. Blank lines and lines that start with `#` are comments. The library app's, `decided.txt`:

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

- The decided lines are left out, and the row lines are chosen again for what is left: 7 of the first example's 11, because no other line needed the rows of the data fixes. The last line counts the lines the file decided.
- A line stands for the features or pairs that echo it, so they go with it: `member parent missing` decides `member.plan n/a` and `member.status n/a` too. A line that names an echo, as `gaps --all` prints it, decides the line it echoes, so a file written when each feature was a line of its own decides the same gaps. With `--all` each feature and each pair is a line of its own, and is decided on its own.
- A difference line of two versions of the code (see below) is decided as a gap is. An error line and a sample line cannot be decided, because the gaps they stand for are not known.
- `gaps --decided` exits 0 when nothing is left but the count, so a build can run it.

A line that decides no gap is stale: the tests now make the row, or the data no longer holds it. `gaps` prints it as written, after `stale`, and exits 1, so the file shrinks. After a test planted the member with an empty name, and the recorder recorded the suite again:

```
$ rowshape gaps tmp/prod.json tmp/test.json --decided decided.txt | tail -2
stale members feature name empty # today's code must handle it: test/models/member_test.rb plants it
3 decided
```

A line with no reason is refused with its number, `decided.txt:4: no reason: write the gap, then " # " and why it is decided`, and so are a gap decided twice and a line pasted with its counts, which move with every scan. A line of a table either file could not read is neither decided nor stale. The usual reasons are the agent skill's three verdicts: today's code must handle the row (name the test that plants it), the row should not exist (name where it was reported), and chance (name the column).

The file names features by their classes, so it holds no value the shape file may not hold: listed values and JSON keys, and nothing else from the database. Keep it where the shape file may live: in the app's repository when the owner of the data lets the shape file be committed, and beside the shape file when not. [docs/decisions/0020-decided-gaps-stay-decided.md](docs/decisions/0020-decided-gaps-stay-decided.md) records why a line has no counts and why a stale line fails.

### A table or a column at once

A team that does not test a table, or a column, now can decide it whole: `TABLE *` decides every gap line of the table, and `TABLE.COLUMN *` every line whose own features read the column. A feature reads its column, an order its two times, a parent's features the key that finds the parent, and the rule the attributes its errors name. A child count reads none. A file of the library app, `wild.txt`:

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

- A wildcard is the blunt tool. It decides the lines it reaches now and every line of that table or column the next scan finds, which no one has read. Decide a line at a time where you can, and keep a wildcard for what the team chose not to test, with the reason.
- The count is of the lines decided, so `loans *` counts 5.
- The pair of the discarded member stays: one of its echoes reads the name, and the pair it prints reads none. A column's wildcard decides what the line names, not what its echoes name.
- A wildcard decides no difference of the declarations, because a difference is the code, not the data. `members.nickname *` reaches no line here, so it is stale, as a line is.
- A wildcard needs a reason, as a line does.

## Files of two versions of the code

Production is scanned when someone can reach the copy, with the code deployed then, and the tests are scanned with the code of today's branch. The two files then declare a table as two versions of the code do, and a class means what its own side's declarations say: `max` of a column whose bound moved from 5000 to 9000, `not listed` of a column whose list gained a value. `gaps` names each difference of the declarations first, one line each, and compares the rest only where both sides mean the same values by a class.

`test/fixtures/library/next.rb` is the library app one month on: `plan` lists `gold`, fines may reach 9000, and a member has a nickname. Production scanned with last month's code, as in the first example, and the tests scanned with the code one month on:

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

The `...` stands for the `loans` lines, which are the first example's, because loans did not change.

- A difference line names the table and the side that has it: a column, `children`, or `parent` only one side has; an attribute that moves what a class means (`kind`, `min`, `max`, `max_length`, `keys`, and a parent's `foreign_key` and `foreign_type`); a value only one side's list holds, for a table's columns and a parent's state columns alike; and `rule only in PROD` where one side ran the rule and the other did not.
- The first example's `fines_cents >max`, `plan not listed`, and the rule errors on those two columns are not here: under 5000, `>max` cannot tell 6000 from 12000, and `not listed` was a plan of `gold`, which the tests' code lists. A number's bands are compared only where its bounds are the same, a string's lengths where its limit is, `not listed` where both lists hold the same values, and `=value` wherever the other list holds the value. `nil`, and where the kind is the same `not integer`, `empty`, and `not utf-8`, mean the same on both sides. A rule error on a column declared otherwise is not compared, and neither is `rule ok` where a column both sides have is declared otherwise, because `ok` is the verdict of every validation.
- A feature only one side can hold is no gap: no `nickname` line, though every row of production lacks one.
- The row lines are production's own shapes, as its code declared them. The row with `"fines_cents":5001`, the least value of `>max` under last month's bound, is still shown, for `deleted_at set + loans count 2+`.

A difference makes `gaps` exit 1, as a gap does. Files of another version of rowshape are still refused, and so are files whose switches differ: those hold other features by the person's choice, not the code's.

### Drift between two scans of production

Two scans of production, the newer first, are a report of what the month brought. On a copy one month on, where the code also made a gold member with a nickname and a loan:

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

The difference lines say what the code declares now that it did not. The gaps are the new member and its loan. The gold member older code left, now `=gold` and `ok`, and the member whose fines of 9000 are now `max` and `ok`, are no gaps, because only the code changed for them. [docs/decisions/0019-files-of-two-versions-of-the-code.md](docs/decisions/0019-files-of-two-versions-of-the-code.md) records which classes are compared and why a feature only one side has is no gap.

## Before you tighten a rule

The same copy answers a second question. A change adds a validation, a NOT NULL, a unique index, a check, or a foreign key: how many of the rows production holds does it turn wrong? `rowshape verdicts` reads the copy with the code of one side of the change, and `rowshape compare` prints what the change moves:

```
git switch main && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out base.json
git switch stricter-members && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out head.json
bundle exec rowshape compare base.json head.json
```

Each side runs in a process of its own with its own code, so neither needs the other's, and both read the same copy. A side's schema is the one its test database holds, which `db:test:prepare` loads from that side's `db/schema.rb`.

`test/fixtures/library/stricter.rb` is a change of the library app's rules. A member must have preferences, owes at most 200 in fines, and has a name no other member has in any case. A loan whose renewals an older version left below zero reads as renewed none before it is checked. A member holds one item at a time. Its schema adds a NOT NULL on a member's preferences, a unique index on a member's name and on a hold's member, a check that renewals are 0 to 3, and a foreign key from a loan to its member. The copy is the first example's, with the catalog's holds, and `config/environment.rb` reads the test database's path from `LIBRARY_SCHEMA`. The first command runs with today's rules, the second with the stricter ones:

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

- A line `<table> error <error>` counts the rows of the table whose verdict holds that error, before and after. A verdict is the `rule` feature of a scan: `ok`, or each `attribute:error` the side's validations report, and an error is one of them, or `raised Class`. A row that gains an error keeps the ones it had, so a change that adds a rule is one line, its new error's, whatever else the rows break. A row wrong in the same way on both sides is no line, such as the member with an empty name: it is not the change's doing.
- An error's count adds up the verdicts that hold it, as the file writes them. Two members have no preferences after the change, one of them over the new limit of fines and the other over it with a plan no longer listed: two verdicts of 1 to 4 rows each, so 2 to 8 rows. The file writes no count of an error, because beside the verdicts that hold it, that count would give back a verdict's count under 5 by a subtraction. So `members error fines_cents:less_than_or_equal_to` is no line: one member owed more than 5000 before, two owe more than 200 now, and 1 to 4 and 2 to 8 can be the same count.
- `--combinations` prints the verdicts too, `<table> rule <verdict>`, each the rows with exactly that set of errors. A row whose verdict changes leaves one line and joins another, so one rule can move several lines:

```
$ rowshape compare base.json head.json --combinations | grep rule
loans rule renewals:greater_than_or_equal_to: 1-4 -> 0
members rule fines_cents:less_than_or_equal_to: 1-4 -> 0
members rule fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank: 0 -> 1-4
members rule fines_cents:less_than_or_equal_to,preferences:blank: 0 -> 1-4
members rule plan:inclusion: 1-4 -> 0
```

- A verdict is what the side's code says of the row as the code reads it: `valid?`, with its `before_validation` callbacks. A callback that rewrites the row is followed, and nothing is written, because the scan refuses writes. The stricter `Loan` reads a loan whose renewals are below zero as renewed none, so the loan of -1 renewals is `ok` after the change, and the line of `renewals:greater_than_or_equal_to` goes to 0. The copy still holds -1, and the check the schema adds counts that loan: `loans check renewals_in_range: 0 -> 1-4`. A verdict says whether the code takes the row the next time it saves it. A constraint says whether the database takes the row as it is stored, as a migration that adds the constraint would find it.
- Each other line is a constraint: a rule a stored row breaks that `valid?` does not run, counted with one SQL query on the copy after the table's rows. A constraint is each uniqueness validator of the code (`members uniqueness name`, with ` scope a,b` for its scope and ` of Class` for one a subclass declares), and each NOT NULL (`members.preferences not null`), unique index (`holds unique member_id`, or `holds unique index NAME` for one with a condition or on an expression), check (`loans check renewals_in_range`), and foreign key (`loans foreign key member_id`) that the side's schema declares and the copy lacks. A check is named by its name, never by its expression, which can hold literals. Two constraints of one name, such as two uniqueness validators of one column with other conditions, are numbered: `members uniqueness name 2`.
- The side's schema is the database of the app's test environment, read through the connection's own `columns`, `indexes`, `check_constraints`, and `foreign_keys`. No migration runs, so every constraint is counted, not only the first a migration would stop at. A unique index the copy covers with a unique index on some of its columns is no constraint, and neither is a check of the same expression under another name. A check or a foreign key the copy holds but has not validated is one, because its rows were never checked. `--schema-from NAME` reads another environment of the app's database configuration, `--schema-from URL` a database by its URL, and `--no-schema` none, for the uniqueness validators alone. The schema's database must use the copy's adapter, because two adapters write a schema unlike.
- A uniqueness validator sends no query while the scan reads the rule (see "How a value becomes a class"). Its constraint counts the rows its own query would find taken, compared as the validator compares them: the adapter's comparison for `case_sensitive`, each `scope` column with `nil` equal to `nil`, and `conditions` that take no record. What plain SQL cannot follow is not counted and says why: `not counted (type)` above, because the stricter `Member` normalizes the name before the validator compares it. The reasons are `if`, `unless`, `conditions` that take the record, `allow_blank`, `association` for an attribute named by its association, `type` for an attribute whose type `normalizes`, an enum, or `encrypts` decorates, `no column` and `no table` for what the copy lacks, `expression` and `lengths` for a unique index on an expression or on a prefix of its columns, and `raised CLASS` for a query the copy refused. A constraint compares the values stored, not the ones a `before_validation` would write.
- `compare` prints each target whose two values cannot be one count, `<target>: <before> -> <after>`, in order of target, and exits 1 when it prints one. A value is what the files write: `0`, a count of 5 or more, `1-4` for a count the file bands, `>0` for a count it hid, or `not counted (reason)`, and for an error the sum of its verdicts', such as `2-8`, or `>1` for two hidden counts. A target a file does not name is `0`. So a count that moves inside 1 to 4 is no line, and neither is a count of 7 beside a hidden count, which can be 7 too. Between the files of the same two sides read with `--counts hidden`, a line says that an error or a constraint came or went:

```
$ rowshape compare base-hidden.json head-hidden.json | grep error
loans error renewals:greater_than_or_equal_to: >0 -> 0
members error preferences:blank: 0 -> >1
```

A table either file could not read is named first, `<table> error <Class> in <file>: its rows were not read`, and compared no further. `compare` refuses a file of `scan`, `scan.json is no file of rowshape verdicts: its scan read the columns`, and files that sample a table unlike. [docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md) records why constraints are counted by SQL and the schema is read, not migrated.

### Declared differences

A change that means to turn rows wrong says so beside the code: a Markdown table in the pull request's description, or in a file the change adds. `compare --declared FILE` reads the first table of FILE whose header is `| Target | Observation | Before | After |`:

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

- Target is a target as `compare` prints it, in backticks or not. Observation is `x_row_invalid` for an error and for a verdict, and `x_constraint_broken` for a constraint. A row of another observation belongs to another tool and is left alone, so one table can hold both.
- Declare each error a rule of the change gives, one row per rule, whatever other errors its rows hold: the team writes the table before the copy is read. A row may name a verdict, the line of `--combinations`, and a verdict no row declares is printed only with `--combinations`. A row may also declare what does not show: `members error fines_cents:less_than_or_equal_to` is met, because its count can be more than 0 after the change.
- Before and After are a count, a range such as `1-4`, `>N`, or `any`. A copy changes every day: declare a range or `>0` where the count will move, and `any` where it does not matter. `any` is also the one value that `not counted` meets.
- A declaration is met where some count is both the value a file writes and the declared one: `1-4` meets `2`, `0-2`, and `>0`, and `>0` meets every count but 0.
- A difference no row declares is printed as it is without `--declared`, a declaration the files do not meet is a `mismatch` line with both values, and the last line counts the declarations met. `compare` exits 1 for a difference not declared and for a mismatch. Here the team did not think of the member who holds two items, and believed every loan had its member.
- A target the files observe otherwise, `declared.md:3: members unique name is observed as x_constraint_broken, not x_row_invalid`, a target declared twice, a value of no form, `declared.md:3: "few" is no count, range such as 1-4, >N, or any`, and a file with no such table are refused with the line's number.

`compare --json` prints each difference as a line of JSON, for a tool that reads its declarations in a format of its own. A hidden count has `"max":null`, a constraint not counted is `{"not_counted":"type"}`, and a table either file could not read is `{"table":...,"unread":...,"file":...}`:

```
$ rowshape compare base.json head.json --json | head -2
{"target":"holds unique member_id","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"min":1,"max":4}}
{"target":"holds uniqueness member_id","observation":"x_constraint_broken","before":{"min":0,"max":0},"after":{"min":1,"max":4}}
```

[docs/decisions/0024-compare-prints-what-a-change-moves.md](docs/decisions/0024-compare-prints-what-a-change-moves.md) records why a count is compared as a range and why the declarations are a Markdown table, and [docs/decisions/0027-compare-prints-each-error.md](docs/decisions/0027-compare-prints-each-error.md) why a line counts an error and not a combination of errors.

### What leaves the copy

A file of verdicts is a shape file and has its privacy: its strings are names the code and the schema declare and words of rowshape's own, `audit` lists them, a count under 5 is written as 1, and `--counts hidden` writes every count as 1:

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

`FILE.rows` beside it holds the key of each row whose verdict is not ok, one line of JSON each. It is how the person who fixes the data finds the rows a count stands for:

```
$ cat head.json.rows
{"table":"members","id":2,"verdict":"name:blank"}
{"table":"members","id":3,"verdict":"fines_cents:less_than_or_equal_to,preferences:blank"}
{"table":"members","id":4,"verdict":"name:too_long"}
{"table":"members","id":5,"verdict":"fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank"}
```

A key can be a value, such as an email that is a key, so keep the file on the machine that holds the copy, as the checkpoint is kept. A constraint's query counts rows and names none, so a row that breaks a constraint alone has no line there.

### A large copy, before and after

`verdicts` reads the copy as `scan` does, with `--all`, `--table`, `--except`, `--from` and `--to`, `--sample`, `--batch`, `--resume`, `--pause`, `--counts hidden`, and `--progress`, and `merge` adds up the files of its parts. A constraint is counted on every row of the part, with `--sample` too, because a sample is chosen by a digest of the key, which SQL cannot compute. A resumed scan counts each table's constraints once, and cuts `FILE.rows` back to the place it goes on from. `--table NAME` reads the constraints of the schema alone on a table with no model, because only code declares a rule. The switches of the features `verdicts` does not read, `--no-rule`, `--no-children`, `--no-parents`, `--keys`, and `--parents`, are refused.

On the library copy of 800,000 rows that `bench/verdicts.rb` reads, `verdicts Member Loan` with the stricter rules took 30 to 36 seconds in three runs, where the scan of the rule alone took 40 to 43: a file of verdicts holds no class of a column. Its five constraints took about 0.2 seconds together, from 0.01 to 0.09 seconds each, and a uniqueness validator SQL counts took 0.08 seconds, 0.10 with a scope, and 0.30 with conditions ([docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md)).

## Other commands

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

`absent` lists pairs of features that never occur together in one file, although both are common enough that they would if they were independent. Such a pair is often a rule the code keeps without saying so, and a test can ask whether the code depends on it. Two features that read a common column are never paired, so an order of `returned_at` and `returned_at nil`, impossible by construction, is not listed, and neither is a parent `present` with its key `nil`. `--min-expected` is the least count the pair would have if the two features were independent (default 5). From the library's `test.json`:

```
$ rowshape absent test.json loans --min-expected 0.7
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never member.plan =basic + title len 2+ [digit] expected=0.8
loans never member.status =active + title len 2+ [ascii space] expected=0.8
loans never renewals in + title len 2+ [ascii] expected=0.8
```

Pairs whose two features the same two sets of rows hold are one line, as in `gaps`. `echoes=3` says that three more pairs name the same two sets of rows: here, a lost loan is never returned, and each order of the returned time says it again. The one loan with `renewals max` is also the one with `title len 2+ [ja]`, so the first line's pair with the title is an echo too. The two pairs of a member's state and a title are five loans that happen not to meet. `absent --all` prints each pair on a line of its own.

`results` prints one JSON line per row, `{"table":..., "id":..., "key":[...]}`, with the row's features as the key, to find the rows of a gap line or of a shape in the copy. The id of a row whose key is several columns is an array of its values. It holds row ids, so keep its output on the machine that holds the copy. To count the rows a change of the rules turns wrong, run `verdicts` on each side and `compare` (see "Before you tighten a rule").

`--no-rule` leaves out the `rule` feature, so the scan does not run the validations. `--no-children` leaves out the child counts, so the scan does not query the child tables. `--no-parents` leaves out the parents, so the scan does not query the parent tables. `--counts hidden` writes every count as 1: the summary prints `shapes=` alone, `gaps` prints no `rows=`, `rows` prints no `"count"`, and `absent`, which weighs each pair by how many rows hold its features, refuses the file, `prod.json hides its counts, and absent weighs each pair by them` ([docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md](docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md)). `--progress` prints a line to stderr at most once a second, `members rows=100000 rows/s=16182`: the table, the rows read from it so far, and the rows per second since its scan began. The scan prints it without `--progress` when stderr is a terminal. `--resume` keeps the scan's place, so a scan that stops goes on from it (see "A large copy"). On a library copy of 800,000 rows, on a shared 4-CPU machine, the scan read 19,288 rows a second with the rule and 47,916 with no rule and no children: about 9 minutes for 10 million rows with the rule, half of it the app's own validations, and under 4 minutes without it ([docs/decisions/0003-read-each-row-of-a-copy-once.md](docs/decisions/0003-read-each-row-of-a-copy-once.md)). The parents of its 600,000 loans took 600 queries and 5 to 6 seconds of that: `--no-parents` read 22,771 rows a second with the rule and 68,786 with no rule and no children ([docs/decisions/0008-a-rows-parent-is-a-feature.md](docs/decisions/0008-a-rows-parent-is-a-feature.md)).

## A large copy

A copy of a real service holds hundreds of tables, and some of them hold hundreds of millions of rows. rowshape reads such a copy in parts and merges the files.

### Every table

`--all` reads every model of the app, after any models named: each table once, a table of several classes by its base class, in order of name. A Rails app is loaded whole first, so a model no code has named yet is there. `--table NAME` reads a table the code has no model of, through a model the scan makes: its columns as the database declares them, a column whose name ends in `_id` as a reference, and no rule, no children, and no parents, which only code declares.

A table that cannot be read does not stop the scan. Its error goes to stderr at once, the summary and the file name the table with the class of its error, and the other tables are read and written. The command exits 1 at the end. The file holds nothing else of such a table: not the rows read before the error, which would read as the whole table, and not the error's message, which a database can fill with values of rows. The library app's catalog holds a table with no primary key, `visits`, a model whose table the copy lacks, `reviews`, and a table that older code wrote and no model reads, `legacy_fines`:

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

`gaps` names a table either file could not read before anything else, `visits error Rowshape::Error in prod.json: its rows were not read`, prints no gap of it, and exits 1, because its gaps are not known. `rows` and `absent` refuse it, and `merge` keeps it unread when any file could not read it. A table whose parent's table cannot be read is not read either, and is named with the error that reading the parent raised. The copy lacks the parent's table, not the rows its keys name, so a parent `missing` on every row would be a gap that production does not have. Arguments a table cannot take, a `--keys` column that is no JSON column or a bound its integer key cannot read, stop the scan before any row is read.

### Keys and parts

The scan reads a table in pages of its primary key, in key order. The key can be a number, a string such as a uuid, or a key of several columns, which the scan pages by in column order. The key is no column of a shape, because every row has one. A table with no primary key is refused with its name, `visits has no primary key, and a scan pages by it`: a page by any other column can skip a row or read it twice.

`--from KEY` and `--to KEY` read only the rows whose key is from `--from`, included, up to `--to`, left out. Either end can stay open. Ranges laid end to end, such as `--to 4` and `--from 4`, read every row once. A key of several columns is bounded by its first column. A bound of an integer key must be an integer. A bound bounds the key of every table the scan reads, and one a key's type cannot hold, such as a number under a uuid key, stops the scan before any row is read, `api_tokens.id holds uuid keys, and 100 is none`: leave such a table out of the ranged parts with `--except` and scan it in a run of its own. `--batch N` sets the rows each query reads, 1000 by default.

```
$ rowshape scan Member Loan --to 4 --out prod-1.json
wrote prod-1.json
loans rows=3 shapes=3
members rows=3 shapes=3
```

### Merge

`rowshape merge FILE... --out FILE` adds up the counts of each table of the files into one file. Ranges of one table, shards, tenants' databases, and the rows added since an earlier scan are all parts of one copy: scan each, then merge.

```
$ rowshape scan Member Loan --from 4 --out prod-2.json
$ rowshape merge prod-1.json prod-2.json --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

Here `prod.json` is the file of one scan of the copy, byte for byte. A count in a file is a lower bound, because a count under 5 is written as 1, and a merge adds the counts the files hold. So a merged count never says that more rows hold a shape than do, and never passes the count one scan writes. It is that count wherever no part holds the shape 2 to 4 times ([docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md)).

Files of other switches do not add up, and `merge` refuses them with the switch: `scan differs: rule true in prod-1.json, false in bare.json` for a file scanned with `--no-rule`, and the same for `--no-children`, `--no-parents`, and `--counts hidden`. Files that describe a table differently, read by other code, with other `--keys`, or with other parent columns, do not add up either, and `merge` refuses them with the table: `members differs: column preferences keys false in prod-1.json, true in keyed.json`, or `loans differs: parent member columns plan, status in prod-1.json, plan, status, deleted_at in deleted.json` for a file scanned with `--parents loans.member.deleted_at`. A part reads each row's parent in the parent's whole table, so a loan of one range finds its member in another, and the parts merge into the file of one scan with its parents ([docs/decisions/0015-parents-in-a-scan-of-parts.md](docs/decisions/0015-parents-in-a-scan-of-parts.md)). A file says nothing of the range it read, so keep the ranges laid end to end: two files of overlapping ranges count the rows they share twice.

### Stop, and go on

`--resume` keeps the scan's place in a folder beside the file, `prod.json.checkpoint`: for each table, the key of the last row read, the rows read, whether the table is done, and the count of each set of classes so far. A table's place is written whole under another name and renamed over the last one, at most once a second and when the table is done, so a scan stopped at any moment, by Ctrl-C, a kill, or a lost connection, leaves a place it reached. Run the same command again: a table that is done is not read again, and a table begun is read from the row after the last key kept. Ctrl-C stops the scan with exit code 130 and says so:

```
$ rowshape scan Member Loan --resume --batch 1 --pause 500 --out prod.json
stopped: run the same command to go on from prod.json.checkpoint
$ rowshape scan Member Loan --resume --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

The file is the file of one scan that never stopped. When it is written with every table read, the folder is deleted. A table that could not be read keeps its place, so the next run with `--resume` reads that table alone. A table no run can read, such as one the copy lacks, keeps the folder, with its exact counts, beside the file: leave that table out with `--except`. A scan without `--resume` refuses to start beside a kept place, `prod.json.checkpoint holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again`, so a forgotten flag does not read hours of rows again. A place kept by a scan of other features, columns, parents, or rows, such as one with `--no-rule`, `--no-parents`, another `--parents`, or another `--from`, is refused by what differs. A parent's state columns are as the parent's table declares them, so a place kept before the code listed another status is refused too. Go on only against the same copy: a place says nothing of which copy it read.

The folder holds what a shape file does not: the exact counts, and the key of the last row read, which can be a value of a row, such as a code or an email that is a key. Keep it on the machine that holds the copy. Keeping a place costs little: on the library copy of 800,000 rows with the rule off, a place of the loans table, 369 shapes, is 40 kB and takes 0.46 ms to keep, and a place kept after every batch of 1,000 rows was 0.3% of the scan, within the noise. At the same cost per shape, a table of 12,000 shapes would take a batch's time to keep a place, so a place is kept once a second ([docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md](docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md)).

`--pause MS` waits MS milliseconds after each batch, so a scan of a replica leaves room for the queries of others. `--batch N` sets the rows each query reads.

### A sample, and when it is the wrong tool

`--sample N` reads 1 row in N, chosen by a digest of its key, so every range, every resumed scan, and every database take the same rows, and the sampled parts of a table merge. The scan drops the other rows as it reads each page, before it works out their classes or runs their validations. The file says `"sample": N` first on each such table, `scan` and `merge` print `sample=1/N`, and `gaps` names each sampled table of either file before anything else:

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

A sample is for a first look at a table too large to read soon: its common shapes, and how long the whole scan will take. It is the wrong tool for what rowshape is for. The rows an older version left are most often few, and a shape that k rows hold is missing from a sample of 1 in N with a chance of about e^(-k/N): a shape of one row is missing from a sample of 1 in 100 99 times in 100. Above, the sample kept 5 of the 13 rows, and `gaps` printed 5 of the 12 feature and pair lines of the whole copy's: no padded name, no unlisted plan, and no lost loan that was returned. On the library copy of 800,000 rows that `bench/scan.rb` reads, a sample of 1 in 100 took 3.3 seconds where the whole scan took 28.9, and held 336 of its 1,017 shapes. A sample on the tests' side makes `gaps` name shapes the tests do make. Read every row, in parts and merged if need be, before you decide that production holds no row of a shape ([docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md](docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md)).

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

The scan reads each table in key order, in batches, inside `ActiveRecord::Base.while_preventing_writes`. Run it against a copy, not against the primary: it reads every row, and with `rule` on it runs every validation, including the ones that query, but a uniqueness validator. That one asks the table for each row, and its error, `taken`, is about other rows, which the rule leaves out. It is skipped in the fiber that runs the scan alone, so a console the scan runs in validates as the app does. On the library copy that `bench/verdicts.rb` reads, a uniqueness validator on a column no two members share, with no index, cost 13 to 19 ms a row, about an hour for 200,000 members; the stricter rule of every member now takes 14.5 seconds ([docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md](docs/decisions/0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md)).

`Rowshape.plant` is the one method of rowshape that writes. It builds the INSERT with Arel below the model's attribute types, so no validation, callback, `normalizes`, or enum runs, and a padded name stays padded, where `insert!` strips it. What the database refuses (a NOT NULL, a check, a foreign key) raises the error ActiveRecord raises for it. A time, as a `Time` or as the ISO 8601 text that `gaps` and `rows` print, is written as ActiveRecord writes the column's type. A row of a shape holds no column of the key, so give a key the database does not make, text or several columns, in the row: `Rowshape.plant(Hold, row.merge("member_id" => member.id, "item_id" => item.id))`. A row whose type names no class of the code, such as an item of type `a`, no find of the model can read, so it is given back as a record of the table's columns alone, with the key a child points at. Where `Rails.env.production?` is true, it raises `Rowshape::InProduction` and writes nothing. [docs/decisions/0002-plant-below-the-attribute-types.md](docs/decisions/0002-plant-below-the-attribute-types.md) records what `insert!` does to an old row.

## Install

Add it to the development and test groups:

```ruby
gem "rowshape", group: [:development, :test]
```

It needs Ruby 3.3 or later and has no runtime dependency. The scan uses the app's own ActiveRecord. `require "rowshape/hegel"` needs `hegeltest` in the test bundle.

The core RBS loads with `library "rowshape"` in a Steep target. For `rowshape/hegel`, also add `library "hegeltest"` and `signature "path/to/rowshape/sig-hegel"`, replacing `path/to/rowshape` with the output of `bundle info --path rowshape`. This gives `Rowshape::Hegel.rows` the type `Hegel::Generator[Rowshape::Hegel::Row]` with hegeltest 0.5.8. If your version declares `Generator` without a type parameter, as 0.1.1 does, use `signature "path/to/rowshape/sig-hegel/generated", "path/to/rowshape/sig-hegel-legacy"` instead of the single signature directory.

The scan and `Rowshape.plant` are tested on SQLite, Postgres 16, MySQL 8.4, and MariaDB 12.3 with ActiveRecord 8.1, and the same rows give the same shape file on each ([docs/decisions/0005-the-same-shapes-on-every-database.md](docs/decisions/0005-the-same-shapes-on-every-database.md)).

## The agent skill

[skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) takes a coding agent through the loop in an app: scan the copy and what the tests make, read `gaps`, decide each line, and plant the row in a failing test or report it as a data fix. The gem ships the skill, so after `bundle install`, link the copy of the version the app bundles, in the root of the app:

```sh
mkdir -p .claude/skills
ln -s "$(bundle info --path rowshape)/skills/rowshape" .claude/skills/rowshape
```

`.claude/skills/` is where Claude Code reads a project's skills. For another agent, put the link where that agent reads skills.

## Limits

- It reads through ActiveRecord: a table with no model through a model it makes (`--table`), which reads no rule, no children, and no parents. A table with no primary key is not read.
- A class says nothing about a value inside it. A bug that needs one exact value needs another feature function: `Rowshape::Features::_Function` is the seam.
- The cover holds every pair of features, not every whole shape. Draw from `members.counts.keys` for a bug that needs three features at once.
- A column of another kind is only `nil` or `set`, and its smallest value is 0. A test sets a value of the right type where 0 is not one.
- A child count says how many children a row has, not what they hold. Draw the children from their own table's shapes, as above.
- A parent is its state columns and nothing more: not its other columns, and not its own parent.
- The recorder reads the rows a test leaves as it ends. A row a test makes and deletes, or changes and changes back, is not recorded.
- A parent that a default scope hides is `hidden`, but the rule leaves out the error a required `belongs_to` gives on it, as it leaves out every error that reads another row. A default scope that reads the request, such as the current tenant, is read in the scan's process, where no request is set: if it then hides every row, every parent through it is `hidden`.
- `--from` and `--to` bound every table at the same keys, so the parts of `--all` are as uneven as the tables' keys. On the billing stand-in in `bench/billing/`, the first of four parts read every table but `line_items`, and a quarter of those, in 710 seconds, where each other part took 245. Scan the largest table in ranges of its own, and the other tables as one more part.

## License

MIT. See [LICENSE](LICENSE).

[Japanese](README.ja.md)
