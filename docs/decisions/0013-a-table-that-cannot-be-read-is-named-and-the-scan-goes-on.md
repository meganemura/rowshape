# 13. A table that cannot be read is named, and the scan goes on

## Context

A copy of a real service holds hundreds of tables. Naming the model of each one on the command line misses some, and the first table the code could not read stopped the scan: a model whose table the copy lacks raised `ActiveRecord::StatementInvalid`, and a table with no primary key was refused (`0009-page-by-the-primary-key-and-read-a-table-in-parts.md`). A scan of every table runs for hours, and an error in the last table lost the others. Some tables have no model at all: older code wrote them, and today's code no longer reads them, which makes their rows the kind rowshape is for.

## Decision

**`--all` reads every model the app defines**: `ActiveRecord::Base.descendants` after a Rails app is loaded whole, without abstract classes and classes with no name, each by its base class, one per table, in order of name. A table of several classes is read whole by its base class (`0012-a-row-is-read-as-its-own-class-and-ciphertext-is-there-or-not.md`). The join class that `has_and_belongs_to_many` builds is left out: its table has no key, and no code of the app names it. The descendants of `ApplicationRecord` were refused as the source, because an app with several databases has several abstract bases, and a gem's models, such as Active Storage's, sit under `ActiveRecord::Base` alone. The tables the connection lists were refused too: a model carries the code's declarations, which the rule, the listed values, and the children come from.

**`--table NAME` reads a table with no model, through a model the scan makes**: the columns as the database declares them, a column whose name ends in `_id` as a reference, and no rule and no children, which only code declares. The model reads no type column as a class. Finding a model by the table's name was refused: a model that exists can be named, and one that does not is no code to read.

**A table that cannot be read is named, and the scan goes on.** An error of the class `StandardError`, while the scan builds the table or reads its rows, goes to the function `failed:` names, and the table goes into the file as unread, with the class of the error. The command prints the error on stderr at once, `TABLE error CLASS` in its summary, and exits 1 after it writes the file. An interrupt is no `StandardError`, so Ctrl-C still stops the scan. Without `failed:`, `Rowshape.scan` raises as it did: a caller that scans one model wants the error.

**An unread table holds its error's class and nothing else.** The rows read before the error are dropped: counts of a part of a table read as the whole. The error's message stays on stderr, on the machine that holds the copy, because a database fills its messages with values of rows, such as the SQL and the values of a failed query. The entry is `{"error": "CLASS"}`, with no columns and no shapes, so a reader from before this change refuses the file with `key not found: "columns"`, not reads the table as empty.

**Arguments a table cannot take stop the scan before any row is read**: a `--keys` column that is no JSON column, and a bound that an integer key cannot read. They are mistakes of the person, not of one table, and every table after the first would repeat them. A `--keys` column of a table that could not be built is not refused: the table's own error says more.

**A reader of the file says so before anything else.** `gaps` names an unread table of either file on its first lines, prints no gap of it, and exits 1, because its gaps are not known. `rows` and `absent` refuse it with `TABLE was not read: CLASS`. `merge` keeps a table unread when any file could not read it, with the first file's error, for the same reason the scan drops a part.

## Consequences

- `test/every_table_test.rb` holds the isolation: a model with no table and a table with no key named and the others read, a table that fails after its first page with no counts kept, the file's entry and its reading back, the merge, the refusals before any row, the table with no model, one model per table, and the models of `--all`. `test/scan_cli_test.rb` holds the command's output on the library app with its catalog.
- `rowshape scan` with its models named no longer stops at the first table it cannot read: it writes the others and exits 1. A script that runs a scan reads the exit code, as before.
- The catalog of the library app holds one table of each kind: `visits` with no primary key, `Review` with no table, and `legacy_fines` with no model.
