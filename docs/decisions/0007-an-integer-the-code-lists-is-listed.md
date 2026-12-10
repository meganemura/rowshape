# 7. An integer the code lists is listed

## Context

A value is a class only where the code lists the values (`0001-the-shape-file-is-the-contract.md`). The scan read that list for a string column alone, so an integer enum, `enum :state, {open: 0, closed: 1}`, read as an integer of no bounds: `0`, `1`, `2+`. A row of state 7, which no name of the enum reads, was `2+` with the closed rows, and a row of state 1 was told from one of state 0 only because 0 and 1 are bands of their own. An enum of three values put two of them in one class.

The state of a parent row, which `0008` reads, is most often such a column.

## Decision

**An integer column whose values an enum or an inclusion validator lists is listed, as a string column is.** Its classes are `=value` for each listed value, `not listed`, `nil`, and `not integer` for text, which SQLite lets an import leave in an integer column.

**The class is the value the database holds**, `=1`, not the name the code reads it as, `=closed`. A string enum's class is its stored value too, `enum :plan, {basic: "b"}` gives `=b`, and a row is built with the stored value. A class of the name would need the enum's map in the file to build a row.

A boolean column stays boolean. `validates :x, inclusion: {in: [true, false]}` is how a model requires a boolean, and its two values are already its classes.

The shape file is version 3: a file of version 2 holds `0`, `1`, `2+` for such a column, which no longer means what it did.

## Consequences

- The smallest row of `not listed` holds the least integer from 0 that the list leaves out, which the database takes as an integer, where a word would be refused by Postgres and MySQL.
- `test/kinds_test.rb` draws listed integer columns with the other kinds, so the property that a built value falls back into its class holds them too.
