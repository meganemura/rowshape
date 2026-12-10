# 2. Plant a row below the attribute types

## Context

A gap line names a row that production holds and the tests never make. To show what today's code does with it, a test has to write that row into the test database, exactly as production holds it. The model cannot write it: its validations refuse an old row, and its attribute types rewrite one.

Measured on the library app, with ActiveRecord 8.1.4.1 and SQLite:

- `Member.insert!` with the name `"a "` stores `"a"`. `normalizes` decorates the attribute's type, and `insert!` serializes each value through that type. `update_columns` strips the name the same way, which is why `Library.legacy!` pads it with SQL.
- `Member.insert!` with `"x"` in `created_at` casts the value to NULL, so the NOT NULL constraint refuses a `not time` row that SQLite would hold.
- A planted row that went through `insert!` reads back as another shape: `test/plant_test.rb` drew the shape `name len 2+ [ascii] pad` and the record read back as `name len 1 [ascii]` on its first test case.

## Decision

**`Rowshape.plant(model, row)` builds the INSERT with Arel over the model's table, and the connection quotes each value.** No attribute type casts a value, so no validation, callback, `normalizes`, enum, or `serialize` runs. The values go in this way:

- A string is the text the database holds, as it is: padded, unlisted, or text that reads as no number, no time, or no JSON.
- A time, or text that reads as a time (`gaps` and `rows` print times as ISO 8601), is written as ActiveRecord writes the column's type. A date column takes the day. A query then compares the planted time with the times of the rows a test made.
- Any other value of a JSON column is the document `JSON.parse` gives, and goes in as JSON text.
- Every other value goes to the connection's `quote`.

**The database still refuses what it refuses.** A NOT NULL, a check, or a foreign key raises the error ActiveRecord raises for it (`ActiveRecord::NotNullViolation`, `CheckViolation`, `InvalidForeignKey`), not one of rowshape's. That refusal is information: either production cannot hold the row, or it holds it because the constraint came after the row.

**It invents no value.** A row of a shape holds every column but the primary key. A column the row leaves out takes the database's default, and a NOT NULL column with no default is refused. Unlike `insert!`, it fills no timestamp: a shape names the order of its times, and a time the clock picked would break it.

**It returns the record read back without the default scope**, as the scan reads a table, so an old row that the default scope hides, such as one with `deleted_at` set, still comes back.

**It is the one method of rowshape that writes.** It lives in `lib/rowshape/source/active_record.rb`, the one file that touches ActiveRecord. Where `Rails.env.production?` is true, it raises `Rowshape::InProduction` before it writes anything.

## Consequences

- `test/plant_test.rb` draws rows of every shape of the library's copy, plants each, and scans the record back: it has the shape it was drawn from, the rule's verdict included.
- A row parsed from a `gaps` or `rows` line plants the same as one from `Census#row`, so a test can hold the row as a literal and need no shape file.
- An anonymous model class over the same table was refused. It has no `normalizes`, but its attribute types are the database's types, and those cast `"x"` to NULL, as `created_at` above shows.
- On a database with strict types, such as Postgres, text in an integer column is refused by the database, as it would have been in production.
