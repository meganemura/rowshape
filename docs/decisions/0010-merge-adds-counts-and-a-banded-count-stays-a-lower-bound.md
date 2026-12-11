# 10. A merge adds counts, and a banded count stays a lower bound

## Context

A real service keeps its rows in more than one place: shards, a database per tenant, a table too large for one scan (`0009-page-by-the-primary-key-and-read-a-table-in-parts.md`), and rows that are new since last month's scan. Each is a part of one copy. A census is a count per shape and nothing else, so the census of two parts is the census of their rows if the counts add up. That makes one operation serve every one of these cases: scan the parts, then merge the files.

The file writes a count under 5 as 1 (`0001-the-shape-file-is-the-contract.md`), so a count read back from a file is a lower bound: 1 stands for 1 to 4 rows.

## Decision

**`Census#+` adds the counts of each shape**, and `Rowshape.merge(paths)` and `rowshape merge FILE... --out FILE` add each table of the files. The cover, the pairs, the gaps, and the absent pairs are worked out from the merged counts, as from any census.

**A merge adds the counts as the files hold them, and writes the sum as any count is written.** A part's count `p` is held as `f(p)`, where `f(p)` is 1 under 5 and `p` from 5 on, so a merged count is `f(f(p1) + f(p2) + ...)`. That is:

- a lower bound of the rows, as every count in a file is: `f(p) <= p`, and `f` never decreases;
- never above the count one scan of all the parts writes, `f(p1 + p2 + ...)`;
- the same as that count when no part holds the shape 2 to 4 times, because then `f(p) = p` for each part. When no part holds any shape 2 to 4 times, the merged file is the file of one scan, byte for byte.

So a merge never says that more rows hold a shape than do, and never writes a count that one scan would have written as 1. A shape that five parts hold once each is written as 5, a count of 5 or more rows, which one scan writes as the exact number.

**Files that describe a table differently are refused**, with the table, what differs, and both files: `members differs: column preferences keys false in prod-1.json, true in keyed.json`. Two scans that read a table with other columns, other validators, other `--keys`, or other counted children gave its rows other shapes, and their counts do not add up. A file of another version is refused by its load, with its path. A table only one file holds is kept as it is.

## Measurement

`test/parts_test.rb` plants runs of the library copy's member shapes, 0 to 8 runs of 1, 2, 5, or 6 rows, cuts the table into up to 5 key ranges, at the start of a run or anywhere, and scans each range. On every one of 40 cases the ranges added in memory gave the census of one scan; through files, every merged count was the sum of the parts' floors and at most one scan's, and the merged file was one scan's byte for byte whenever no part held a shape 2 to 4 times.

## Rejected

- **Keeping the exact counts in the file for a later merge.** A count of 1 to 4 rows can point at a person, which is why the file bands it, and a file kept to be merged leaves the machine as any other does.
- **Refusing to merge banded counts.** Every file of a real copy holds counts of 1, so nothing would merge.
- **Writing a merged count under 5 that came from parts of 1 as something else.** The parts say only 1 to 4 rows each, and 1 is the one class the file has for that.

## Consequences

- Measured with `bench/merge.rb` on the files of the library copy of 800,000 rows, 5 runs each on a shared 4-CPU machine: a merge of the two halves of the copy, cut at the middle member, took 0.21 s (0.18 to 0.23), and a merge of 100 files of the whole copy, 294,116 bytes and 1,017 shapes each, took 2.02 s (1.94 to 2.25) and 39 MB at peak, about 18 ms a file. The halves held every shape of the whole; 154 of the 1,017 merged counts are below the whole's, each by its band, and none above.
- A cover chosen from merged counts can differ from one scan's cover where a tie between two shapes is broken by their counts. Every pair the copy holds is still in it.
- Ranges, shards, and tenants' databases are all one command. So are the rows added since an earlier scan, where keys only grow: a range from the first key that scan did not read, merged with its file. A row changed since then keeps the shape the earlier scan gave it.
- A part's file says nothing of the range it read: a bound is a key, and a key can be a value. Two files of overlapping ranges add up the rows they share twice; ranges laid end to end share none.
