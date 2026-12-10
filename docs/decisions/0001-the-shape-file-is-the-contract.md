# 1. The shape file is the contract

## Context

A production database holds rows that today's code would not make: rows an older version wrote, manual fixes, imports. A test suite holds only the rows today's code makes, so a bug that needs an old row never shows in it.

The rows themselves cannot go to the tests. They hold people's data, and the test process has no production database to read them from. What can go is how each row is shaped.

A first version passed ActiveRecord models from stage to stage: the scan, the cover, the smallest rows, and the report all read the models. It could not run in a test process, and nothing that crossed from the copy to the tests was written down where a person could review it.

## Decision

**The shape file is the only thing that crosses from the copy to the tests.** `rowshape scan` runs in the app, against the copy, with writes refused. It writes JSON: each table's columns, as the code declares them, the associations whose children it counts, and each shape with its count. Everything after the scan reads that file and nothing else: the cover, the smallest rows, the hegeltest generator, and the gaps. These are pure functions over `Data` objects, and they run in a test process with no database.

The layout is stable: tables, columns, and shapes in one order, and one column or shape per line, so a diff of two scans reads as what changed. A count under 5 is written as 1. A rare shape can point at one person, and the count adds nothing to "rare".

**A class holds a value only where the code lists the values, or where a person declares them names.** A column's value is read as a class: `nil`, `set`, `<min`, `len 2+ [ascii] pad`, and so on. The value itself is a class only for a string column whose values an enum or an inclusion validator lists, because those values are already in the code. A count of distinct values never makes a value a class: a table of six members has six distinct names, and that rule would put six names in the file.

The second exception is the keys of a JSON object. Keys are names the code writes in one app (`language`, `newsletter`) and people's data in another (a map keyed by email), and nothing in the code tells the two apart. So a JSON class holds no key by default, and keeps an object's top-level keys only for a column a person names when they run the scan (`--keys members.preferences`). The file records that choice on the column, as `"keys":true`, so a reader of the file sees why keys are there and who chose it. An object of more than 12 keys gives `object 13+ keys` and no key, because that many keys make a map more often than a record.

**The cover holds pairs, not whole shapes.** `Census#cover` is the fewest shapes that hold every pair of features the copy holds, chosen greedily with a fixed tie-break. A gap is a feature that only the copy holds (certain), or a pair of features that both sides hold but only the copy holds together (a candidate). Whole shapes grow with every column, and a test suite cannot make each one. Pairs are what a test can reach. On a seeded copy of one real app, a table of 37 shapes had a pair cover of 20, and the planted old rows in all six tables showed up as single features or as pairs.

## Consequences

- The file is safe to commit after a person has read it. The only values in it are the listed ones and the keys of the columns a person named, and the README says to read the file before committing it.
- A bug that needs one value inside a class (one exact name) is not found by the smallest rows. `Rowshape::Hegel.rows` draws other values inside each class, which covers part of that. The rest needs another feature function: `Features::_Function` is the seam. `Children`, the third, counts each row's children with one grouped query per batch and added no new stage. A fourth, such as the branches a method takes on a row, adds none either.
- A bug that needs three features at once can fall outside the pair cover. `Rowshape::Hegel.rows(census, shapes: census.counts.keys)` draws from every shape the file holds.
- Counts summed from the file are lower bounds.
- A change to the layout or to the meaning of a class changes `ShapeFile::VERSION`, and `Rowshape.load` refuses a file of another version.
