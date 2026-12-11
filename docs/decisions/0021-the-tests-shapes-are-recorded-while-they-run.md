# 21. The tests' shapes are recorded while the tests run

## Context

`gaps` compares production with a file of what today's code makes. Until now that file came from a scan of a database the code filled: the test database with its fixtures, or one the seeds made. Most Rails suites make their rows in each test, through factories or the app's own commands, and roll them back when the test ends. A scan after the suite finds the fixtures alone, and `gaps` then names as missing every shape the tests make. On the library app, the first example's `members feature name empty` stays a gap even after a test plants that member.

## Decision

**`require "rowshape/recorder"` records the shapes of the rows each test makes, before its transaction rolls back.** `Rowshape::Recorder.new(like: "tmp/prod.json", out: "tmp/test.json")` has three calls, and the suite makes them from its own hooks, so the recorder knows no test framework:

- `watch` subscribes to `sql.active_record` and notes the table each INSERT, REPLACE, or UPDATE names, so a row made by `insert_all` or by SQL a test runs by hand counts as one made through a model. The statement is read for its table alone.
- `record`, as each test ends, reads each table written since the last record whole, through the scan's own census, and each table whose features read one of them: a loan added changes its member's `loans count`, and a member updated changes its loans' `member.status`. A test database holds the fixtures and one test's rows, so the read is small. The first record reads every table, so the fixtures count where no test writes their table. In a Rails app, `teardown` callbacks run before the fixtures' transaction rolls back, and so do RSpec's `after` hooks.
- `write`, at the end, writes the file. In a parallel worker it writes the worker's part beside the file; in the suite's own process it adds the parts to what it recorded, writes the file, and deletes the parts. So one call goes in `parallelize_teardown` and in `Minitest.after_run`. A part is named by the suite's process, so a part a stopped run left is not added to the next run's file.

**`like:` takes the switches, the JSON keys, and the parent columns from production's file, and the models from its tables.** A file of the tests scanned with other switches is refused by `gaps`; one with other keys or parent columns is a difference line of every class they touch. Taking them from the file means a forgotten option cannot do either. The file names tables and not the models its scan read, so where several models read one table, the recorder takes the one Rails names after it: `Member` for `members`, not an admin's `Admin::Member` that sorts first and lists no plan. The first model by name, as `--all` takes, gave the library's tests a members table with no listed values when another test file had defined such a model; recording model names in the file would change its layout for a choice `models:` can make. The file does not say what a scan left out either, so `except:` is given as the scan was.

**A row is counted again by each test that reads its table, so the counts of a recorded file are not counts of rows.** A shape is there, at least once, or it is not, and that is all `gaps` asks of the TEST side. The README and the skill say so.

**On the library app's suite of 300 small tests, each of which makes a member and a loan, the recorder cost 2.3 to 2.7 ms a test** over three runs of `bench/recorder.rb`, each the median of 5 runs, on SQLite on a shared 4-CPU machine at a load average under 1: in the last, the tests took 0.51 s without it and 1.28 s with it. With two workers it cost 1.0 to 1.3 ms a test. The cost grows with the rows of the tables a test writes, since each is read whole: a suite whose seeds fill a table of 10,000 rows reads them at every test that writes it. That was not measured.

## Rejected

- **Scanning the test database after the suite.** It holds the fixtures alone.
- **Committing the test transaction, or turning transactional tests off.** It changes what the tests do, and leaves rows one test made for the next.
- **Reading every table at every test.** It needs no statement read, but costs each test the read of tables it never touched; the statements say which tables a test wrote.
- **Recording each row as it is written, from the statement.** A statement holds values, not shapes, and the shape of a row needs its children, its parent, and the rule, which only a read of the row as the code sees it gives.
- **Writing every count of the recorded file as 1 (`counts: :hidden`).** It would say plainly that the counts are not row counts, and `absent` would refuse the file. But a merge of the parts and `rows` read the counts as any file's, and the person who chose to hide production's counts chose it for production: the recorder takes the counts switch from `like:`, as the other switches. `absent` on a recorded file runs, and weighs each pair by counts that are not row counts; the README and the skill say to run it on a file scanned from a database.
- **Counting each row once, by its key.** The recorder could keep the keys of the rows it has counted, in memory, and count a fixture once however many tests read it. On SQLite a rolled-back row's key is used again by the next row (a member made and rolled back twice got key 7 both times), so the rows of two tests that share a key and a shape would count once, and on Postgres, where a sequence does not roll back, the same two rows would count twice. The counts would be row counts on one database and not on another; `gaps` needs a shape at least once, and that needs no key.
- **A Minitest plugin or an RSpec extension.** Either would tie the gem to a framework and its versions; three calls from the suite's own hooks work in both.

## Consequences

- `test/fixtures/library/suite/` is the library app's own suite: `app_helper.rb` is what a Rails app's test helper holds, `test_helper.rb` adds the README's lines, and `library_test.rb` makes rows through the models, `insert_all`, SQL, and `Rowshape.plant`. `test/recorder_test.rb` runs it alone and with two workers, and holds `gaps` against production to its exact lines.
- `bench/recorder.rb` times a suite of small tests with and without the recorder.
- The RSpec lines in the README and the skill were not run: the development bundle has no RSpec.
