# 11. A sample is chosen by key, and named first

## Context

`0003-read-each-row-of-a-copy-once.md` refused sampling: a shape that one row in a million holds is the point of a scan. A copy of hundreds of millions of rows still takes hours to read whole, and a person who meets such a table first wants its common shapes, and how long the whole scan will take, in minutes. A sample answers that and nothing else, so it has to be one the person asks for by name, and one that every reader of the file sees.

## Decision

**`--sample N` reads 1 row in N, chosen by a digest of the row's key**: a row is in the sample when the first 8 bytes of the SHA-256 of its key's values, as text joined by a null byte, read as an unsigned number, leave 0 divided by N. A choice by key, not by the place of a row in the scan, takes the same rows in every key range, after a resume, and on every database, where an id is the same number. So the sampled parts of a table merge into the sample of the whole, as whole parts do (`0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md`). A digest, not the key modulo N, which takes the same place in every run of N rows that a job wrote together, and nothing random, so no seed to keep.

**The rows outside the sample are read and dropped before anything else is done with them**: no record is built and no rule runs for them. The database still reads every row of each page; the time a sample saves is the classes and the rule, which are most of a scan (`0003`).

**The file says so on the table, first**: `"sample": N` is the first line of the table's entry, and a table read whole has no such line, so the file of a whole scan is as it was. `scan` and `merge` print `sample=1/N` beside the table's rows. `gaps` prints a line for each sampled table of either file before anything else, `members sample 1/2 in prod.json: a shape few rows hold can be missing`. A sample on the tests' side misses shapes the tests make, and `gaps` then names a shape the tests do make.

**A merge refuses a sample and a whole table, or samples of two sizes**, as it refuses two tables of other columns: their counts are of different things.

## When a sample is the wrong tool

A shape that k rows hold is missing from a sample of 1 in N with a chance of `(1 - 1/N)^k`, about `e^(-k/N)`. A shape of one row is missing from a sample of 1 in 100 99 times in 100, and a shape of 1,000 rows is there almost always. The rows an older version left are most often few, so a sample shows the shapes the tests already make and misses the ones rowshape is for. On the library app, a sample of 1 in 2 kept 4 of the 11 rows, and its `gaps` printed 9 of the 16 feature and pair lines of the whole copy's: no padded name, no unlisted plan, no lost loan that was returned. Read every row, in parts and merged if need be, before you decide that production holds no row of a shape.

## Consequences

- The sample's choice of rows is held by `test/parts_test.rb`: the same ids, 1 to 12, in samples of 1 in 2 and 1 in 3, and the sampled ranges of the property in `0010` merge into the sample of the whole, which holds no shape the whole table does not, and no more rows of one.
- Measured on the library copy of 800,000 rows that `bench/scan.rb` reads, with the rule and the children, 3 runs each in turn: the whole scan took 28.9 s (28.7 to 29.3), and a sample of 1 in 100 took 3.3 s (3.3 to 3.4), for 7,948 rows and 336 of the 1,017 shapes. The database still reads every row; the classes and the rule of the rows left out are what the sample saves.
- A sample of 1 in 1 is refused, because a file says "every row" by naming no sample.
- The counts of a sample are the rows it read, not an estimate of the table's: a reader who wants the table's rows multiplies by N, and a count of 1 in a sample still stands for 1 to 4 sampled rows.
