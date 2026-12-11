# 9. Page by the primary key, and read a table in parts

## Context

The scan paged a table by the one column of its primary key. A real copy has tables keyed by a uuid or another string, tables keyed by several columns (a tenant and an id, a member and an item), and tables of hundreds of millions of rows that one scan cannot read in an evening. A table keyed by several columns, or by none, was read in its first page alone: on the library's catalog, the scan of 1,006 visits, which have no key, stopped after the first 1,000 with `KeyError: key not found: nil`, and a table of fewer rows than a page gave a file with no word that anything was wrong.

## Decision

**The scan pages by the primary key, whatever it is.** `Source::ActiveRecord.key` gives the key's columns: one, or several in order. A page is the rows after the last key read, in key order. For several columns that is the first greater, or the first equal and the second greater, and so on, built with Arel from the model's attributes, so each value is cast and quoted as any `where` casts it, on every database. The order is that of the key's columns, so a page ends wherever the last row of the page was, even inside the rows of one value of the first column.

**A table with no primary key is refused**, with its name: `visits has no primary key, and a scan pages by it`. Paging by another column, which can repeat, skips or repeats rows at the edge of a page. Paging by an offset reads the table again up to the offset for every page, so the scan of a large table grows with the square of its rows.

**Every column of the key is left out of a shape**, as the `id` was. Every row has a key, so a key's class tells no row from another.

**A part is a key range, the start included and the end left out**: `--from KEY --to KEY`, either end open, and `Rowshape.scan(models, from:, to:)`. Ranges laid end to end, `--to 1000000` then `--from 1000000`, read every row once, so a table read in ranges gives the rows of one scan. A key of several columns is bounded by its first column, so a range is a tenant or a span of tenants. A bound of an integer key must be an integer: ActiveRecord casts the word `two` to no value, and a range from no value reads no row without a word.

`--batch N` sets the rows of a page. The default stays 1,000 (`0003-read-each-row-of-a-copy-once.md`).

## Consequences

- `test/parts_test.rb` reads the members, the cards (a string key), and the holds (a key of two columns) of the library's catalog in ranges laid end to end and in pages of 1 to 4 rows, and every range reads each row once, in the order of one read of the whole table.
- A table keyed by a uuid is read in the uuid's order, which says nothing of when a row was written, so a range of uuids is a part of the table, not a span of time.
- `Rowshape.plant` writes the row it is given. A row of a shape has no key, so for a table whose database makes no key (a string or several columns), the test merges a key into the row, as it merges a reference.
- The pages of a key of several columns were measured on SQLite only. On Postgres and MySQL the condition is the same text; how each plans it on a large table was not measured.
