# Value classes and the shape file

[rowshape](../../README.md)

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
- A row built from a shape holds `0` in an encrypted column and text such as `aa` in a serialized one, which the model cannot read back. A test that reads such an attribute sets it through the model. See [docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md](../../docs/decisions/0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md).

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

The generator draws other values of the same class: an integer anywhere in its band (an open end stops at the 4-byte range), a string of the band's length and character kinds, a time from 2000 on, and the times of a row a day to a year apart in the order of their ranks. Half of its integer choices take the least one, because an old row's value tends to sit at the edge of its band. Every row of one shape makes the same draws, whatever values it draws, so a failing property shrinks in hundreds of runs, not thousands ([docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md](../../docs/decisions/0004-a-shape-makes-the-same-draws-for-every-row.md)).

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

A parent is not a column, so a row built from a shape leaves it out. The file names each association as the table's `parents`, and `gaps`, `rows`, and `row.parents` give the parent beside the row. [docs/decisions/0008-a-rows-parent-is-a-feature.md](../../docs/decisions/0008-a-rows-parent-is-a-feature.md) records why a parent is a feature, and why no method plants it.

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

[docs/decisions/0001-the-shape-file-is-the-contract.md](../../docs/decisions/0001-the-shape-file-is-the-contract.md) records why the file is the one contract, why a value is a class only for a listed column, and why the cover holds pairs and not whole shapes.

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

Read it before the file leaves the machine that holds the copy. The grammar cannot tell whether a name the code declares is data: a list the code builds from the database at boot, such as `inclusion: {in: Plan.pluck(:name)}`, is a list of values from a table, and only the owner of the data can say whether the keys of a JSON column are names or people's data. A string with a space, a comma, or a line break is printed as JSON, so it shows. [docs/decisions/0018-the-file-has-a-closed-grammar.md](../../docs/decisions/0018-the-file-has-a-closed-grammar.md) records the grammar and the two places it showed a scan writing text it should not.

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

The file does not say what was left out, because that would put the names in it. Parts that left out other names do not merge, and a place kept by such a scan is refused, by the columns that differ. A row built from the file has no value for a column left out: give it one in the test when the column is `NOT NULL` with no default, or `Rowshape.plant` stops at the database's `NotNullViolation`. [docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md](../../docs/decisions/0017-a-scan-leaves-out-what-the-person-names.md) records why each feature that reads a name goes with it.

---

[Japanese](README.ja.md)
