# Scan large databases and manage files

[rowshape](../../README.md)

## Other commands

```
usage: rowshape scan [MODEL...] [--all] [--table NAME]... --out FILE [--no-rule] [--no-children] [--no-parents]
                     [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]... [--except NAME]... [--counts hidden]
                     [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
       rowshape verdicts [MODEL...] [--all] [--table NAME]... --out FILE [--schema-from NAME] [--no-schema] [--except NAME]... [--counts hidden]
                         [--progress] [--from KEY] [--to KEY] [--sample N] [--batch N] [--resume] [--pause MS]
       rowshape compare BASE_FILE HEAD_FILE [--combinations] [--declared FILE | --json]
       rowshape merge FILE... --out FILE
       rowshape audit FILE
       rowshape rows FILE TABLE
       rowshape gaps PROD_FILE TEST_FILE [TABLE...] [--summary] [--all] [--decided FILE]
       rowshape absent FILE TABLE [--min-expected N] [--all]
       rowshape results MODEL... [--no-rule] [--no-children] [--no-parents] [--keys TABLE.COLUMN]... [--parents TABLE.ASSOCIATION.COLUMN]...
```

`absent` lists pairs of features that never occur together in one file, although both are common enough that they would if they were independent. Such a pair is often a rule the code keeps without saying so, and a test can ask whether the code depends on it. Two features that read a common column are never paired, so an order of `returned_at` and `returned_at nil`, impossible by construction, is not listed, and neither is a parent `present` with its key `nil`. `--min-expected` is the least count the pair would have if the two features were independent (default 5). From the library's `test.json`:

```
$ rowshape absent test.json loans --min-expected 0.7
loans never borrowed_at <=> updated_at before + renewals max expected=0.8 echoes=1
loans never lost true + returned_at set expected=0.8 echoes=3
loans never member.plan =basic + title len 2+ [digit] expected=0.8
loans never member.status =active + title len 2+ [ascii space] expected=0.8
loans never renewals in + title len 2+ [ascii] expected=0.8
```

Pairs whose two features the same two sets of rows hold are one line, as in `gaps`. `echoes=3` says that three more pairs name the same two sets of rows: here, a lost loan is never returned, and each order of the returned time says it again. The one loan with `renewals max` is also the one with `title len 2+ [ja]`, so the first line's pair with the title is an echo too. The two pairs of a member's state and a title are five loans that happen not to meet. `absent --all` prints each pair on a line of its own.

`results` prints one JSON line per row, `{"table":..., "id":..., "key":[...]}`, with the row's features as the key, to find the rows of a gap line or of a shape in the copy. The id of a row whose key is several columns is an array of its values. It holds row ids, so keep its output on the machine that holds the copy. To count the rows a change of the rules turns wrong, run `verdicts` on each side and `compare` (see "Before you tighten a rule").

`--no-rule` leaves out the `rule` feature, so the scan does not run the validations. `--no-children` leaves out the child counts, so the scan does not query the child tables. `--no-parents` leaves out the parents, so the scan does not query the parent tables. `--counts hidden` writes every count as 1: the summary prints `shapes=` alone, `gaps` prints no `rows=`, `rows` prints no `"count"`, and `absent`, which weighs each pair by how many rows hold its features, refuses the file, `prod.json hides its counts, and absent weighs each pair by them` ([docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md](../../docs/decisions/0016-the-file-names-its-switches-and-can-hide-its-counts.md)). `--progress` prints a line to stderr at most once a second, `members rows=100000 rows/s=16182`: the table, the rows read from it so far, and the rows per second since its scan began. The scan prints it without `--progress` when stderr is a terminal. `--resume` keeps the scan's place, so a scan that stops goes on from it (see "A large copy"). On a library copy of 800,000 rows, on a shared 4-CPU machine, the scan read 19,288 rows a second with the rule and 47,916 with no rule and no children: about 9 minutes for 10 million rows with the rule, half of it the app's own validations, and under 4 minutes without it ([docs/decisions/0003-read-each-row-of-a-copy-once.md](../../docs/decisions/0003-read-each-row-of-a-copy-once.md)). The parents of its 600,000 loans took 600 queries and 5 to 6 seconds of that: `--no-parents` read 22,771 rows a second with the rule and 68,786 with no rule and no children ([docs/decisions/0008-a-rows-parent-is-a-feature.md](../../docs/decisions/0008-a-rows-parent-is-a-feature.md)).

## A large copy

A copy of a real service holds hundreds of tables, and some of them hold hundreds of millions of rows. rowshape reads such a copy in parts and merges the files.

### Every table

`--all` reads every model of the app, after any models named: each table once, a table of several classes by its base class, in order of name. A Rails app is loaded whole first, so a model no code has named yet is there. `--table NAME` reads a table the code has no model of, through a model the scan makes: its columns as the database declares them, a column whose name ends in `_id` as a reference, and no rule, no children, and no parents, which only code declares.

A table that cannot be read does not stop the scan. Its error goes to stderr at once, the summary and the file name the table with the class of its error, and the other tables are read and written. The command exits 1 at the end. The file holds nothing else of such a table: not the rows read before the error, which would read as the whole table, and not the error's message, which a database can fill with values of rows. The library app's catalog holds a table with no primary key, `visits`, a model whose table the copy lacks, `reviews`, and a table that older code wrote and no model reads, `legacy_fines`:

```
$ rowshape scan --all --table legacy_fines --out prod.json
reviews: ActiveRecord::StatementInvalid: Could not find table 'reviews'
visits: Rowshape::Error: visits has no primary key, and a scan pages by it
wrote prod.json
cards rows=6 shapes=5
holds rows=7 shapes=7
items rows=5 shapes=5
legacy_fines rows=2 shapes=2
loans rows=7 shapes=7
members rows=6 shapes=6
reviews error ActiveRecord::StatementInvalid
visits error Rowshape::Error
```

`gaps` names a table either file could not read before anything else, `visits error Rowshape::Error in prod.json: its rows were not read`, prints no gap of it, and exits 1, because its gaps are not known. `rows` and `absent` refuse it, and `merge` keeps it unread when any file could not read it. A table whose parent's table cannot be read is not read either, and is named with the error that reading the parent raised. The copy lacks the parent's table, not the rows its keys name, so a parent `missing` on every row would be a gap that production does not have. Arguments a table cannot take, a `--keys` column that is no JSON column or a bound its integer key cannot read, stop the scan before any row is read.

### Keys and parts

The scan reads a table in pages of its primary key, in key order. The key can be a number, a string such as a uuid, or a key of several columns, which the scan pages by in column order. The key is no column of a shape, because every row has one. A table with no primary key is refused with its name, `visits has no primary key, and a scan pages by it`: a page by any other column can skip a row or read it twice.

`--from KEY` and `--to KEY` read only the rows whose key is from `--from`, included, up to `--to`, left out. Either end can stay open. Ranges laid end to end, such as `--to 4` and `--from 4`, read every row once. A key of several columns is bounded by its first column. A bound of an integer key must be an integer. A bound bounds the key of every table the scan reads, and one a key's type cannot hold, such as a number under a uuid key, stops the scan before any row is read, `api_tokens.id holds uuid keys, and 100 is none`: leave such a table out of the ranged parts with `--except` and scan it in a run of its own. `--batch N` sets the rows each query reads, 1000 by default.

```
$ rowshape scan Member Loan --to 4 --out prod-1.json
wrote prod-1.json
loans rows=3 shapes=3
members rows=3 shapes=3
```

### Merge

`rowshape merge FILE... --out FILE` adds up the counts of each table of the files into one file. Ranges of one table, shards, tenants' databases, and the rows added since an earlier scan are all parts of one copy: scan each, then merge.

```
$ rowshape scan Member Loan --from 4 --out prod-2.json
$ rowshape merge prod-1.json prod-2.json --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

Here `prod.json` is the file of one scan of the copy, byte for byte. A count in a file is a lower bound, because a count under 5 is written as 1, and a merge adds the counts the files hold. So a merged count never says that more rows hold a shape than do, and never passes the count one scan writes. It is that count wherever no part holds the shape 2 to 4 times ([docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md](../../docs/decisions/0010-merge-adds-counts-and-a-banded-count-stays-a-lower-bound.md)).

Files of other switches do not add up, and `merge` refuses them with the switch: `scan differs: rule true in prod-1.json, false in bare.json` for a file scanned with `--no-rule`, and the same for `--no-children`, `--no-parents`, and `--counts hidden`. Files that describe a table differently, read by other code, with other `--keys`, or with other parent columns, do not add up either, and `merge` refuses them with the table: `members differs: column preferences keys false in prod-1.json, true in keyed.json`, or `loans differs: parent member columns plan, status in prod-1.json, plan, status, deleted_at in deleted.json` for a file scanned with `--parents loans.member.deleted_at`. A part reads each row's parent in the parent's whole table, so a loan of one range finds its member in another, and the parts merge into the file of one scan with its parents ([docs/decisions/0015-parents-in-a-scan-of-parts.md](../../docs/decisions/0015-parents-in-a-scan-of-parts.md)). A file says nothing of the range it read, so keep the ranges laid end to end: two files of overlapping ranges count the rows they share twice.

### Stop, and go on

`--resume` keeps the scan's place in a folder beside the file, `prod.json.checkpoint`: for each table, the key of the last row read, the rows read, whether the table is done, and the count of each set of classes so far. A table's place is written whole under another name and renamed over the last one, at most once a second and when the table is done, so a scan stopped at any moment, by Ctrl-C, a kill, or a lost connection, leaves a place it reached. Run the same command again: a table that is done is not read again, and a table begun is read from the row after the last key kept. Ctrl-C stops the scan with exit code 130 and says so:

```
$ rowshape scan Member Loan --resume --batch 1 --pause 500 --out prod.json
stopped: run the same command to go on from prod.json.checkpoint
$ rowshape scan Member Loan --resume --out prod.json
wrote prod.json
loans rows=7 shapes=7
members rows=6 shapes=6
```

The file is the file of one scan that never stopped. When it is written with every table read, the folder is deleted. A table that could not be read keeps its place, so the next run with `--resume` reads that table alone. A table no run can read, such as one the copy lacks, keeps the folder, with its exact counts, beside the file: leave that table out with `--except`. A scan without `--resume` refuses to start beside a kept place, `prod.json.checkpoint holds the place of a scan that stopped: run with --resume to go on from it, or delete it to scan again`, so a forgotten flag does not read hours of rows again. A place kept by a scan of other features, columns, parents, or rows, such as one with `--no-rule`, `--no-parents`, another `--parents`, or another `--from`, is refused by what differs. A parent's state columns are as the parent's table declares them, so a place kept before the code listed another status is refused too. Go on only against the same copy: a place says nothing of which copy it read.

The folder holds what a shape file does not: the exact counts, and the key of the last row read, which can be a value of a row, such as a code or an email that is a key. Keep it on the machine that holds the copy. Keeping a place costs little: on the library copy of 800,000 rows with the rule off, a place of the loans table, 369 shapes, is 40 kB and takes 0.46 ms to keep, and a place kept after every batch of 1,000 rows was 0.3% of the scan, within the noise. At the same cost per shape, a table of 12,000 shapes would take a batch's time to keep a place, so a place is kept once a second ([docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md](../../docs/decisions/0014-a-scan-keeps-its-place-beside-the-file.md)).

`--pause MS` waits MS milliseconds after each batch, so a scan of a replica leaves room for the queries of others. `--batch N` sets the rows each query reads.

### A sample, and when it is the wrong tool

`--sample N` reads 1 row in N, chosen by a digest of its key, so every range, every resumed scan, and every database take the same rows, and the sampled parts of a table merge. The scan drops the other rows as it reads each page, before it works out their classes or runs their validations. The file says `"sample": N` first on each such table, `scan` and `merge` print `sample=1/N`, and `gaps` names each sampled table of either file before anything else:

```
$ rowshape scan Member Loan --sample 2 --out prod-sample.json
wrote prod-sample.json
loans rows=3 shapes=3 sample=1/2
members rows=2 shapes=2 sample=1/2
$ rowshape gaps prod-sample.json test.json
loans sample 1/2 in prod-sample.json: a shape few rows hold can be missing
members sample 1/2 in prod-sample.json: a shape few rows hold can be missing
loans feature borrowed_at <=> returned_at after rows=1 echoes=2
...
```

A sample is for a first look at a table too large to read soon: its common shapes, and how long the whole scan will take. It is the wrong tool for what rowshape is for. The rows an older version left are most often few, and a shape that k rows hold is missing from a sample of 1 in N with a chance of about e^(-k/N): a shape of one row is missing from a sample of 1 in 100 99 times in 100. Above, the sample kept 5 of the 13 rows, and `gaps` printed 5 of the 12 feature and pair lines of the whole copy's: no padded name, no unlisted plan, and no lost loan that was returned. On the library copy of 800,000 rows that `bench/scan.rb` reads, a sample of 1 in 100 took 3.3 seconds where the whole scan took 28.9, and held 336 of its 1,017 shapes. A sample on the tests' side makes `gaps` name shapes the tests do make. Read every row, in parts and merged if need be, before you decide that production holds no row of a shape ([docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md](../../docs/decisions/0011-a-sample-is-chosen-by-key-and-named-first.md)).

---

[Japanese](README.ja.md)
