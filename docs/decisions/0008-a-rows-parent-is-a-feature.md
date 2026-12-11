# 8. A row's parent is a feature

## Context

A shape held a row's own columns, the order of its times, and how many children it has. Two tables can disagree in ways none of those see. An older version deleted a member and left the loans that member had out, so each such loan's `member_id` names no row. Today's `close!` refuses to close a member with a loan out, and production holds a loan out to a closed member. Each of these is a row of one table read against a row of another, and a test suite that makes its rows through today's code never makes either.

The class of the parent's state needs the parent's columns as its own table declares them. A member's `status` is listed, so its class holds the value (`=closed`), and that value is already in the code (`0001`). Its `deleted_at` is a time, whose class is only `nil` or `set`.

## Decision

**Each `belongs_to` adds the feature `<association> parent`**: `n/a` when the foreign key is NULL, `present` when it names a row, and `missing` when it names none. A polymorphic `belongs_to` reads its type column too: a type that names no model of the app is `unknown type`. The type is text a row holds, which an import can set to anything, so it is only looked up, as ActiveRecord looks it up, and the class never holds it.

**Each state column of the parent adds `<association>.<column>`**, with the class the parent's own scan gives that column, or `n/a` when the row has no parent. The state columns are the parent's listed columns and its booleans by default: a state lives in such a column, and its classes hold no value that the code does not hold. Any other column is a state only where the code makes it one, such as a `deleted_at` that a soft delete sets, so a person names it: `--parents loans.member.deleted_at`, or `parent_columns:` in Ruby. A name that is no column of a parent the scan reads is refused before any row is read, as a misspelt `--keys` is. A polymorphic parent has no state columns, because its parents are rows of more than one table.

**The parents of a batch are found with one query per association, never one per row.** A polymorphic association takes one query per type the batch names. The query reads the parent table without its default scope, as the scan reads every table, so a parent that a default scope hides behind a soft delete is `present`, with its `deleted_at` among its columns when a person names it. It keeps the association's own scope, without its order, so a parent that the scope hides is `missing`, as `loan.member` is `nil` in the code. An association that one query cannot follow is left out, as it is for children: a scope that takes the owner, and a foreign key of more than one column.

**The core stays pure.** `Rowshape::Parent` holds both directions, as a column kind does: `classify` reads what the source found, and `build` makes the parent a shape needs through a `_Choices`, at its least or drawn. `Features::Parents` takes its lookup from `Source::ActiveRecord.lookup`, and reads no database itself.

**A parent is not a value of the row.** `gaps`, `rows`, and `Rowshape::Hegel.rows` give it beside the row, as they give the child counts: `parents={"member":{"plan":"basic","status":"closed"}}`, the least value of each state column's class, or `parents={"member":"missing"}`. A test plants the parent first and then the row. For `missing`, it plants the row with a key no row has.

**No helper plants the parent.** `Rowshape.plant` writes the one row a test names. A helper that also wrote the parent would write a row the test does not show, and would choose every other column of it. The skill gives the lines a test writes instead: plant the smallest row of the parent's table from `rowshape rows`, with the state columns put in, then the row with its key on the parent.

**A foreign key that refuses the row is the finding.** Where the test database has the foreign key, a `missing` parent cannot be planted: `ActiveRecord::InvalidForeignKey`. The copy holds the row, so the key came after the row, or production does not validate it. That row is a data fix, not a test to make pass.

**`absent` never pairs two features that read the same key.** A parent `present` with its key `nil`, a `missing` parent with a state, and a state with no parent are impossible by construction. `Table#reads` names the columns each feature reads, the times of an order and the keys of a parent, and the census pairs no two that share one.

The shape file is version 4: each table names its parents, with the foreign key, the type column of a polymorphic one, and the state columns as the parent's table declares them.

## Alternatives refused

- **One query per row, or a read through the association** (`loan.member`). The scan reads millions of rows, and the association loads a record for each one and applies the default scope, which hides a soft-deleted parent.
- **Every column of the parent as a state.** A name or a time is no state until the code makes it one, and each column adds classes to every shape of the child.
- **A class of the polymorphic type's text.** It is a value of the row.
- **Building the lookup's SQL as text and reading rows as arrays**, rather than a relation read as hashes. Alone, one batch's lookup took 2.2 to 2.6 ms against 4.0. In a scan of the 600,000 loans below, the lookups of the 600 batches took 2.57 to 2.80 s against 2.56 to 2.99 s, so the saving did not show in the scan, and it was more code to keep.
- **A foreign key on the library's `loans.member_id`.** The fixture is a copy that holds an orphan, as a production database without the key does, and SQLite, Postgres, and MySQL would each refuse to make it. The skill shows the refusal with a real run on a test database that has the key.

## Consequences

- On the library app, `gaps` prints `loans feature member parent missing` and `loans candidate pair member.status =closed + returned_at nil`. It prints `member.plan n/a` and `member.status n/a` as feature lines of their own, because a feature line names one class, though the rows are the ones `member parent missing` names.
- On the benchmark copy (`bench/README.md`: 200,000 members, 600,000 loans, one member in 20 closed), on a shared 4-CPU machine, the parents of the loans took 600 queries, one per batch of 1,000, and 5 to 6 seconds of the scan, the median of 3 runs each. With the rule and the children, the scan took 41.5 s against 35.1 s with `--no-parents` (19,288 rows a second against 22,771, 15 in 100 slower). With nothing else on, it took 16.7 s against 11.6 s (47,916 against 68,786, 30 in 100 slower). Timed alone, over six runs, the lookups of the 600 batches took 2.6 to 4.0 s and the classes 0.3 to 0.9 s. The scan without the parents reads as fast as before this change: 22,788 and 65,106 rows a second were recorded in `0003` on a copy with no state columns.
- [0026](0026-a-parent-the-code-cannot-see-is-hidden.md) changes what a parent that a scope leaves out is: `hidden`, whether the parent model's default scope or the association's own scope leaves it out, and `missing` is a key that names no row at all.
- A key is matched with the parent's by its text, so a polymorphic id column of text, which can name rows of tables with integer keys and of tables with other keys, finds the parent whose key is the integer it holds.
