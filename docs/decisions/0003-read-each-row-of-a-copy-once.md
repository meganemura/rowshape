# 3. Read each row of a copy once

## Context

`rowshape scan` reads every row of a production copy, and a real copy holds millions of rows. Before this change it read 5,200 to 6,500 rows a second on the benchmark copy below: about half an hour for 10 million rows, with nothing on the screen until the end.

A vernier profile of the scan without the rule, on a copy a tenth the size of the benchmark copy, put its time here:

- Half in reading times. Each time was read twice, once for its class and once for its orders, and `Date._parse` alone was a third of the scan.
- A tenth in building a record for each row, through `find_in_batches`, and in reading its values back with `attributes_before_type_cast`. A scan without the rule asks a record nothing else.
- A tenth in a `Shape` per row, hashed as a list of `Feature`s, to count it.
- 7 in 100 in finding the kind of each character of a string, one character at a time.

## Decision

**A row is read once, as the driver hands it over.** `Source::ActiveRecord.each_batch` reads pages of 1,000 rows in id order, by the last id it read, without the default scope, with writes refused, as `find_in_batches` did. It builds the record of each row only when the scan reads the rule, and then as it reads the row, as a find does, so a callback that runs on a find runs where it ran before.

**Each time is read once.** `Features::Columns` reads a row's times once, for their classes and for their orders. A time as ActiveRecord writes it, `2026-12-02 10:00:00.000001` with no offset, is read by its positions and handed to `Time.utc` as `Date._parse` would hand it, so the two agree on every such text: `Time.utc` rolls the 30th of February over to the 1st of March and refuses a 13th month, whichever path called it. `test/kinds_test.rb` holds the two readings equal on drawn texts. Any other text still goes to `Date._parse`.

**A string finds each kind of character with one pattern.** The kinds share no character, so a string holds a kind when that kind's pattern matches anywhere in it. `test/kinds_test.rb` holds the result to the kind of each character.

**A row is counted by its classes.** A feature function names its features once and gives each row only their classes. The scan counts rows by their list of classes and makes one `Shape` for each list, after the last row.

No change may alter a shape file. `bench/scan.rb` checks every file it writes against the digests recorded at 6f7f60c, before this change.

## Measurement

`bench/scan.rb --base 6f7f60c` runs `rowshape scan Member Loan` on a library copy of 200,000 members and 600,000 loans, about 1 in 100 of them a row an older version left, seed 1. It runs each of the four combinations of the rule and the children 5 times, the revision before this change and this one in turn, so both see the same noise. The time includes loading the app, 0.5 to 0.9 seconds. Ruby 3.3.6, ActiveRecord 8.1.4.1, SQLite 3.54.1 on a local file, Linux on 4 CPUs of a shared virtual machine.

| Combination | Rows a second before, median (range) | After | Seconds before, median | After |
| --- | --- | --- | --- | --- |
| rule, children | 5,238 (4,644 to 5,616) | 22,788 (19,367 to 23,214) | 152.7 | 35.1 |
| rule, no children | 5,355 (4,542 to 5,498) | 22,747 (21,537 to 23,735) | 149.4 | 35.2 |
| no rule, children | 6,476 (5,823 to 7,017) | 66,141 (54,111 to 73,088) | 123.5 | 12.1 |
| no rule, no children | 6,215 (5,740 to 7,428) | 65,106 (54,401 to 77,638) | 128.7 | 12.3 |

Every run wrote the recorded shape file, byte for byte. At these rates, 10 million rows take about 7 minutes with the rule and under 3 without it.

Memory did not grow with the rows read. The process's own memory at exit was 51 to 57 MB after and 60 to 68 MB before, and in a scan without the rule the Ruby heap held about 184,000 live slots from the 100,000th loan to the 600,000th. The peak, 160 to 166 MB after and 169 to 177 MB before, also counts the pages of the database file that SQLite maps into memory: ActiveRecord sets `mmap_size` to 128 MB, and the mapped pages grow with the rows read until the map is full.

## What limits it now

A vernier profile of this version on the benchmark copy:

- With the rule, the app's own validations take 55 in 100 of the scan, the classes of the columns 25, and reading the pages 5. The rule runs every validation on every row, the ones that query included, and that cost belongs to the app.
- Without the rule, the classes of the columns take 55 in 100: 27 reading times and 18 the classes of the other columns. Reading the pages from SQLite takes about 14.

A rate on another app depends on its columns, its validations, and its database. A database across a network adds a round trip for each page of 1,000 rows.

## Rejected

- **Larger pages.** Pages of 5,000 and 20,000 rows took 12.2 to 14.6 seconds without the rule or the children, against 9.5 to 10.7 for pages of 1,000, and 37.5 to 44.6 with both, against 31.7 to 32.4, and they held more memory (3 runs each).
- **`Time.new(text, in: "UTC")`.** It read a time in 0.67 microseconds, against 1.2 for the positions and 8.4 for `Date._parse`, and gives the same instant. But on Ruby 3.3.6 the time it gives for `2000-02-30` still answers 30 to `day` and 2 to `month`, where `Time.utc` gives the 1st of March, and the times the scan reads also go to `plant`. The positions handed to `Time.utc` keep one behavior for both, and the parse is a part of the 27 in 100 that reading times takes now.
- **Keeping the rule's verdict for rows with the same values.** A validation can read another table or the clock, so the same values do not prove the same verdict. It would have to be a choice the person makes, held to the scan without it by a property, and the rule's cost here did not ask for it yet.
- **Sampling.** A shape that one row in a million holds is the point of the scan.

## Consequences

- A feature function gives `names` and `classes` besides `call`. A further function gives all three.
- A scan without the rule builds no record, so a callback that runs when a record is read, such as `after_find`, does not run. With the rule, it runs as it did.
- `rowshape results` still reads records through `each_result`. It gains from the time read, not from the rest.
- `rowshape scan` prints the table, the rows read, and the rows per second to stderr at most once a second, when stderr is a terminal or with `--progress`. A scan keeps no place to resume from: it holds only counts, and one that stops runs again from the start.
