---
name: rowshape
description: Use in a Rails app that bundles rowshape and has a copy of production you may read, to find the rows production holds that the tests never make (rows older code wrote, manual fixes, imports), and to decide what to do with each one. Scan the copy into a shape file, record the shapes the tests make while they run, read `rowshape gaps`, then for each line plant the row in a failing test and fix the code, report it as a data fix or a missing constraint, or set it aside as chance, and keep each decision in a file `gaps --decided` reads. Also use `rowshape absent` to find candidate invariants, and `rowshape gaps` between two scans of production to see what a month brought. Before a change adds or tightens a validation, a NOT NULL, a unique index, a check, or a foreign key, run `rowshape verdicts` on each side and `rowshape compare` to count the production rows it turns wrong, and check them against what the change declares with `compare --declared`.
---

# rowshape

rowshape answers one question: what does production hold that my tests never make, and what do I do about it?

It reads each row of a production copy as a shape: the class of each column's value (`empty`, `<min`, `len 2+ [ascii] pad`, `not listed`), never the value, the order of each pair of times, how many children the row has, and what its parent is. It writes the count of each shape to a shape file. `rowshape gaps` compares the copy's file with a file of the rows the tests make, recorded while they run, and prints one line per gap. You decide each line. When today's code must handle the row, `Rowshape.plant` puts it into the test database exactly as production holds it, and the test shows what the code does with it.

The same copy answers a second question before a change tightens a rule: how many of the rows production holds does it turn wrong? See "Before you tighten a rule".

## When to use it, and when not

Use it when:

- you have a copy of production you may read: a restored backup, or a replica, that the app can reach through `DATABASE_URL`;
- a change or a bug report touches a table whose rows older code wrote, or that people fixed by hand or imported;
- a change adds or tightens a validation, a NOT NULL, a unique index, a check, or a foreign key.

Do not use it when:

- there is no production copy. A scan of the test database alone shows only what the tests already make.
- the rows you care about are in a table with no primary key. rowshape pages by the key, and refuses such a table.
- the question is one exact value, such as one customer's name. A shape holds the class of a value, never the value.

## Install

Add it to the development and test groups, and keep the app's own `hegeltest` pin if it has one:

```ruby
group :development, :test do
  gem "rowshape"
end

group :test do
  gem "hegeltest", "0.1.1" # only for Rowshape::Hegel.rows
end
```

```sh
bundle install
```

`bundle install` also writes the `rowshape` command. Until it has run, `bundle exec rowshape` says `command not found` even when the lock names the gem. `Rowshape.plant` and the commands need no other gem. `require "rowshape/hegel"` needs `hegeltest`.

## The loop

### 1. Scan the copy

Run the scan in the root of the app, against the copy. It loads `config/environment.rb`, reads every row of each model you name in key order, and refuses to write. Name the model of every table whose rows you care about, or read every model of the app with `--all`. `--table NAME` reads a table no model reads, such as one older code wrote, as the database declares its columns, with no rule, no children, and no parents.

If the app raises a name error as it loads, check its boot configuration before changing the model list. A missing model names the whole constant you asked for. For example, the library app has no `Catalog::Patron`:

```text
no model Catalog::Patron
```

Write the shape files under `tmp/`, which git ignores in a Rails app, until a person has read them (see "What the shape file holds"):

```sh
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out tmp/prod.json
```

On the library app in rowshape's `test/fixtures/library`, an invented app of members and their loans:

```text
wrote tmp/prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

A table that cannot be read does not stop the scan. Its error goes to stderr at once, the summary and the file name the table with the class of its error, the other tables are written, and the command exits 1. On the library app with its catalog, which holds a model whose table the copy lacks and a table with no primary key:

```sh
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan --all --table legacy_fines --out tmp/all.json
```

```text
reviews: ActiveRecord::StatementInvalid: Could not find table 'reviews'
visits: Rowshape::Error: visits has no primary key, and a scan pages by it
wrote tmp/all.json
cards rows=6 shapes=5
holds rows=7 shapes=7
items rows=5 shapes=5
legacy_fines rows=2 shapes=2
loans rows=7 shapes=7
members rows=6 shapes=6
reviews error ActiveRecord::StatementInvalid
visits error Rowshape::Error
```

Report each `error` line to the person: a model whose table the copy lacks is code newer than the copy, or a model nothing uses, and a table with no primary key cannot be scanned. A table whose parent's table the copy lacks is an `error` line too, with the parent's error, and is no table of missing parents. `gaps` names a table either file could not read before anything else, prints no gap of it, and exits 1.

The scan runs every validation on every row to give its `rule` feature, the ones that query included, but uniqueness validators: their error, `taken`, is about other rows, so the scan skips them and sends no query for them, and `rowshape verdicts` counts them with one query each (see "Before you tighten a rule"). Run it against a copy, never against the primary. `--no-rule` leaves the validations out.

A copy of millions of rows takes minutes. When stderr is a terminal, or with `--progress`, the scan prints a line there at most once a second: the table, the rows read from it so far, and the rows per second since its scan began. On a copy of the library app with 200,000 members and 600,000 loans:

```text
members rows=17000 rows/s=16738
members rows=35000 rows/s=17136
...
loans rows=579000 rows/s=19518
```

That copy took 43 seconds with the rule and 16 without it, on a shared 4-CPU machine; half of the time with the rule is the app's own validations.

Scan a large copy with `--resume`. It keeps the scan's place in a folder beside the file, and the same command run again goes on from it: a table that is done is not read again, and a table begun is read after the last key kept. Ctrl-C stops the scan with exit code 130 and says how to go on:

```text
stopped: run the same command to go on from tmp/prod.json.checkpoint
```

The file of a scan that stopped and went on is the file of one scan that never stopped, and the folder is deleted once the file is written with every table read. A table no run can read, such as one the copy lacks, keeps the folder beside the file: leave it out with `--except`. A scan without `--resume` refuses to start beside a kept place. The folder holds exact counts and the key of the last row read, which can be a value of a row: it stays on the machine that holds the copy, as `results` does. `--pause MS` waits after each batch, for a replica that serves others.

The scan pages each table by its primary key: a number, a string such as a uuid, or several columns. A table with no primary key is refused with its name. `--from KEY` and `--to KEY` read only the rows whose key is from `--from`, included, up to `--to`, left out, and a key of several columns is bounded by its first column. A bound bounds the key of every table the scan reads, `--all` included: one a key's type cannot hold, such as a number under a uuid key, stops the scan before any row is read, `api_tokens.id holds uuid keys, and 100 is none`. Leave such a table out of the ranged parts with `--except` and scan it in a run of its own. `--batch N` sets the rows each query reads (default 1000).

`rowshape merge FILE... --out FILE` adds up the counts of each table of the files into one file. Scan a table too large for one run in ranges laid end to end, or each shard or tenant's database, then merge the files:

```sh
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --to 4 --out tmp/prod-1.json
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --from 4 --out tmp/prod-2.json
bundle exec rowshape merge tmp/prod-1.json tmp/prod-2.json --out tmp/prod.json
```

```text
wrote tmp/prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

On the library app that is the file of one scan, byte for byte. A merged count is a lower bound, as every count in a file is, and never above the count one scan writes. `merge` refuses files of other switches, such as one scanned with `--no-rule` and one without, `scan differs: rule true in tmp/prod-1.json, false in tmp/prod-2.json`, and files that describe a table differently, such as one scanned with `--keys` or `--parents` and one without, and names the table, what differs, and both files. Scan every part with the same switches. Overlapping ranges count the rows they share twice.

`--sample N` reads 1 row in N, chosen by key. Use it only for a first look at a table too large to read soon, or to time a whole scan. A sample misses the few rows an older version left, which are what you scan for: on the library app, a sample of 1 in 2 printed 5 of the 12 feature and pair lines of `gaps`. `gaps` names each sampled table on its first lines, `members sample 1/2 in tmp/prod-sample.json: a shape few rows hold can be missing`. Never decide from a sample that production holds no row of a shape, and never scan the tests' side as a sample.

### 2. Record what the tests make

Most suites make their rows in each test, through factories or the app's own commands, and roll them back, so no database holds those rows after the suite. Record their shapes while the tests run. Add these lines to `test/test_helper.rb`, after the app's own:

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

class ActiveSupport::TestCase
  teardown { ROWSHAPE.record }
  parallelize_teardown { |_| ROWSHAPE.write }
end
Minitest.after_run { ROWSHAPE.write }
```

Then run the suite as always:

```sh
bin/rails test
```

- As each test ends, before its transaction rolls back, `record` reads whole each table the test wrote, by a model, `insert_all`, or SQL by hand, and each table whose features read one of them. The first test reads every table, so the seeds and fixtures are in the file too.
- When the suite ends, `write` writes `tmp/test.json`. Parallel workers each write a part beside it, and the suite's own process adds the parts up and deletes them.
- `like:` takes the switches, the `--keys` columns, and the `--parents` columns from production's file, so `gaps` does not refuse the two files. The file does not say what the scan left out: when the copy was scanned with `--except`, pass the same names as `except: ["members.name"]`.
- A row is counted again by each test that reads its table, so the counts of `tmp/test.json` are not counts of rows. `gaps` asks only whether a shape is there, and never prints a count of the tests' side.

On the library app, rowshape's `test/fixtures/library/suite/` is such a suite: its tests make members and loans through the models, two loans with `insert_all`, and close a member with SQL. It also holds a test that plants the member with an empty name, as step 5 does; without that test, the run ends with:

```text
4 runs, 5 assertions, 0 failures, 0 errors, 0 skips
```

and step 3 shows the gaps of the file it wrote. The recorder cost the library app's suite of 300 small tests 2.3 to 2.7 ms a test on SQLite. A test pays for reading the whole of each table it writes, so a suite whose seeds fill a large table pays more.

With RSpec, the same three calls go in `spec/rails_helper.rb`, after the app's own lines:

```ruby
require "rowshape/recorder"
ROWSHAPE = Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json").watch

RSpec.configure do |config|
  config.after { ROWSHAPE.record }
  config.after(:suite) { ROWSHAPE.write }
end
```

rowshape's own tests did not run these RSpec lines. Before you trust a file they write, check that it holds a shape that only one example makes. A suite run in processes that no one process forked gives each process its own `out:`, such as `tmp/test-1.json`, and merges them: `bundle exec rowshape merge tmp/test-1.json tmp/test-2.json --out tmp/test.json`.

`absent` (see "Never-together pairs as invariants") weighs each pair by the rows that hold it, so run it on a file scanned from a database, not on the recorded one. Scan a database the seeds or the fixtures filled:

```sh
DATABASE_URL=sqlite3:tmp/fixtures.sqlite3 bin/rails db:schema:load db:fixtures:load
DATABASE_URL=sqlite3:tmp/fixtures.sqlite3 bundle exec rowshape scan Member Loan --out tmp/seeded.json
```

A table with no shapes in the tests' file is one no test wrote and the seeds left empty. `gaps` against it lists every feature production holds, which tells you nothing.

### 3. Read the gaps

```sh
bundle exec rowshape gaps tmp/prod.json tmp/test.json
```

On the library app, where older code left eleven of the thirteen rows in a shape today's code does not make:

```text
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
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=4
members row rule=name:blank {"name":"","plan":"plus","status":"active","fines_cents":1,"preferences":{"a":null,"b":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
members row rule=plan:inclusion {"name":"aa","plan":"a","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
```

- A `feature` line is certain: production holds a class of a column, an order of two times, or a parent, that no row of the tests holds. `member parent missing` is a loan whose `member_id` names no member. `rows=` is a lower bound of the rows that hold it: the file writes the count of each shape under 5 as 1, so `rows=1` is 1 to 4 rows, and `rows=2` is two shapes of 1 to 4 rows each.
- `echoes=N` on a feature line says that N more features, of the same rows and a column in common, stand behind it and need no decision of their own: `member.plan n/a` and `member.status n/a` say of the member's columns that the member is gone, and `renewals <min` stands for `rule renewals:greater_than_or_equal_to`, a row that `validates :renewals, numericality: {greater_than_or_equal_to: 0}` would refuse. `gaps --all` prints each feature and each pair on a line of its own.
- A `candidate pair` line needs a look: both files hold each feature, and only production holds them in one row. `echoes=3` says that three more pairs name the same rows.
- A `row` line is the smallest row of one shape that shows the lines above it, built from the shape alone, so it holds no value from the database. `rule=` says which validation today's code would refuse the row with, or `ok`. `children=` is the class of each child count: `1`, `0`, or `2+` children through that association. `parents=` is what the row's parent was through each `belongs_to`: the value of each of the parent's state columns, such as `{"member":{"plan":"basic","status":"closed"}}`, those values under `"hidden"` for a parent the code cannot see, or why the row has none, `"missing"`.

On an app of many tables, read one table at a time. `--summary` prints one line per table that has a gap, the table whose gaps the most rows hold first; then name the tables to read, and `gaps` prints their lines alone, with row lines chosen for them:

```sh
bundle exec rowshape gaps tmp/prod.json tmp/test.json --summary
bundle exec rowshape gaps tmp/prod.json tmp/test.json members
```

```text
members rows=6 features=6 pairs=1
loans rows=5 features=3 pairs=2
```

The second command prints the `members` lines of the output above, and its own row lines. `rows=` is the rows of production that hold any line of the table, `features=` and `pairs=` the lines `gaps` prints for it. A table either file could not read comes first, as `visits unread=Rowshape::Error`; `differences=`, `decided=`, `stale=`, and `sample=1/N` appear where they apply. A name that is no table of production's file stops `gaps` with `no table visits in tmp/prod.json`.

`gaps` exits 1 when there is a gap and 0 with no output when there is none. A file it cannot read stops it with exit code 1 and the file's path: `no file tmp/test.json` for a file that is not there, and `tmp/old.json: not a rowshape file: version 7, expected 8` for a file an older rowshape wrote. Scan again with this one; `rows`, `absent`, and `merge` say the same. Files whose scans read other features are refused too: `scan differs: rule true in tmp/prod.json, false in tmp/test.json` says the tests' side was scanned with `--no-rule`. Scan production with the same `--no-rule`, `--no-children`, and `--no-parents` as the tests, or let the recorder's `like:` take them from production's file.

When production was scanned with older code than the tests, the files declare a table as two versions of the code do, and `gaps` names each difference first. On the library app, with production scanned last month and the tests with the code one month on (`plan` lists `gold`, fines may reach 9000, members have a nickname), the output starts:

```text
loans.member.plan listed +gold only in TEST
members.plan listed +gold only in TEST
members.fines_cents max 5000 in PROD, 9000 in TEST
members column nickname only in TEST
```

Read these lines first: each is code that changed between the two scans. The gaps after them are compared only where both sides mean the same values by a class. `fines_cents >max` and `plan not listed` are gone from that run, because the bound and the list moved, and `rule ok` is not compared on `members`, because a validation moved. A column only one side has, such as `nickname`, is no gap. So when a difference line names a column you are deciding on, scan production again with today's code before you decide that the tests lack a class of it. A difference makes `gaps` exit 1 even with no gap.

Reordering listed values or repeating one leaves the allowed values unchanged, so `not listed` and the rule are still compared. On the library app, changing the test file's list of plans from `["basic", "plus"]` to `["plus", "basic", "plus"]` kept this line:

```text
members feature plan not listed rows=1 echoes=1
```

### 4. Decide each line

For each `feature` and `candidate pair` line, decide one of three, and write down which and why in the decided file (below):

1. **Today's code must handle the row.** The row is real, and a page, a job, a report, or an export reads it. Plant it in a test (step 5), see the test fail, and fix the code. Do not change the row to make the test pass: production holds it as it is.
2. **The row should not exist.** It is wrong data, such as a loan returned before it was borrowed. Report it as a data fix, or as a database constraint the table lacks, with the count from the line (step 6). Do not paper over it in a test, and do not make today's code accept it in silence. When the code must also survive the row until the data is fixed, do 1 as well.
3. **The pair is chance.** A candidate pair whose feature comes from a column the tests fill at random on each run (a code, a token, a time from the clock) comes and goes between runs. Say which column and move on.

`rule=` other than `ok` says that today's validations refuse the row: a form that edits it will fail, and a job that calls `save!` on it will raise. That alone is a reason for 1, even when the code that shows the row works.

On the library app: `members feature name empty` is 1, because every page that lists members reads that name. `loans feature borrowed_at <=> returned_at after` is 2, and 1 too where the code sums the days a loan was out. `loans candidate pair lost true + returned_at set` is no chance: today's code never returns a lost loan, and production holds one that was returned, so it is 1 or 2. `loans feature member parent missing` is 2, a loan whose member was deleted, and 1 too wherever a page names a loan's borrower. `loans candidate pair member.status =closed + returned_at nil` is no chance either: today's code closes a member only when no loan of theirs is out, and production holds a loan out to a closed member, so it is 1 or 2.

Write each decision as a line of a decided file in the app's repository, such as `test/rowshape/decided.txt`, beside the shape files: the line as `gaps` printed it without `rows=` and `echoes=`, then ` # ` and the reason. Start the reason with the verdict, `today's code must handle it:`, `should not exist:`, or `chance:`, then name the test that plants the row, where the data fix was reported, or the column that is random. A line decides the features or pairs that echo it too; a `row` line is never decided. On the library app:

```text
# Gaps of the library app that the team decided. One gap per line, as
# rowshape gaps prints it without rows= and echoes=, then " # " and why.

loans feature borrowed_at <=> returned_at after # should not exist: reported as a data fix, with a check that returned_at >= borrowed_at
loans feature member parent missing # should not exist: reported as a data fix, with the foreign key loans lack
loans candidate pair member.status =closed + returned_at nil # should not exist: a loan out to a closed member, reported as a data fix
members feature name empty # today's code must handle it: test/models/member_test.rb plants it
```

Then `gaps` prints only what is left, with the row lines chosen again for it, and the count of decided lines last:

```sh
bundle exec rowshape gaps tmp/prod.json tmp/test.json --decided test/rowshape/decided.txt
```

```text
loans feature renewals <min rows=1 echoes=1
loans candidate pair lost true + returned_at set rows=1 echoes=3
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":true,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":"2000-01-02T00:00:01Z","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z"} parents={"member":{"plan":"basic","status":"active"}}
loans row rule=renewals:greater_than_or_equal_to {"member_id":1,"title":"ああ","renewals":-1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"basic","status":"active"}}
members feature fines_cents >max rows=1 echoes=1
members feature name len 2+ [ascii] pad rows=1
members feature name len >20 [ascii] rows=1 echoes=1
members feature plan not listed rows=1 echoes=1
members feature preferences string rows=1
members candidate pair deleted_at set + loans count 2+ rows=1 echoes=4
members row rule=fines_cents:less_than_or_equal_to {"name":"a 0","plan":"basic","status":"closed","fines_cents":5001,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-02T00:00:01Z","deleted_at":"2000-01-02T00:00:01Z"} children={"loans":"2+"}
members row rule=plan:inclusion {"name":"aa","plan":"a","status":"active","fines_cents":1,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=ok {"name":"a ","plan":"basic","status":"active","fines_cents":0,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"2+"}
members row rule=ok {"name":"ああ","plan":"plus","status":"active","fines_cents":0,"preferences":"\"\"","created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"0"}
members row rule=name:too_long {"name":"aaaaaaaaaaaaaaaaaaaaa","plan":"basic","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null} children={"loans":"1"}
4 decided
```

`gaps --decided` exits 0 when only the count is left, so a build can run it. A line with no reason stops it with the line's number, `test/rowshape/decided.txt:4: no reason: write the gap, then " # " and why it is decided`; so does a line pasted with its counts, and a gap decided twice. When the tests make the row, or the data fix ran, the line decides nothing and `gaps` prints it as `stale` and exits 1. Delete each stale line: its decision is done. After a test planted the member with an empty name, and the suite ran again with the recorder, the last lines were:

```text
stale members feature name empty # today's code must handle it: test/models/member_test.rb plants it
3 decided
```

A line that names an echo, as `gaps --all` prints it, decides the line it echoes, so a file written before features were grouped still decides the same gaps. With `--summary`, each table's line counts its `decided=` and `stale=` lines.

`TABLE *` decides every gap line of a table, and `TABLE.COLUMN *` each line whose own features read the column, such as `members.name * # not tested now: names come from the sign-up form`. It is the blunt tool: it decides lines no one has read, and every line of that table or column the next scan finds. Use it only for what the team chose not to test, with the reason, and decide line by line everywhere else. A wildcard decides no difference of the declarations, and one that reaches no line is stale.

A difference line of two versions of the code is decided the same way, until production is scanned with the code that made it. An `error` or a `sample` line cannot be decided. The file names classes, listed values, and JSON keys, as the shape file does, so it may live wherever the shape file may.

A table of several classes lists the names of the classes the code defines in its inheritance column, and reads each row as its own class. Scan the base class, `Item` here, not a subclass, which reads its own rows only. On the library app's catalog of books, discs, and other items, where older code left a scroll:

```text
items feature pages 0 rows=1 echoes=1
items feature rule raised ActiveRecord::SubclassNotFound rows=1
items feature type not listed rows=1
items row rule=pages:greater_than {"type":"Book","title":"aa","pages":0,"minutes":null,"tags":"aa"}
items row rule=raised ActiveRecord::SubclassNotFound {"type":"a","title":"a a","pages":null,"minutes":null,"tags":null}
```

`rule=pages:greater_than` is a validation of `Book` alone. `type not listed` with `raised ActiveRecord::SubclassNotFound` is a row of a class the code no longer has: every query that loads it raises, so a page that lists items fails. That is 1 or 2, never chance.

### 5. Plant the row in a test and see it fail

Copy the JSON of a `row` line into the test as it is. It holds the least value of each class and no value from the database, so it can live in the test file, and the test needs no shape file. Plant the parent its `parents=` names first, and point each reference (a column whose name ends in `_id`, which the line fills with 1) at a row the test made. The line here has `parents={"member":{"plan":"basic","status":"closed"}}`, so the test plants a member of `rowshape rows tmp/test.json members`, a row today's code makes, with that plan and status put in:

```ruby
require "test_helper"

class LoanTest < ActiveSupport::TestCase
  # A row line of `rowshape gaps tmp/prod.json tmp/test.json`.
  RETURNED_BEFORE_BORROWED = JSON.parse(<<~'JSON')
    {"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-02T00:00:01Z","returned_at":"2000-01-01T00:00:00Z","created_at":"2000-01-02T00:00:01Z","updated_at":"2000-01-03T00:00:02Z"}
  JSON
  # The first line of `rowshape rows tmp/test.json members`, a member today's code makes.
  MEMBER = JSON.parse(<<~'JSON')
    {"name":"aa","plan":"basic","status":"active","fines_cents":0,"preferences":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null}
  JSON

  test "a member's days on loan are never below zero" do
    member = Rowshape.plant(Member, MEMBER.merge("plan" => "basic", "status" => "closed"))
    Rowshape.plant(Loan, RETURNED_BEFORE_BORROWED.merge("member_id" => member.id))
    assert_operator member.days_borrowed, :>=, 0
  end
end
```

```sh
bin/rails test test/models/loan_test.rb
```

On the library app, whose `Loan#days_out` is `returned_at && (returned_at - borrowed_at) / 86_400` and which runs the test with `ruby -Itest` in place of `bin/rails test`:

```text
  1) Failure:
LoanTest#test_a_member's_days_on_loan_are_never_below_zero [test/models/loan_test.rb:16]:
Expected -1.000011574074074 to be >= 0.
```

`Rowshape.plant(Model, row)` writes the row exactly as given and returns `Model.unscoped.find(id)`:

- No validation, callback, `normalizes`, or enum runs, so a padded name keeps its padding and an unlisted plan stays. `Model.insert!` and `update_columns` strip a name that `normalizes` strips.
- A time as ISO 8601 text, as the line prints it, is written as ActiveRecord writes the column's type. A JSON column's value is written as JSON text.
- What the database refuses (a NOT NULL, a check, a foreign key, a unique index) raises the error ActiveRecord raises for it, such as `ActiveRecord::InvalidForeignKey` or `ActiveRecord::RecordNotUnique`. A refusal of the row you copied is information: production cannot hold the row either, unless the constraint came after the row. A reference left at 1 fails this way when the table has a foreign key.
- A line holds the least value of each class, so two rows of one shape hold the same values. When you plant one line twice and a unique index covers a column, the second plant raises `ActiveRecord::RecordNotUnique`. Give the second row its own value inside the same class: `"a1"` is `len 2+ [ascii digit]` as `"a0"` is.
- A line holds no column of the primary key. A key the database makes needs nothing. Give a key it does not make, text or several columns, in the row, or the database refuses the row with `ActiveRecord::NotNullViolation`.
- It raises `Rowshape::InProduction` where `Rails.env.production?` is true, and writes nothing.

**Parents.** `parents=` says what the row's parent was through each `belongs_to`. rowshape plants no parent for you: `Rowshape.plant` writes the one row it is given, so the test shows every row it writes. For each association, `parents=` holds one of five things:

- A Hash, such as `{"member":{"plan":"basic","status":"closed"}}`: plant the parent first, the `row` of a line of `rowshape rows tmp/test.json members` with these columns put in, as above, and point the foreign key at it. A parent in a table of several classes has its type among them, such as `{"item":{"type":"a"}}`, a class the code does not have. No find of the model reads such a row, so `Rowshape.plant` gives it back as a record of the table's columns alone; point the key at its `id` all the same. An empty Hash, `{"card":{}}`, is a parent with no state column to put in.
- `{"hidden":{...}}`, such as `{"card":{"hidden":{}}}`: the key names a row, and the code's read of the association does not find it, because the parent model's default scope or the association's own scope leaves it out, so the code reads `nil`. The line holds the state columns, never the scope's condition, which is the code's: plant the parent as for a Hash, with the state put in, and set what the scope reads yourself, such as `"canceled_at" => Time.current` where `Card` has `default_scope { where(canceled_at: nil) }`. In Ruby the value is a `Rowshape::Parent::Hidden`, and its `state` is the Hash.
- `"missing"`: the key names no row at all. Plant the row last, with a key no row has: `"member_id" => Member.unscoped.maximum(:id).to_i + 1`, or, for a parent keyed by text, `"card_number" => "gone"`.
- `"n/a"`: the key is `nil`. Merge `"member_id" => nil`.
- `"unknown type"`: a polymorphic type that names no model of the app. Merge a type that names none, such as `"subject_type" => "Gone"`, and any id.

On the library app, whose `Loan#borrower` is `member.name`:

```ruby
require "test_helper"

class BorrowerTest < ActiveSupport::TestCase
  # The row line whose parents= is {"member":"missing"}.
  NO_MEMBER = JSON.parse(<<~'JSON')
    {"member_id":1,"title":"ああ","renewals":3,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"}
  JSON

  test "every loan names its borrower" do
    loan = Rowshape.plant(Loan, NO_MEMBER.merge("member_id" => Member.unscoped.maximum(:id).to_i + 1))
    assert loan.borrower
  end
end
```

```text
  1) Error:
BorrowerTest#test_every_loan_names_its_borrower:
NoMethodError: undefined method `name' for nil
    app/models/loan.rb:2:in `borrower'
```

**A foreign key that refuses the row is the finding.** Where the test database has the foreign key, the plant of a row whose parent is `"missing"` raises. On the library app with `add_foreign_key :loans, :members` in the test database:

```text
  1) Error:
BorrowerTest#test_every_loan_names_its_borrower:
ActiveRecord::InvalidForeignKey: SQLite3::ConstraintException: FOREIGN KEY constraint failed
```

Production holds a row that the schema refuses, so the key came after the row, or production does not check it. Do not take the key out of the test database to plant the row: report the row as a data fix (step 6), with the count from the line.

**Children.** `children={"loans":"2+"}` says the row had two or more loans. A test that reads the children makes that many: plant the smallest rows of the child table, printed one per line, with the class of each column, by `rowshape rows`:

```sh
bundle exec rowshape rows tmp/prod.json loans
```

```text
{"count":1,"shape":{"member_id":"set","title":"len 2+ [ascii space]","renewals":"in","lost":"false","borrowed_at":"set","returned_at":"nil","created_at":"set","updated_at":"set","borrowed_at <=> returned_at":"n/a","borrowed_at <=> created_at":"same","borrowed_at <=> updated_at":"same","returned_at <=> created_at":"n/a","returned_at <=> updated_at":"n/a","member parent":"present","member.plan":"=basic","member.status":"=closed","rule":"ok"},"row":{"member_id":1,"title":"a a","renewals":1,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"},"parents":{"member":{"plan":"basic","status":"closed"}}}
```

That is the first of seven lines. Choose the line whose `shape` the test needs, and plant its `row` with the foreign key pointing at the parent. A child's line has `"parents"` too; a child planted under a parent the test made has that parent instead.

`children=` gives a count and nothing more. It does not say which shape each child had, and it says nothing of grandchildren. Plant the children and grandchildren that the code under test reads, choose each from `rowshape rows` of its table, and say in the test which you chose. Another choice can make the same parent fail in another way, so write down each failure you see.

**Draw instead of plant.** To try every shape of a table, and not one row, draw rows with hegeltest. A failure shrinks to the simplest shape that still fails. This needs the shape file in the test, so do it only where the file may live beside the tests (see "What the shape file holds"):

```ruby
require "test_helper"
require "rowshape/hegel"

class MemberShapesTest < ActiveSupport::TestCase
  SHAPES = Rowshape.load("tmp/prod.json")
  MEMBERS = Rowshape::Hegel.rows(SHAPES.table("members"))
  LOANS = Rowshape::Hegel.rows(SHAPES.table("loans"))

  test "no member has borrowed for fewer than zero days" do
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

```text
Falsified after 15 test cases (0 discarded):

  row = {"name"=>"aaaaaaaaaaaaaaaaaaaaa", "plan"=>"basic", "status"=>"active", "fines_cents"=>1, "preferences"=>{"a"=>nil}, "created_at"=>2000-01-01 00:00:00 UTC, "updated_at"=>2000-01-01 00:00:00 UTC, "deleted_at"=>nil} children={"loans"=>1}
  loan = {"member_id"=>1, "title"=>"a a", "renewals"=>1, "lost"=>false, "borrowed_at"=>2000-01-02 00:00:01 UTC, "returned_at"=>2000-01-01 00:00:00 UTC, "created_at"=>2000-01-02 00:00:01 UTC, "updated_at"=>2000-01-03 00:00:02 UTC} parents={"member"=>{"plan"=>"basic", "status"=>"closed"}}

To reproduce this failure, pass the blob below to Hegel.test:
    reproduce_failure: "AXicnY47CgAwCEMNpUv3HsT7X04HRdDFzyCPJJAw6T3ouzAgh1+UDiAbJtfgBM5qS3QJ0rsBjA=="
...
  1) Failure:
MemberShapesTest#test_no_member_has_borrowed_for_fewer_than_zero_days [test/models/member_shapes_test.rb:18]:
Expected -1.000011574074074 to be >= 0.
```

The member is a shape with exactly one loan, here the member whose name is longer than today's limit, and the loan is the one returned before it was borrowed. The run took under a second on the library app, most of it the shrink. The report names each drawn value after the local variable it goes into, so draw each value into a variable of its own: hegeltest names a value drawn inside an expression `draw`. Ruby 3.3 printed this report; Ruby 3.4 and later print a Hash as `{"name" => ""}`.

- `Rowshape::Hegel.rows(census)` draws from the few shapes that cover every pair of features. `Rowshape::Hegel.rows(census, shapes: census.counts.keys)` draws from every shape.
- `row.children` holds the number of children to draw, inside the row's class: `2+` draws 2 to 5.
- `row.parents` holds the parent to plant first through each `belongs_to`, as `parents=` does, with each state column drawn inside its class. Plant it as above: a drawn row of the parent's table merged with it, or a key no row has for `"missing"`. A child drawn for a parent the test made, as `loan` above, belongs to that parent, whatever its `parents` say.
- A census works out its cover once and keeps it, so a generator can be built inside `Hegel.test` as well as outside.
- `Member.transaction { ...; raise ActiveRecord::Rollback }` rolls each test case back, so a unique column of one case does not collide with the next. The test's own transaction is not joinable, so this block is a savepoint of its own.
- A drawn row fills each reference with 1, as a `row` line does. Merge a row the test made, or `nil` where the column allows it, as `"member_id" => member.id` does above. A foreign key refuses 1 with `ActiveRecord::InvalidForeignKey`.
- Two children drawn in one case can hold the same value. Where a unique index covers a column, merge a value of the same class that differs for each child, such as `.times do |i|` and `"code" => "c#{i}"`. Otherwise the case fails with `ActiveRecord::RecordNotUnique`, and hegeltest spends minutes shrinking a failure that is not the one you look for.
- A drawn time falls anywhere from 2000 to 2068. A property that compares a row's time with the clock sees times in the future, which production never holds. Compare the times inside the row, or set the clock.

When the test fails, fix the code, and keep the test: it is the row production holds.

### 6. Report a row that should not exist

Give the table, the feature, the count, and what to do, from the lines alone:

```text
loans: 1 to 4 rows have returned_at before borrowed_at (gaps: "loans feature borrowed_at <=> returned_at after rows=1").
Fix the data, then add the check the table lacks: CHECK (returned_at IS NULL OR returned_at >= borrowed_at).
```

Write the count as the line gives it: `rows=1` is 1 to 4 rows, because the file writes a count under 5 as 1. The person who fixes the data finds the rows on the machine that holds the copy, where `rowshape results` prints the features of each row with its id:

```sh
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape results Loan | grep '"borrowed_at <=> returned_at","after"'
```

On the library app this prints one line, which starts `{"table":"loans","id":4,`. Ids point at real rows, so that output stays on that machine.

A row whose parent is missing is reported the same way, with the constraint the table lacks:

```text
loans: 1 to 4 rows have a member_id that names no member (gaps: "loans feature member parent missing rows=1").
Fix the data, then add the foreign key the table lacks: add_foreign_key :loans, :members.
```

## Never-together pairs as invariants

`rowshape absent FILE TABLE` lists pairs of features that no row of one file holds together, although each is common enough that the pair would show if the two were independent. On a file scanned from a database the tests' code filled, `tmp/seeded.json` of step 2, a pair names a rule today's code keeps without saying so:

```sh
bundle exec rowshape absent tmp/seeded.json loans --min-expected 0.7
```

```text
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never member.plan =basic + title len 2+ [digit] expected=0.8
loans never member.status =active + title len 2+ [ascii space] expected=0.8
loans never renewals in + title len 2+ [ascii] expected=0.8
```

`lost true + returned_at set` is a rule: today's code never returns a lost loan. A rule like that is a candidate for a database constraint (`CHECK (NOT (lost AND returned_at IS NOT NULL))`) or a narrower type (one `state` column in place of `lost` and `returned_at`). Before you propose one, scan the copy and run `gaps`: here production holds one lost loan that was returned, the `candidate pair` line above, so the constraint would refuse a row production has.

A pair can be absent by chance. `expected=` is the number of rows that would hold the pair if the two features were independent, and below 5 it is weak: the other three lines above are five loans that happen not to meet. `--min-expected` is that least number (default 5). Two features that read one column are never paired, and neither are two features that read one foreign key, such as a parent `present` and its key `nil`. A pair of `rule ok` and a class the validations refuse is absent by construction, not by a rule of the data. The pairs that the same two sets of rows hold are one line with `echoes=N`, and `absent --all` prints each.

## What the month brought

Two scans of production, the newer as the first file, are a drift report: the difference lines say what the code declares now that it did not, and the gaps are the shapes production holds now and did not then.

```sh
bundle exec rowshape gaps tmp/prod-now.json tmp/prod.json
```

On the library app one month on, where today's code made a gold member with a nickname and a loan:

```text
loans.member.plan listed +gold only in PROD
members.plan listed +gold only in PROD
members.fines_cents max 9000 in PROD, 5000 in TEST
members column nickname only in PROD
loans candidate pair lost false + renewals min rows=1 echoes=3
loans row rule=ok {"member_id":1,"title":"aa","renewals":0,"lost":false,"borrowed_at":"2000-01-01T00:00:00Z","returned_at":null,"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z"} parents={"member":{"plan":"gold","status":"active"}}
members candidate pair loans count 1 + name len 2+ [ascii] rows=1 echoes=1
members row rule=ok {"name":"aa","plan":"gold","status":"active","fines_cents":1,"preferences":{"a":null},"created_at":"2000-01-01T00:00:00Z","updated_at":"2000-01-01T00:00:00Z","deleted_at":null,"nickname":"aa"} children={"loans":"1"}
```

The gaps are the new member and its loan, shapes the tests may not make yet: run step 2 and step 3 against them. A row whose class moved only because the code changed, such as the gold member older code left, now `=gold` and `ok`, is no gap. A gap here that no deploy explains is a row something other than the code wrote: an import, a console, a manual fix. Report it as step 6 says.

## Before you tighten a rule

The second use. A change adds a validation, a NOT NULL, a unique index, a check, or a foreign key, or tightens one. Before it ships, count the rows production holds that it turns wrong, and say in the change what it turns wrong on purpose. Each side of the change reads the same copy with its own code, in a process of its own. Its schema is the one its test database holds, so prepare that database on each side first:

```sh
git switch main && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out tmp/base.json
git switch stricter-members && bin/rails db:test:prepare
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape verdicts Member Loan Hold --out tmp/head.json
bundle exec rowshape compare tmp/base.json tmp/head.json
```

`--schema-from NAME` reads the schema from another environment of `config/database.yml`, `--schema-from URL` from a database by its URL, and `--no-schema` from none, which counts the uniqueness validators alone. `verdicts` takes the scan's `--all`, `--table`, `--except`, `--from`, `--to`, `--resume`, `--pause`, and `--counts hidden`, and `merge` adds up its parts. On the library app, with the stricter rules of `test/fixtures/library/stricter.rb` on the second side (a member must have preferences, owes at most 200, and has a name no other member has in any case; a loan whose renewals are below zero reads as renewed none before it is checked; a member holds one item at a time; and a schema with a NOT NULL on preferences, unique indexes on a member's name and a hold's member, a check of renewals, and a foreign key from a loan to its member):

```text
wrote tmp/base.json
wrote tmp/base.json.rows
holds rows=7 shapes=1
loans rows=7 shapes=2
members rows=6 shapes=5
```

```text
wrote tmp/head.json
wrote tmp/head.json.rows
holds rows=7 shapes=1
loans rows=7 shapes=1
members rows=6 shapes=5
```

```text
holds unique member_id: 0 -> 1-4
holds uniqueness member_id: 0 -> 1-4
loans check renewals_in_range: 0 -> 1-4
loans error renewals:greater_than_or_equal_to: 1-4 -> 0
loans foreign key member_id: 0 -> 1-4
members error preferences:blank: 0 -> 2-8
members uniqueness name: 0 -> not counted (type)
members.preferences not null: 0 -> 1-4
```

`compare` prints only what the change moves, and exits 1 when it moves anything. Read each line:

- `<table> error <error>: <before> -> <after>` counts the rows whose verdict holds that error, `attribute:error` as the side's validations report it, or `raised Class`. An error that comes from 0 is rows the new rule rejects: each fails `save` the next time the code saves it, such as when a person edits the member. A row keeps its old errors when it gains one, so one rule of the change is one line, whatever else its rows break. A row wrong the same way on both sides is no line: it is not this change's doing.
- An error's count adds up the verdicts that hold it, as the file writes them, so two verdicts of `1-4` are `2-8`. The file writes no count per error, because one would give back a verdict's count under 5 by a subtraction. A change that moves fewer rows than the range can hide is no line: `members error fines_cents:less_than_or_equal_to` is 1-4 before and 2-8 after, which can be one count. When the rows behind a line matter, read `tmp/head.json.rows`.
- `--combinations` prints the verdicts too, `<table> rule <verdict>`, each the rows with exactly that set of errors. A row whose verdict changes leaves one of those lines and joins another, so use them to see which rows break which rules together, not to count what a rule does.
- A verdict follows `before_validation`: the stricter `Loan` reads renewals below zero as 0, so that loan is `ok` after the change. Nothing is written; the copy still holds -1.
- Every other line is a constraint, counted by one SQL query on the rows as stored: a uniqueness validator (`members uniqueness name`), or a NOT NULL, unique index, check, or foreign key the side's schema declares and the copy lacks. A constraint of the schema that comes from 0 is rows the migration that adds it fails on, unless the migration adds it without validating; a uniqueness validator that comes from 0 is rows the code finds taken the next time it saves them. Here the loan of -1 renewals is `ok` to the code and still breaks `loans check renewals_in_range`: the callback never wrote the 0.
- `not counted (reason)` is a constraint SQL cannot count: `type` here, because the stricter `Member` normalizes the name before the validator compares it. Never read it as 0. Count those rows in a console on the copy, or say in the change that they are not counted and why.
- A count is what the files write: `1-4` is 1 to 4 rows, and `>0` is a count the file hid. Two values that can be the same count are no line, so a count that moves inside 1 to 4 does not show.

Then decide each line, as in step 4:

- Rows the change means to reject or move: declare them in the change (below).
- Rows a new constraint refuses that the change did not mean to touch, such as the hold of a member who holds two items here: fix the data first, in a migration of its own, report it as step 6 says, or narrow the constraint. A constraint whose migration would fail on production must not ship as it is.
- Rows the code will refuse to save: decide what the code does with each when a person next edits it. Plant one in a failing test, as step 5 says, when today's code must handle it.

The keys of the rows whose verdict is not ok are in `tmp/head.json.rows`, one line of JSON each, so a person can find them in the copy. A row that breaks a constraint alone is not there: the query counts rows and names none.

```text
{"table":"members","id":2,"verdict":"name:blank"}
{"table":"members","id":3,"verdict":"fines_cents:less_than_or_equal_to,preferences:blank"}
{"table":"members","id":4,"verdict":"name:too_long"}
{"table":"members","id":5,"verdict":"fines_cents:less_than_or_equal_to,plan:inclusion,preferences:blank"}
```

A key can be a value of a row, such as an email that is a key: the file stays on the machine that holds the copy, as the checkpoint does. The file of verdicts has the shape file's grammar: run `rowshape audit tmp/head.json` and show it to the owner of the data before it leaves.

Write what the change means to do in its description, as a Markdown table, one row per target as `compare` prints it, with the observation `x_row_invalid` for an error and `x_constraint_broken` for a constraint. Declare one error per rule the change adds or tightens, before you run `compare`: what else its rows break does not matter. Write a count only where it cannot move; the copy changes every day, so write a range such as `1-4`, `>0`, or `any`:

```text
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

Save it as `tmp/declared.md` and check it against the files:

```sh
bundle exec rowshape compare tmp/base.json tmp/head.json --declared tmp/declared.md
```

```text
holds unique member_id: 0 -> 1-4
holds uniqueness member_id: 0 -> 1-4
mismatch loans foreign key member_id: 0 -> 1-4, declared 0 -> 0
6 declared
```

A line as `compare` prints it is a difference no row declares, a `mismatch` line is a declaration the files do not meet, and the last line counts the declarations met. Both exit 1. Here the table missed the member who holds two items, and said every loan has its member. Do not change the table only to make it pass: each line is a fact about production that a person decides. Once the holds are a data fix the change also ships, and the loan with no member is reported, the table passes with the foreign key's row changed and the holds' rows added:

```text
| loans foreign key member_id | x_constraint_broken | 0 | >0 |
| holds unique member_id | x_constraint_broken | 0 | >0 |
| holds uniqueness member_id | x_constraint_broken | 0 | >0 |
```

```text
9 declared
```

It exits 0, so a check can run it on every change. A row may name a verdict, the line of `--combinations`, and a verdict no row declares is printed only with `--combinations`. A tool that reads declarations of its own reads `compare --json`, one line of JSON per difference.

## What the shape file holds

- Each table's columns as the code declares them (kind, bounds, length limit, listed values), and each shape with its count. A count under 5 is written as 1, because a rare shape can point at one person. Where even a count of 5 or more may not leave the copy, scan with `--counts hidden`: every count is 1, and the file says which shapes the copy holds, not how many rows hold each. `gaps` then prints no `rows=`, so a report of a data fix says "rows hold" and no number; `absent` refuses such a file.
- No value from the database, with two exceptions: the values of a string or integer column that an enum or an inclusion validator lists, which the code already holds, of the table's own columns and of a parent's state columns alike, and the top-level keys of a JSON column named with `--keys TABLE.COLUMN`.
- `--keys` is opt-in, and the owner of the data decides it. In one app a JSON column's keys are names the code writes (`language`, `newsletter`); in another they are people's data, such as a map keyed by email. The file records the choice as the column's `"keys":true`.
- `--except NAME` leaves out what the owner of the data names: a table, `members`; a column, `members.name`; an association, `members.loans` or `loans.member`; or a parent's state column, `loans.member.plan`. It is in no shape and its name is not in the file, and every feature that reads it goes with it: its orders with other times, a parent or a child count read through it, and the rule's errors on it. A name that names nothing stops the scan before any row is read, `no table, column, or association members.nmae to leave out of members, loans`. Scan the tests' side with the same `--except`. A row line from such a file has no value of the column, so give it one in the test when the column is `NOT NULL` with no default.

```sh
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --except members.name --except loans.member.plan --out tmp/prod.json
```

```text
wrote tmp/prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```
- Every string of the file is a word of rowshape's own, a name the code declares, or one of the two exceptions above, and every command refuses a file that holds anything else, with the table, the feature, and the text: `tmp/edited.json: members plan has no class "Mei Tanaka"`. `rowshape audit FILE` lists the names, the listed values, and the JSON keys, grouped and counted, with no app and no database. Show its output to the owner of the data before the file leaves the machine that holds the copy: the grammar cannot tell a list the code builds from the database at boot, such as `inclusion: {in: Plan.pluck(:name)}`, from one written in the code, nor a JSON key that is a person's from one that is a name.

```sh
bundle exec rowshape audit tmp/prod.json   # scanned with --keys members.preferences
```

```text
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

- The file from a company's database stays where that database's rules say. Read it before it leaves the machine that holds the copy, and commit it only when the owner of the data agrees. A `row` line holds no value from the database, so a test that holds one needs no shape file.
- `rowshape results` prints each row's features with its id. Ids point at real rows, so its output stays on the machine that holds the copy, and so does the `FILE.rows` that `rowshape verdicts` writes beside its file.

## What rowshape does not see

- A value inside a class. Two names of the same length and kinds of character are one class, so a bug that needs one exact value is not found.
- What an encrypted or a serialized column holds. An attribute the model `encrypts` is `nil` or `set`, and its class needs no key; without the app's keys, the rule of each row that holds one is `raised ActiveRecord::Encryption::Errors::Configuration`. A `serialize`d or `store` column is the class of the text its coder wrote. A row built from a shape holds `0` or text such as `aa` there, which the model cannot read back, so set such an attribute through the model where the test reads it.
- Rows across tables, beyond how many children a row has through each `has_many` and `has_one`, and what its parent is through each `belongs_to`: there, hidden from the code, or missing, and the parent's state columns. What the children hold, the parent's other columns, a grandparent, and the children of a `through:` or polymorphic (`as:`) association are not read. Name a parent column the code reads as a state with `--parents TABLE.ASSOCIATION.COLUMN`.
- Three features at once. The cover holds every pair; draw from `census.counts.keys` for a bug that needs three.
- The error of a parent the code cannot see. A parent that a default scope hides is `hidden`, but the rule leaves out the error a required `belongs_to` gives on it, as it leaves out every error that reads another row. A default scope that reads the request, such as the current tenant, is read in the scan's process, where no request is set: if it then hides every row, every parent through it is `hidden`.
- Even parts of `--all`. `--from` and `--to` bound every table at the same keys, so one part can read every small table and a range of the large one. Scan the largest table in ranges of its own, and the other tables as one more part.
- The rule, the children, and the parents of a table with no model, which `--table` reads as the database declares its columns; a table with no primary key, which no scan reads; a column of a kind it does not know (a float, a binary: only `nil` or `set`); and rows the scan was not pointed at.
