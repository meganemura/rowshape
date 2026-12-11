# 11. A scan keeps its place beside the file

## Context

`0003-read-each-row-of-a-copy-once.md` left the scan with no place to resume from: a scan held only counts, and one that stopped ran again from the start. That was minutes on the library copy of 800,000 rows. A copy of hundreds of tables and hundreds of millions of rows takes hours, and a deploy of the replica, a lost connection, or a person who needs the machine stops it long before the end. This record replaces that line of `0003`.

## Decision

**`--resume` keeps the scan's place in a folder beside the file, `FILE.checkpoint`, one file per table.** A table's place is what its counts depend on, the key of the last row read, the rows read, whether the table is done, and the count of each set of classes so far. The scan reads on from the row after the last key, in key order, as each page already does (`0006-page-by-the-primary-key-and-read-a-table-in-parts.md`), so a place needs no offset and no row read twice. One file per table, not one for the scan, because a table that is done is written once, and the place kept while a later table is read is that table's alone.

**A place is written whole under another name and renamed over the last one.** A rename within a folder replaces the file at once, so a scan stopped at any moment, by Ctrl-C, a kill, or a lost connection, leaves the place it kept before, whole. Nothing is synced to the disk: a stop of the process is what a resume is for, and a machine that loses power can leave a place that does not parse, which the next run refuses with its file named.

**A place is kept at most once a second for each table, and when the table is done.** Measured with `bench/checkpoint.rb` on the library copy of 800,000 rows, rule and children off, 5 runs each in turn on a shared 4-CPU machine at a load of 0.3 to 0.8: one keep of the loans table's place, 369 shapes, is 40,068 bytes and takes 0.46 ms, against about 15 ms for a batch of 1,000 rows. The median scan took 11.85 s with no place kept, 12.02 s with a place once a second, and 11.89 s with a place after every batch; the runs of each spread from 10.5 to 16.0 s, so the three are the same within the noise. The cost of a keep grows with the shapes of the table: at the same cost per shape, a table of 12,000 shapes takes a batch's time to keep a place, which kept after every batch would double the scan. Once a second bounds the cost to one keep a second, whatever the shapes and the batch size, and a scan that stops reads again about a second of rows.

**A place says what scan kept it, and a place of another scan is refused by what differs**: the version of rowshape, the columns and children as the code declares them, the features, and the range and sample of the rows. Its counts are of other classes or other rows, so adding to them would write a file no scan reads. The batch size is left out: it changes no count, and a person can resume with another. The copy is left out too, because nothing in a database says which restore of it this is: the README says to go on only against the same copy.

**A scan without `--resume` refuses to start beside a kept place.** A person who forgot the flag would read again for hours what the scan that stopped had read; one who means to start again deletes the folder, as the message says. The folder is deleted once the file is written with every table read. A table that could not be read (`0010-a-table-that-cannot-be-read-is-named-and-the-scan-goes-on.md`) keeps its place, so the next run reads that table alone, from where it stopped.

**The folder stays on the machine that holds the copy.** It holds exact counts, which the shape file bands, and the key of the last row read, which can be a value of a row, such as a code or an email that is a key. The README says so, as it does of `results`.

**Ctrl-C stops the scan with exit code 130** and prints `stopped`, or, under `--resume`, the command to go on with, in place of a backtrace. `--pause MS` waits after each batch, so a scan of a replica that serves the app leaves room for its queries.

## Consequences

- `test/resume_test.rb` holds the property: a scan of five tables, of a number key, several classes, a text key, and a key of two columns, whole, in a range, or sampled, at any batch size, stopped after any batch up to three times and run again on the same place, writes the file of one scan that never stopped, and reads again no more than one batch for each stop. 21 of its 30 cases stopped at least once when it was instrumented. `test/scan_cli_test.rb` interrupts a real scan with SIGINT, resumes it, and holds the refusals.
- A key whose values JSON cannot hold, such as binary that is not UTF-8, raises when its place is kept, and the command names the table as not read. No such key was tried.
- `--progress` counts the rows per second of the rows this run read, not of the rows read before it stopped.
