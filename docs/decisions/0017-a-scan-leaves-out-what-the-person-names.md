# 17. A scan leaves out what the person names, and every feature that reads it

## Context

The shape file holds classes, not values, but a class still says something. The length of a name says whether it is one letter, and the scripts of a column of free text say which languages its people write in. A team that lets the file leave the copy may decide that a column, or a whole table, says too much, or that the file has no reason to describe it. Before this change the only way to keep a column out of the file was to edit the file by hand after the scan, and a name left anywhere else in it, such as the column's orders with other times or a parent state read from it, stayed.

## Decision

**`--except NAME` (`except:`) takes a table, `members`; a column, `members.name`; an association, `members.loans` for a child count or `loans.member` for a parent; or a parent's state column, `loans.member.plan`.** What it names is in no shape, and its name is not in the file.

**A feature that reads what is left out goes with it**, because its class is made from it, and its name would put the name back:

- a column's orders with the other times;
- a parent whose association, foreign key, type column, or table is left out;
- a child count whose association, child table, or child's foreign key is left out;
- a parent's state, by its own name or by its column in the parent's table;
- the rule's errors on the column. The rule names only the table's columns, so a row whose only error is on a column left out is `ok`. The validations still run on the whole record: the app's own code reads the value, and nothing of it leaves.

**A table left out is not read at all.** One the copy lacks is then no error, and with `--all` the person can leave out a table that cannot be read as well as one that must not be.

**A name that names nothing is refused before any row is read**: `no table, column, or association members.nmae to leave out of members, loans`. A misspelt name would leave the column in, and the person would believe it out. A name counts when the code names it: a table a model reads, a column of that table, an association, and the tables and columns at the other end of each association, so a parent's state column can be left out by its column in the parent's table while only the child is scanned. A name of a column the scan does not read, such as a column of a parent that is no state, is accepted and changes nothing.

**The file does not record what was left out.** Recording it would put the names in the file. A merge of parts that left out other names is refused by what differs in a table's declarations (`members differs: columns ...`), and so is a place a scan kept (`the place of a scan of other columns`), because both already compare the columns, children, and parents.

## Rejected

- **A list of columns to keep.** A new column would then stay out until someone added it, which is safe, but a team reads a short list of what it left out more easily than a long one of what it kept, and the file itself lists every column that stays.
- **Leaving out only the column, and keeping the features that read it.** `borrowed_at <=> returned_at` names `returned_at`, and a parent state `member.plan` is the plan column of members by another name.
- **Recording the names left out, so `gaps` can say why a column is missing.** The person chose not to let the names leave; `gaps` names the difference between two files by what each holds.
- **Refusing a name of a column the scan does not read.** It names something real, and the person who leaves out `members.deleted_at` while scanning only loans means "never", which is what happens.

## Consequences

- A row built from such a file has no value of the column. Rowshape.plant writes the row as given, so a column that is `NOT NULL` with no default needs a value from the test, as any column the shape does not hold.
- `test/except_test.rb` holds each name and what goes with it, the refusal, and the refusals of `merge` and a kept place. `test/cli_test.rb` runs `--except` on the library app.
