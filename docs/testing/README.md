# Testing with production shapes

[rowshape](../../README.md)

## Reading the library example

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

A table with no line is no line of the summary either. A name that is no table of production's file is refused, `no table visits in prod.json`, because a typo would read as a table with no gap. [docs/decisions/0028-gaps-reads-one-table-at-a-time.md](../../docs/decisions/0028-gaps-reads-one-table-at-a-time.md) records how the feature lines were grouped on a large app, and what was refused.

## Use the shapes in a test

The shape file holds no value from the database, except the values of a column whose values the code lists (an enum or an inclusion validator), and the keys of a JSON column you name with `--keys`. Run `rowshape audit` on the file and read what it lists before you commit it (see [What a file may hold](../formats/README.md#what-a-file-may-hold)), then load it in the tests.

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

`"n/a"` is a foreign key that is `nil`: merge `nil`. rowshape has no method that plants a parent: `Rowshape.plant` writes the one row it is given, so a test shows every row it writes. Where the test database has the foreign key, the plant of the loan with no member raises `ActiveRecord::InvalidForeignKey`. That refusal is the finding: production holds a row that the schema refuses, so the key came after the row or production does not check it, and the row is a data fix ([skills/rowshape/SKILL.md](../../skills/rowshape/SKILL.md) shows the run).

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

These RSpec lines were not run: rowshape's development bundle has no RSpec. Before you trust a file they write, check that it holds a shape that only one example makes. [docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md](../../docs/decisions/0021-the-tests-shapes-are-recorded-while-they-run.md) records why the recorder reads tables rather than statements, and why its counts are not row counts.

---

[Japanese](README.ja.md)
