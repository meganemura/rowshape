# AGENTS.md

Context for agents that work in this repository.

## What this is

rowshape gives tests the shapes of rows that only a production database holds: rows older code wrote, manual fixes, imports. No real value leaves the database.
`rowshape scan` reads a production copy, inside the app, into a shape file: each row as the class of each column's value, never the value, with the order of its times and the class of its child counts, and a count per shape. Everything else reads that file alone: the gaps between production and the tests, the few shapes that cover every pair of features, the smallest row of each, and a hegeltest generator of rows inside them.
The design record is in `docs/decisions/`. Read it before you change the shape.

## Layout

- `lib/rowshape.rb` is the entry: `Rowshape.scan(models, rule:, keys:, children:, parents:, parent_columns:, progress:, from:, to:, sample:, batch:, tables:, failed:, checkpoint:, pause:, counts:, except:)`, `Rowshape.load(path)`, `Rowshape.merge(paths)`, and `Rowshape.plant(model, row)`. `lib/rowshape/cli.rb` is the `rowshape` command.
- `lib/rowshape/part.rb` holds `Part`, the rows of a table a scan reads: a key range, and a sample of 1 row in N chosen by a digest of the key (`docs/decisions/0009` to `0011`). `lib/rowshape/checkpoint.rb` holds `Checkpoint`, the place a scan with `--resume` keeps beside the file, one file per table, written whole and renamed into place (`docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md`).
- `lib/rowshape/column.rb` holds `Column` and `Table`, the columns as the code declares them.
- `lib/rowshape/kinds.rb` is the registry of column kinds. Each entry owns `classify` (a stored value to its class) and `build` (a class to a value, through a `_Choices`). `Kinds::Least` makes the smallest value, and `Rowshape::Hegel::Draws` draws one, so both stay inside the class by construction.
- `lib/rowshape/order.rb` holds the order of two times in a row, the one feature that reads two columns: `Order.features` reads it, and `Order.times` builds a shape's times in ranks, for `Least` and for `Draws` alike. `Table#time_pairs` names the pairs.
- `lib/rowshape/count.rb` holds how many children a row has through one association, one of the two features that read other rows: `Count.classify` gives `0`, `1`, or `2+`, and `Count.build` makes a number inside the class through a `_Choices`, for `Least` and for `Draws` alike. `Table#children` names the counted associations.
- `lib/rowshape/parent.rb` holds `Parent`, one `belongs_to` and what a row's parent through it is, the other feature that reads other rows: `Parent#classify` gives `n/a`, `present`, `missing`, or `unknown type`, and the class of each of the parent's state columns as the parent's own table declares it, and `Parent#build` makes the parent a shape needs through a `_Choices`, for `Least` and for `Draws` alike. `Table#parents` names them, and `Table#reads` the columns each feature reads, so `absent` pairs no two that read the same key.
- `lib/rowshape/shape.rb` holds `Feature` and `Shape`. `census.rb` holds `Census` (counts, cover, absent pairs, rows, `+` for a merge) and `Gap`. `shape_file.rb` writes and reads the JSON file, with the switches its scan ran with (`Scan`), the tables a scan could not read as `unread`, by the class of their error alone (`docs/decisions/0013-a-table-that-cannot-be-read-is-named-and-the-scan-goes-on.md`).
- `lib/rowshape/features.rb` holds the feature functions: `Columns`, `Children`, `Parents`, and `Rule`. `Children` takes its counting function from the source, and `Parents` its lookup, so neither reads a database itself. A function names its features once (`names`) and takes a batch of records to give the classes of each (`classes`), so one that reads other tables asks once per batch, and the scan counts rows by their classes. A further one is one more object with the same `names`, `classes`, and `call`.
- `lib/rowshape/source/active_record.rb` is the one code that touches ActiveRecord: it lists every model of the app (`models`, for `--all`), makes a model of a table with no model (`anonymous`, for `--table`), builds a `Table` from a model, without what `except` names and the features that read it (`names` lists what a person can name), reads the rows in pages of the primary key, of one column or several, with writes refused (`each_batch`, which builds a record only when the scan reads the rule, and on MySQL selects a time column as the text the server holds, `docs/decisions/0005-the-same-shapes-on-every-database.md`), counts a batch's children with one grouped query per association (`counter`), finds a batch's parents with one query per association, and per type for a polymorphic one (`lookup`, `docs/decisions/0008-a-rows-parent-is-a-feature.md`), and plants a row (`plant`), the one write of the gem, below the model's attribute types (`docs/decisions/0002-plant-below-the-attribute-types.md`).
- `lib/rowshape/hegel.rb` is the hegeltest adapter and the one file that requires `hegel`.
- `skills/rowshape/SKILL.md` is the skill an agent follows in an app: scan, read the gaps, decide each line, plant the row in a failing test. Its output comes from the library app.
- `bench/` holds five instruments the gem does not ship (`bench/README.md`): `bench/scan.rb` times the scan on a library copy the size of a real one and checks its shape files against `bench/shapes.sha256`, `bench/checkpoint.rb` times what keeping a scan's place costs, `bench/merge.rb` times `merge` on files of that copy, `bench/property.rb` counts the runs of a failing property over the generator, and `bench/drivers.rb` prints what the database's driver hands the scan for each type of column.
- `test/fixtures/library/` is an invented library app (members and loans) with `Library.today!` and `Library.legacy!`, the rows older code left. The README's output comes from it. `catalog.rb` adds its catalog, with `Catalog.today!` and `Catalog.legacy!`: items of several classes with a serialized column, cards with a text key and an encrypted holder and kind, holds with a key of two columns that name their member, item, and card, visits with no primary key, a `Review` model whose table the copy lacks, and `legacy_fines`, a table no model reads.

## Visibility

This repository is intended for public release.
Write all committed text in English: code, comments, docs, commit messages.
`README.ja.md` is the one Japanese file. It follows `README.md` in the same commit, in natural Japanese, one sentence per line, with no em dash.
Do not reference private tools, private repositories, or internal working documents in committed content. Examples and fixtures use the invented library app, never a real app's schema or data.

## Rules

- No runtime dependency. The scan uses the host app's ActiveRecord, and `rowshape/hegel` uses the host's hegeltest. The Gemfile pins the development versions exactly. Add a dependency only with the owner's approval, pinned exactly, at least 7 days past its release.
- No value leaves the database. A class never holds a value, with two declared exceptions: `=value` for a string or integer column whose values an enum or an inclusion validator lists, a parent's state column included, and the top-level keys of a JSON column the scan names in `keys:` (`--keys`), which the file records as the column's `keys`. A new class keeps that rule (`docs/decisions/0001-the-shape-file-is-the-contract.md`).
- A new column kind is one entry in `Kinds::ENTRIES`, with `classify` and `build` side by side. `build` makes every value through its `_Choices`, so the smallest value and the drawn ones come from the same code.
- The core (`kinds`, `order`, `count`, `parent`, `shape`, `census`, `shape_file`) is pure over `Data` and runs with no database. Only `source/active_record.rb` reads ActiveRecord.
- The shape file is the contract. A change to its layout or to the meaning of a class changes `ShapeFile::VERSION`.
- A change to `lib/` keeps `bundle exec steep check` green and regenerates `sig/generated/` in the same commit. Write `#:` and `# @rbs` types on every method and constant. `lib/rowshape/version.rb` carries none; its type is in `sig/version.rbs`. An ActiveRecord method that `lib/` starts to call goes into `sig-deps/active_record.rbs`.
- Write property tests with hegeltest wherever a property exists. Example tests assert the exact gap lines, rows, and command output. A seeded hegeltest test pins a measured count; rerun the measurement before you change its bound.
- A change to the CLI, the API, or an output line changes `skills/rowshape/SKILL.md` in the same commit. Run every command and code block in it on the library app, and paste the output a real run printed.
- Comments say why: the constraint, or the alternative that was refused. Each file starts with its responsibility.
- A release, a license choice, or a change of the repository's visibility is the owner's to run. A commit that changes `lib/rowshape/version.rb` and lands on `main` starts `.github/workflows/release.yml`; `docs/releasing.md` has the steps. Every change that a gem user can notice adds a line under `## [Unreleased]` in `CHANGELOG.md`.

## Commands

- `bundle exec bin/test` runs every test. `bundle exec bin/test test/census_test.rb` runs one file.
- `ROWSHAPE_DATABASE=postgres` or `ROWSHAPE_DATABASE=mysql` runs the tests on that database instead of SQLite, with `ROWSHAPE_DATABASE_URL` naming the server and no database, such as `postgres://postgres@127.0.0.1:5432` or `mysql2://root@127.0.0.1:3306`. The tests make the databases they need there (`rowshape_test`, `rowshape_now`, `rowshape_prod`) and their tables again for each test. `Library::DATABASES` in `test/fixtures/library/library.rb` is the one place that reads the switch. `BUNDLE_WITHOUT=databases` installs neither `pg` nor `mysql2`, which the SQLite run does not need.
- `test/fixtures/library/expected.json` is the shape file of the library copy (`Library.today!`, then `Library.legacy!`, scanned with the keys of `members.preferences` and the `deleted_at` of each loan's member), and `test/library_test.rb` holds each database's scan to it byte for byte. After a change that should change it, rewrite it on SQLite and read the diff: `bundle exec ruby -Ilib -e 'require "active_record"; require "rowshape"; require "./test/fixtures/library/library"; Library.connect(":memory:"); Library.today!; Library.legacy!; Rowshape.scan([Member, Loan], keys: ["members.preferences"], parent_columns: ["loans.member.deleted_at"]).write("test/fixtures/library/expected.json")'`.
- `bundle exec rbs-inline --output=sig/generated lib` writes `sig/generated/` from the comments in `lib/`.
- `bundle exec steep check` checks `lib/` against `sig/` and `sig-deps/`.
- `bundle exec ruby -I <checkout>/lib <checkout>/exe/rowshape scan MODEL... --out FILE`, in the root of an app, runs the command from a checkout. `test/cli_test.rb` runs it on the library app's databases.
