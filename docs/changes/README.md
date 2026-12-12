# Review gaps and check proposed constraints

[rowshape](../../README.md)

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

The file names features by their classes, so it holds no value the shape file may not hold: listed values and JSON keys, and nothing else from the database. Keep it where the shape file may live: in the app's repository when the owner of the data lets the shape file be committed, and beside the shape file when not. [docs/decisions/0020-decided-gaps-stay-decided.md](../../docs/decisions/0020-decided-gaps-stay-decided.md) records why a line has no counts and why a stale line fails.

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

The difference lines say what the code declares now that it did not. The gaps are the new member and its loan. The gold member older code left, now `=gold` and `ok`, and the member whose fines of 9000 are now `max` and `ok`, are no gaps, because only the code changed for them. [docs/decisions/0019-files-of-two-versions-of-the-code.md](../../docs/decisions/0019-files-of-two-versions-of-the-code.md) records which classes are compared and why a feature only one side has is no gap.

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

A table either file could not read is named first, `<table> error <Class> in <file>: its rows were not read`, and compared no further. `compare` refuses a file of `scan`, `scan.json is no file of rowshape verdicts: its scan read the columns`, and files that sample a table unlike. [docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](../../docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md) records why constraints are counted by SQL and the schema is read, not migrated.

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

[docs/decisions/0024-compare-prints-what-a-change-moves.md](../../docs/decisions/0024-compare-prints-what-a-change-moves.md) records why a count is compared as a range and why the declarations are a Markdown table, and [docs/decisions/0027-compare-prints-each-error.md](../../docs/decisions/0027-compare-prints-each-error.md) why a line counts an error and not a combination of errors.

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

On the library copy of 800,000 rows that `bench/verdicts.rb` reads, `verdicts Member Loan` with the stricter rules took 30 to 36 seconds in three runs, where the scan of the rule alone took 40 to 43: a file of verdicts holds no class of a column. Its five constraints took about 0.2 seconds together, from 0.01 to 0.09 seconds each, and a uniqueness validator SQL counts took 0.08 seconds, 0.10 with a scope, and 0.30 with conditions ([docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md](../../docs/decisions/0023-a-change-of-the-rules-is-counted-on-the-copy.md)).

---

[Japanese](README.ja.md)
