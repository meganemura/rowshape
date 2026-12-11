# rowshape

rowshape finds the rows that your production database holds and your tests never make: rows an older version of the code wrote, manual fixes, imports. It gives the tests those rows' shapes, without any real value leaving the database.

It reads each row of a production copy as a **shape**: for each column, the class of its value (`nil`, `<min`, `len 2+ [ascii] pad`, `not listed`), never the value, for each pair of times, their order (`borrowed_at <=> returned_at after`), and for each `has_many` and `has_one`, how many children the row has (`loans count 2+`). It keeps the count of each shape in a shape file, and from that file it gives the tests:

- the shapes production has and the tests do not (`rowshape gaps`),
- the smallest row of each of the few shapes that cover every pair of features (`rowshape rows`),
- a hegeltest generator that draws rows inside those shapes (`Rowshape::Hegel.rows`).

## What it finds

Run the scan in the root of the app, once against a copy of production and once against a database today's code filled (the test database with its fixtures, or one the seeds made). Then compare the two files:

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

This is a real run on `test/fixtures/library`, an invented library app with members (a name, a plan, fines, preferences) and their loans (a title, renewals, lost, borrowed at, returned at). Its `config/environment.rb` reads the database path from `LIBRARY_DATABASE` in place of `DATABASE_URL`. In its production copy, older code left nine of the eleven rows in a shape today's code does not make:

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

- A `feature` line is certain: production holds a class of a column, or an order of two times, that no row of the tests holds. Here, a loan returned before it was borrowed, and so before the row was created. The `rule` features say what today's validations reject in those rows.
- A `candidate pair` line names two features that both files hold, but only production holds together. Here, a lost loan that was also returned. A pair is a candidate, not a certainty: a column the tests fill at random on each run (a code, a token) makes pairs come and go.
- The pairs that the same rows hold are one line. `echoes=3` says that three more pairs name the same rows: here, the orders of the returned time with the other times of the lost loan. The line names the pair that reads the fewest orders, because an order with a `nil` time only repeats the `nil`. `gaps --all` prints each pair on a line of its own.
- A `row` line is the smallest row of one shape. The shapes are chosen greedily, a shape that alone holds a feature or a pair first, so that a few rows show every gap. Features and pairs that the same shapes hold count once, so the orders that repeat a `nil` time add no row. Its times keep every order of the shape. `rule=` is what today's validations say about the row: `ok`, or each `attribute:error` they report. `children=` is the class of each child count of the shape: a test makes that many children beside the row.

`gaps` prints nothing and exits 0 when the tests hold every feature and pair. It exits 1 when there is a gap, so a CI job can run it.

## Use the shapes in a test

The shape file holds no value from the database, except the values of a column whose values the code lists (an enum or an inclusion validator), and the keys of a JSON column you name with `--keys`. Read the file before you commit it, then load it in the tests.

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
Falsified after 10 test cases (0 discarded):

  row = {"name"=>"", "plan"=>"plus", "fines_cents"=>1, "preferences"=>{"a"=>nil, "b"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC} children={"loans"=>1}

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

The failure shrank to one loan, so the member is the first shape that has exactly one, here the member whose name an older version let be empty. The loan is the simplest shape that still fails. The report names each drawn value after the local variable it goes into, here `row` and `loan`, so draw a value into a variable of its own: hegeltest names one drawn inside an expression `draw`. The rollback keeps each test case's rows out of the next one. A census works out its cover once and keeps it, so `Rowshape::Hegel.rows` costs little inside `Hegel.test` too, as in the first example.

The same rows without hegeltest come from `rowshape rows`, one JSON line per covering shape:

```
$ rowshape rows prod.json loans
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"after","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"before","returned_at <=> updated_at":"before","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii]","renewals":"min","lost":"true","borrowed_at":"set","returned_at":"set","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"before","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"after","returned_at <=> updated_at":"same","rule":"ok"},"row":{"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [digit]","renewals":"in","lost":"true","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"before","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"ok"},"row":{"member_id":1,"title":"00","renewals":1,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"}}
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ja]","renewals":"<min","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","rule":"renewals:greater_than_or_equal_to"},"row":{"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}}
```

A reference column holds 1 in every row. Point it at a row the test made. For a table that counts children, each line also has `"children"`, the class of each count, as `gaps` prints it.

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
| JSON | json, jsonb | `null`, `bool`, `number`, `string`, `array 0`, `array 1`, `array 2+`, `object 0`, `object 1`, `object 2+`, `nil`, `not json` | `null`, `false`, `0`, `""`, `[]`, `[null]`, `{"a":null}`, and so on, or `x` |
| other | float, decimal, binary, and the rest | `nil`, `set` | `0` |

- The kinds of character in a string are `space`, `digit`, `ascii`, `ja` (hiragana, katakana, kanji), and `other`, read from the value with its padding stripped. `MAX` is the length validator's `maximum` or `is`.
- A time is `not time` when the stored value reads as no time, such as a word, an empty string, or MySQL's zero date. SQLite stores any value in a datetime column, and an import can leave one.
- A JSON class says the type and, for an array or an object, the size band. It holds no value, and no key unless you name the column, as below: keys are names in one app and people's data in another, such as a map keyed by email. `null` is JSON null, and `nil` is no value in the column. `not json` is stored text that does not parse.
- In a row, a JSON value is what `JSON.parse` gives (a Hash, an Array, a number, or a boolean), except a JSON string and JSON null, which stay JSON text (`"\"\""` and `"null"`): a bare Ruby string in a row is JSON text, and `nil` is no value. `Model.instantiate(row)` reads every class, and `Rowshape.plant(Model, row)` writes every class.
- A boolean is read the way ActiveModel reads it: `0`, `"0"`, `"f"`, `"false"`, and `"off"` are false.
- A bound given as a method or a lambda is not a bound: it is not a fact of the code until it runs.
- Every column of the primary key is left out.
- The `rule` feature is `ok`, or the sorted `attribute:error` that today's validations report on the row's own columns. `taken` and errors on associations are left out, because they depend on other rows. A validation that raises gives `raised ErrorClass`.
- The inheritance column of a table of several classes (`type`, or the model's `inheritance_column`) is a listed string. The list is the names of the model and of each subclass the code defines, so a row of a class the code no longer has is `not listed`. Each row is read as its own class, so the rule runs that class's validations, and the rule of a row that names no class of the code is `raised ActiveRecord::SubclassNotFound`, what a find of it raises. Scan the base class: a subclass reads its own rows only.
- An attribute the model `encrypts` is of the kind other, `nil` or `set`, because the length and characters of ciphertext say nothing of the value. Its class needs no key. The rule reads the value, so where the app's keys are missing, the rule of each row that holds one is `raised ActiveRecord::Encryption::Errors::Configuration`.
- A `serialize`d or `store` column is classed by its type, as the database holds it: a text column by the length and characters of the YAML or JSON its coder wrote, not by the value the model reads back.
- A row built from a shape holds `0` in an encrypted column and text such as `aa` in a serialized one, which the model cannot read back. A test that reads such an attribute sets it through the model. See [docs/decisions/0009-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](docs/decisions/0009-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md).

### The keys of a JSON column

A JSON class holds no key unless you tell the scan that a column's keys are names the code writes: `--keys members.preferences`, or `Rowshape.scan(models, keys: ["members.preferences"])`. An object's class is then its top-level keys, sorted, each with its value's type, and an object of more than 12 keys is `object 13+ keys`, because that many keys make a map more often than a record. A key that does not read as a name is written as a JSON string. The smallest object of the class gives each key the smallest value of its type. The column says `"keys":true` in the file, so a reader knows why keys are there. A name that is no JSON column of the models is refused before any row is read.

Name only a column whose keys the code writes. In a column keyed by people's data, such as a map keyed by email, the keys are the data.

```
$ rowshape rows test.json members   # scanned with --keys members.preferences
{"count":1,"shape":{"name":"len 1 [ascii]","plan":"=plus","fines_cents":"in","preferences":"object {newsletter:bool}","created_at":"set","updated_at":"set","loans count":"1","rule":"ok"},"row":{"name":"a","plan":"plus","fines_cents":1,"preferences":{"newsletter":false},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"children":{"loans":"1"}}
```

### The order of two times

For each pair of time columns, in column order, a shape holds a feature `a <=> b` with the class `before`, `same`, or `after`, or `n/a` when either time is `nil` or `not time`. `created_at` with `updated_at` is the one pair left out: Rails sets both on create and only `updated_at` after, so their order says only whether a row was saved again. Each of the two is paired with every other time.

A row of a shape gets all its times at once. The orders put the times in ranks, `same` holding two times on one rank, and each rank is a day and a second after the one before it, from 2000-01-01 00:00:00 UTC. A date column keeps the day and a time-of-day column keeps the time, so either keeps the order once the row is written. A shape whose orders no row can have, such as a cycle of `before`, raises `Rowshape::Unsatisfiable` rather than build a row of another shape. A shape read from real rows never does.

The generator draws other values of the same class: an integer anywhere in its band (an open end stops at the 4-byte range), a string of the band's length and character kinds, a time from 2000 on, and the times of a row a day to a year apart in the order of their ranks. Half of its integer choices take the least one, because an old row's value tends to sit at the edge of its band. Every row of one shape makes the same draws, whatever values it draws, so a failing property shrinks in hundreds of runs, not thousands ([docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md](docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md)).

### How many children a row has

For each `has_many` and `has_one` of the model, a shape holds a feature `<association> count` with the class `0`, `1`, or `2+`: the rows of the child table whose foreign key names the row. A `has_one` with two children is `2+`, a shape that old data can have. The scan counts the children of each batch of rows with one grouped query per association, never one per row. It reads the child table as it reads any table, without the default scope, and keeps the association's own scope but its order.

Three kinds of association are not counted, because one grouped query cannot count them: `through:`, whose children are rows of a third table; `as:`, whose children name the parent's type as well; and a scope that takes the owner, such as `->(member) { ... }`. `children: false` and `--no-children` count no children and run none of those queries.

A count is not a column, so a row built from a shape leaves it out. The file names the associations it counted as the table's `children`, and `gaps` and `rows` print the class of each count beside the row. The smallest count of `2+` is 2, and the generator draws 2 to 5.

## The shape file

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

- **A count under 5 is written as 1.** A rare shape can point at one person, and a count from 1 to 4 adds nothing to "rare". A sum of counts from the file is a lower bound.
- The columns are the code's declarations, not the data. The only values from the database are the `listed` values and the `=value` classes, which the code already holds, and the keys of a JSON column whose `keys` is true, which you named.
- `children` names the associations whose counts the shapes hold.
- Tables and shapes are sorted, one column or shape per line, so the diff of two scans reads line by line.

[docs/decisions/0001-the-shape-file-is-the-contract.md](docs/decisions/0001-the-shape-file-is-the-contract.md) records why the file is the one contract, why a value is a class only for a listed column, and why the cover holds pairs and not whole shapes.

## Other commands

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

`absent` lists pairs of features that never occur together in one file, although both are common enough that they would if they were independent. Such a pair is often a rule the code keeps without saying so, and a test can ask whether the code depends on it. Two features that read a common column are never paired, so an order of `returned_at` and `returned_at nil`, impossible by construction, is not listed. `--min-expected` is the least count the pair would have if the two features were independent (default 5). From the library's `test.json`:

```
$ rowshape absent test.json loans --min-expected 0.7
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never renewals in + title len 2+ [ascii] expected=0.8
```

Pairs whose two features the same two sets of rows hold are one line, as in `gaps`. `echoes=3` says that three more pairs name the same two sets of rows: here, a lost loan is never returned, and each order of the returned time says it again. The one loan with `renewals max` is also the one with `title len 2+ [ja]`, so the first line's pair with the title is an echo too. `absent --all` prints each pair on a line of its own.

`results` prints one JSON line per row, `{"table":..., "id":..., "key":[...]}`, with the row's features as the key. The id of a row whose key is several columns is an array of its values. A tool that compares a copy before and after a change reads the same stream. It holds row ids, so keep its output on the machine that holds the copy.

`--no-rule` leaves out the `rule` feature, so the scan does not run the validations. `--no-children` leaves out the child counts, so the scan does not query the child tables. `--progress` prints a line to stderr at most once a second, `members rows=104000 rows/s=20344`: the table, the rows read from it so far, and the rows per second since its scan began. The scan prints it without `--progress` when stderr is a terminal. `--resume` keeps the scan's place, so a scan that stops goes on from it (see "A large copy"). On a library copy of 800,000 rows, the scan read 22,788 rows a second with the rule and 65,106 without it, on a shared 4-CPU machine: about 7 minutes for 10 million rows with the rule, half of it the app's own validations, and under 3 minutes without it ([docs/decisions/0003-read-each-row-of-a-copy-once.md](docs/decisions/0003-read-each-row-of-a-copy-once.md)).

## A large copy

A copy of a real service holds hundreds of tables, and some of them hold hundreds of millions of rows. rowshape reads such a copy in parts and merges the files.

### Every table

`--all` reads every model of the app, after any models named: each table once, a table of several classes by its base class, in order of name. A Rails app is loaded whole first, so a model no code has named yet is there. `--table NAME` reads a table the code has no model of, through a model the scan makes: its columns as the database declares them, a column whose name ends in `_id` as a reference, and no rule and no children, which only code declares.

A table that cannot be read does not stop the scan. Its error goes to stderr at once, the summary and the file name the table with the class of its error, and the other tables are read and written. The command exits 1 at the end. The file holds nothing else of such a table: not the rows read before the error, which would read as the whole table, and not the error's message, which a database can fill with values of rows. The library app's catalog holds a table with no primary key, `visits`, a model whose table the copy lacks, `reviews`, and a table that older code wrote and no model reads, `legacy_fines`:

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

`gaps` names a table either file could not read before anything else, `visits error Rowshape::Error in prod.json: its rows were not read`, prints no gap of it, and exits 1, because its gaps are not known. `rows` and `absent` refuse it, and `merge` keeps it unread when any file could not read it. Arguments a table cannot take, a `--keys` column that is no JSON column or a bound its integer key cannot read, stop the scan before any row is read.

### Keys and parts

The scan reads a table in pages of its primary key, in key order. The key can be a number, a string such as a uuid, or a key of several columns, which the scan pages by in column order. The key is no column of a shape, because every row has one. A table with no primary key is refused with its name, `visits has no primary key, and a scan pages by it`: a page by any other column can skip a row or read it twice.

`--from KEY` and `--to KEY` read only the rows whose key is from `--from`, included, up to `--to`, left out. Either end can stay open. Ranges laid end to end, such as `--to 4` and `--from 4`, read every row once. A key of several columns is bounded by its first column. A bound of an integer key must be an integer. `--batch N` sets the rows each query reads, 1000 by default.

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
loans rows=5 shapes=5
members rows=6 shapes=6
```

Here `prod.json` is the file of one scan of the copy, byte for byte. A count in a file is a lower bound, because a count under 5 is written as 1, and a merge adds the counts the files hold. So a merged count never says that more rows hold a shape than do, and never passes the count one scan writes. It is that count wherever no part holds the shape 2 to 4 times ([docs/decisions/0007-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](docs/decisions/0007-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md)).

Files that describe a table differently, read by other code, with other `--keys`, or with other children counted, do not add up, and `merge` refuses them: `members differs: column preferences keys false in prod-1.json, true in keyed.json`. A file says nothing of the range it read, so keep the ranges laid end to end: two files of overlapping ranges count the rows they share twice.

### Stop, and go on

`--resume` keeps the scan's place in a folder beside the file, `prod.json.checkpoint`: for each table, the key of the last row read, the rows read, whether the table is done, and the count of each set of classes so far. A table's place is written whole under another name and renamed over the last one, at most once a second and when the table is done, so a scan stopped at any moment, by Ctrl-C, a kill, or a lost connection, leaves a place it reached. Run the same command again: a table that is done is not read again, and a table begun is read from the row after the last key kept. Ctrl-C stops the scan with exit code 130 and says so:

```
$ rowshape scan Member Loan --resume --batch 1 --pause 500 --out prod.json
stopped: run the same command to go on from prod.json.checkpoint
$ rowshape scan Member Loan --resume --out prod.json
wrote prod.json
loans rows=5 shapes=5
members rows=6 shapes=6
```

The file is the file of one scan that never stopped. When it is written with every table read, the folder is deleted. A table that could not be read keeps its place, so the next run with `--resume` reads that table alone. A scan without `--resume` refuses to start beside a kept place, `prod.json.checkpoint holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again`, so a forgotten flag does not read hours of rows again. A place kept by a scan of other features, columns, or rows, such as one with `--no-rule` or another `--from`, is refused by what differs. Go on only against the same copy: a place says nothing of which copy it read.

The folder holds what a shape file does not: the exact counts, and the key of the last row read, which can be a value of a row, such as a code or an email that is a key. Keep it on the machine that holds the copy. Keeping a place costs little: on the library copy of 800,000 rows with the rule off, a place of the loans table, 369 shapes, is 40 kB and takes 0.46 ms to keep, and a place kept after every batch of 1,000 rows was 0.3% of the scan, within the noise. At the same cost per shape, a table of 12,000 shapes would take a batch's time to keep a place, so a place is kept once a second ([docs/decisions/0011-a-scan-keeps-its-place-beside-the-file.md](docs/decisions/0011-a-scan-keeps-its-place-beside-the-file.md)).

`--pause MS` waits MS milliseconds after each batch, so a scan of a replica leaves room for the queries of others. `--batch N` sets the rows each query reads.

### A sample, and when it is the wrong tool

`--sample N` reads 1 row in N, chosen by a digest of its key, so every range, every resumed scan, and every database take the same rows, and the sampled parts of a table merge. The scan drops the other rows as it reads each page, before it works out their classes or runs their validations. The file says `"sample": N` first on each such table, `scan` and `merge` print `sample=1/N`, and `gaps` names each sampled table of either file before anything else:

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

A sample is for a first look at a table too large to read soon: its common shapes, and how long the whole scan will take. It is the wrong tool for what rowshape is for. The rows an older version left are most often few, and a shape that k rows hold is missing from a sample of 1 in N with a chance of about e^(-k/N): a shape of one row is missing from a sample of 1 in 100 99 times in 100. Above, the sample kept 4 of the 11 rows, and `gaps` printed 9 of the 16 feature and pair lines of the whole copy's: no padded name, no unlisted plan, and no lost loan that was returned. On the library copy of 800,000 rows that `bench/scan.rb` reads, a sample of 1 in 100 took 3.3 seconds where the whole scan took 28.9, and held 336 of its 1,017 shapes. A sample on the tests' side makes `gaps` name shapes the tests do make. Read every row, in parts and merged if need be, before you decide that production holds no row of a shape ([docs/decisions/0008-a-sample-is-chosen-by-key-and-named-first.md](docs/decisions/0008-a-sample-is-chosen-by-key-and-named-first.md)).

## Ruby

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

The scan reads each table in key order, in batches, inside `ActiveRecord::Base.while_preventing_writes`. Run it against a copy, not against the primary: it reads every row, and with `rule` on it runs every validation, including the ones that query.

`Rowshape.plant` is the one method of rowshape that writes. It builds the INSERT with Arel below the model's attribute types, so no validation, callback, `normalizes`, or enum runs, and a padded name stays padded, where `insert!` strips it. What the database refuses (a NOT NULL, a check, a foreign key) raises the error ActiveRecord raises for it. A time, as a `Time` or as the ISO 8601 text that `gaps` and `rows` print, is written as ActiveRecord writes the column's type. A row of a shape holds no column of the key, so give a key the database does not make, text or several columns, in the row: `Rowshape.plant(Hold, row.merge("member_id" => member.id, "item_id" => item.id))`. Where `Rails.env.production?` is true, it raises `Rowshape::InProduction` and writes nothing. [docs/decisions/0002-plant-below-the-attribute-types.md](docs/decisions/0002-plant-below-the-attribute-types.md) records what `insert!` does to an old row.

## Install

rowshape is not on RubyGems yet. Add it from a checkout to the development and test groups:

```ruby
gem "rowshape", path: "../rowshape"
```

It needs Ruby 3.3 or later and has no runtime dependency. The scan uses the app's own ActiveRecord. `require "rowshape/hegel"` needs `hegeltest` in the test bundle.

The scan and `Rowshape.plant` are tested on SQLite, Postgres 16, and MySQL 8.4 with ActiveRecord 8.1, and the same rows give the same shape file on each ([docs/decisions/0005-the-same-shapes-on-every-database.md](docs/decisions/0005-the-same-shapes-on-every-database.md)).

## The agent skill

[skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) takes a coding agent through the loop in an app: scan the copy and what the tests make, read `gaps`, decide each line, and plant the row in a failing test or report it as a data fix. The gem ships the skill, so after `bundle install`, link the copy of the version the app bundles, in the root of the app:

```sh
mkdir -p .claude/skills
ln -s "$(bundle info --path rowshape)/skills/rowshape" .claude/skills/rowshape
```

`.claude/skills/` is where Claude Code reads a project's skills. For another agent, put the link where that agent reads skills.

## Limits

- It reads through ActiveRecord: a table with no model through a model it makes (`--table`), which reads no rule and no children. A table with no primary key is not read.
- A class says nothing about a value inside it. A bug that needs one exact value needs another feature function: `Rowshape::Features::_Function` is the seam.
- The cover holds every pair of features, not every whole shape. Draw from `members.counts.keys` for a bug that needs three features at once.
- A column of another kind is only `nil` or `set`, and its smallest value is 0. A test sets a value of the right type where 0 is not one.
- A child count says how many children a row has, not what they hold. Draw the children from their own table's shapes, as above.
- No license is chosen yet.

[Japanese](README.ja.md)
