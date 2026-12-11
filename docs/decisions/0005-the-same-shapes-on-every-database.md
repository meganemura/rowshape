# 5. The same shapes on every database

## Context

A production copy is most often Postgres or MySQL, and every test of rowshape ran on SQLite. Since the scan reads each row as the driver hands it over (`0003-read-each-row-of-a-copy-once.md`), what each driver hands over decides the class: text or a `Time`, `1` or `true`, a JSON string or a parsed value, a value or an error. A copy must give the same shape file whichever database holds it, or a gap between a Postgres production and SQLite tests is a gap between drivers, not between rows.

## Decision

**The core stays blind to the database, and the source hands it what it can read.** Every fix is in `lib/rowshape/source/active_record.rb`. The core already reads a time from text, a `Time`, or a `Date`, a boolean from `1`, `true`, or `"t"`, and JSON from text or a parsed value, so a difference matters only where a driver loses what the database holds or a type reads as the wrong kind.

- **On MySQL, a time column is selected as the text the server holds** (`CAST(... AS CHAR)`, `Source::ActiveRecord::TEXT_TIMES`). MySQL holds the zero date and dates with a zero month or day, which servers before 5.7 wrote by default. mysql2 hands the zero date over as `nil`, which reads as NULL, and raises `Mysql2::Error` on a zero month, which stopped the scan. SQLite holds the same rows as text, which reads as `not time`. Every read of a copy goes through this select: the scan's pages, `plant`'s read back, and `each_result`, which now pages through `each_batch` with records, as `find_in_batches` did. Every other column, and every other adapter, reads as before.
- **A Postgres array column is `other`.** It reports the type of its items, so an integer array read as an integer column and gave `not integer` for every row.
- **`plant` resets Postgres's sequence after a row that names its id**, as ActiveRecord's fixtures do. A planted id did not move the sequence, so the next row without one took id 1, where SQLite and MySQL give 41 after a planted 40, and a row the test made later could take the planted id.

**The tests run on all three by one switch.** `ROWSHAPE_DATABASE` (sqlite, postgres, mysql) and `ROWSHAPE_DATABASE_URL` are read in `Library::DATABASES`, in the library fixture, and nowhere else. The fixture's schema is the same DSL on each. Rows that not every database holds are one table, `Library::SOME_DATABASES`, and column types only one has are another, `Library::SOME_TYPES`; the tests read them and branch on nothing else. `test/fixtures/library/expected.json` is the copy's shape file, written on SQLite, and each database's CI job holds its own scan to it byte for byte.

MySQL in the tests runs with its server's default `sql_mode` and the strict mode ActiveRecord adds, so it refuses text in an integer column as Postgres does, but without `NO_ZERO_DATE` and `NO_ZERO_IN_DATE`, so the tests can make the zero dates a copy holds.

## Measurement

`bench/drivers.rb` plants a row of every column type through `Rowshape.plant` and prints, for each column, what ActiveRecord's own read of the row hands over (as a find reads it), what the scan reads, and the class. ActiveRecord 8.1.4.1, sqlite3 2.10.2, pg 1.7.0, mysql2 0.5.7. SQLite 3.54.1 and Postgres 16.16 on Linux with Ruby 3.3.6; Postgres 16.16 again, MySQL 8.4.11, and MariaDB 12.3.4 (the `lts` image) on CI's service containers with Ruby 4.0.6, where the Postgres table was the same line for line. MariaDB runs through mysql2 with the MySQL switch, `ROWSHAPE_DATABASE=mysql`. Where a find and the scan differ, the cell gives both.

| Column, value | SQLite | Postgres | MySQL | MariaDB | Class on each |
| --- | --- | --- | --- | --- | --- |
| `string`, `"Aki "` | String | String | String | String | `len 2+ [ascii] pad` |
| `integer` 7, `bigint` 2^40 | Integer | Integer | Integer | Integer | `2+` |
| `boolean` true, false | Integer 1, 0 | true, false | Integer 1, 0 | Integer 1, 0 | `true`, `false` |
| `datetime` 10:00:00.5 | String `2026-11-02 10:00:00.500000` | Time, UTC | find: Time, UTC; scan: String `2026-11-02 10:00:00.500000` | as MySQL | `set` |
| `date` | String `2026-11-02` | String `2026-11-02` | find: Date; scan: String `2026-11-02` | as MySQL | `set` |
| `time` 10:00:01 | String `2000-01-01 10:00:01` | String `10:00:01` | find: Time 2000-01-01, UTC; scan: String `10:00:01` | as MySQL | `set` |
| `decimal` 1.50 | Float | BigDecimal | BigDecimal | BigDecimal | `set` (other) |
| `float` | Float | Float | Float | Float | `set` (other) |
| `binary` | String, its bytes | String `\x00ff61`, escaped | String, its bytes | String, its bytes | `set` (other) |
| `json` `{"b": 1, "a": [...]}` | String as written | String as written | String, keys reordered | String as written, from a `longtext` column | `object 2+`; on MariaDB where the model declares the attribute `json`, and `len 2+ [ascii digit space]` where it does not |
| `json` `"ja"` | String | String | String | String | `string`, on MariaDB as above |
| the zero date | String `0000-00-00 00:00:00` | refused | find: nil; scan: String `0000-00-00 00:00:00.000000` | as MySQL | `not time` |
| a zero month, `2026-00-10` | String | refused | find: raises `Mysql2::Error`; scan: String | as MySQL | `not time` |
| `x` in an integer or a datetime | String `x` | refused | refused | refused | `not integer`, `not time` |
| `jsonb` (Postgres only) | | String, keys reordered | | | `object 2+` |
| `timestamptz` (Postgres only) | | Time, UTC | | | `set` |
| integer array (Postgres only) | | String `{1,2}` | | | `set` (other); was `not integer` |
| `uuid` (Postgres only) | | String | | | `set` (other) |
| NULL, any column | nil | nil | nil | nil | `nil` |

Before the MySQL change the scan read what a find reads: the zero date as `nil`, and the zero month stopped it at `Mysql2::Error: Invalid date in field`. Postgres's `infinity` and `-infinity` come over as text, and BC times as a `Time`, so they read as `not time` and `set`, as SQLite's text does.

The rest of the table needed no change. A time as text or as a `Time` gives the same instant, so the same class and the same orders. Booleans as `1` or `true` read alike. A JSON object's keys come over in another order from `jsonb` and MySQL, and a class with keys sorts them. Decimal, float, binary, and uuid are `other`, which reads only whether a value is there.

MariaDB keeps a `json` column as `longtext` with a check that the text is JSON, and ActiveRecord reads its type as text, so the scan read it as a string column and `Rowshape.plant` wrote a document as Ruby's text of a Hash, which the check refused: 103 of the suite's 185 tests ended in that error on MariaDB at first. An app on MariaDB declares such an attribute `json`, or its own code reads a string. So the source reads a string or text column whose model's attribute type is `json` as a JSON column, for the scan and for `plant`, and the library app declares `members.preferences` so (`Source::ActiveRecord.json?`).

The library copy's shape file, with the keys of `members.preferences` kept, was the same byte for byte on the four databases, and so were the gap lines and rows of `test/library_test.rb` and `test/cli_test.rb`. The children counts, the pages read by the last id, and `while_preventing_writes`, which refused the write of an `after_find` callback, held on each.

## Rejected

- **Turning mysql2's casting off for the scan's query** (`query_options[:cast] = false`). It hands over every column as text, ids and booleans too, so every value the core and the rule's records see would differ from what a find hands over, and it changes the state of a client the app shares for the length of the query. The cast of the time columns alone changes nothing else.
- **A query through the driver, around ActiveRecord.** It loses ActiveRecord's log, its lock on the connection, and the check of `while_preventing_writes`.
- **Selecting every database's times as text.** Postgres hands over every time it can hold as a `Time`, and a cast to `CHAR` there is one character long. SQLite's times are already what it holds.
- **Giving the test databases MySQL 8's full default `sql_mode`.** It refuses the zero date, so the tests could not make a row a copy of an older server holds.

## Not measured

- Trilogy, ActiveRecord's other MySQL adapter. `TEXT_TIMES` names it because its server holds the same dates, but no run here used it.
- MySQL 8.0 and earlier, MariaDB other than 12.3.4, and Postgres other than 16.16.
- A host app that sets `PostgreSQLAdapter.decode_dates`, whose date columns come over as `Date`. The core reads a `Date`, but no run here set it.
- The speed of a scan on Postgres or MySQL. `bench/scan.rb` times SQLite only; a database across a network adds a round trip for each page of 1,000 rows.

## Consequences

- A scan of a MySQL copy reads the zero date and dates with a zero month or day as `not time`, as the README says, and no longer stops at the first of the latter.
- `rowshape results` reads a row with the classes the scan gives it, on MySQL too.
- An integer array of Postgres reads as `other`. A shape file of such a column scanned before holds `not integer` for it, which no longer matches, so scan again.
- CI runs the suite and `bench/drivers.rb` on Postgres, MySQL, and MariaDB, so the table above can be read again from any run's log.
- A JSON column of a MariaDB app whose model does not declare the attribute `json` reads as a string column, with the classes of its length and characters, as the app's own code reads it.
