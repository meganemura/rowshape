# Benchmarks

Eight instruments, run from the root of a checkout. None ships in the gem, and none needs a gem the Gemfile does not pin.

## The scan

```sh
bundle exec ruby bench/scan.rb
```

`bench/library_copy.rb` writes a library database the size of a real copy into `bench/tmp/`, once: 200,000 members and 600,000 loans by default, the kinds of row today's code makes, and about 1 in 100 a row an older version left. One member in 20 is closed and one in 40 is discarded, and the loans an older version left include loans out to a closed member and loans whose member is gone. A seed makes the same database on every machine. The file's name holds a digest of the library's schema, so a copy written for an older schema is written again rather than read. `bench/scan.rb` then runs `rowshape scan Member Loan` on it with the rule on and off and the children on and off, all with the parents, and with the parents off beside two of them: the scan as it runs by default (`rule children no-parents`) and the scan with nothing else on (`no-rule no-children no-parents`), where the parents' share of the time is the largest. It runs each combination 5 times, in turn, and prints rows per second and two measures of memory, read from `/proc` (so Linux only). `peak` is the most the process held (`VmHWM`). It counts the pages of the database file that SQLite maps into memory, up to the 128 MB ActiveRecord asks for, so it grows with the rows read until the map is full, and the kernel can drop those pages. `anon` is the memory the process holds of its own at exit (`RssAnon`): the Ruby heap and what it allocated.

It checks the work as it times it. Each run must exit 0 and read every row, and each combination must write the same shape file, byte for byte, as the scan that `bench/shapes.sha256` recorded for the same database. A run that fails one of these is counted as failed, and the script exits 1.

- `--members N --loans N --seed N` choose another database. `bench/shapes.sha256` records only the default one.
- `--runs N` changes the number of runs. `--only "no-rule no-children parents"` runs one combination, and can be given more than once.
- `--base REV` unpacks the `lib/` and `exe/` of a git revision into `bench/tmp/` and runs it too, run for run in turn with this checkout, so both see the same noise. Its shape files must be the same as this checkout's.
- `--record` writes the digests of this checkout's shape files into `bench/shapes.sha256`. Record only from a revision whose files you trust.

The time includes loading the app and ActiveRecord, as a person waits for it. The script times that part alone, on a database with no rows, and prints it as `boot`.

## What keeping a place costs

```sh
bundle exec ruby bench/checkpoint.rb
```

Times the scan of the scan benchmark's database with no checkpoint, with a place kept at most once a second for each table (the default of `--resume`), and with a place kept after every batch, in turn, in one process, and prints the median of each against the first. Then it times one keep of the loans table's place alone and prints its size and its shapes. Every scan must write the same file, or the script exits 1. The rule is off by default, where a scan is fastest and a place costs the most of it; `--rule` turns it on. `--members N --loans N --seed N` and `--runs N` work as above.

## Merge

```sh
bundle exec ruby bench/merge.rb
```

The first time it runs, it scans the scan benchmark's database into `bench/tmp/`: whole, and in two halves cut with `--to` and `--from` at the middle member. Then it times `rowshape merge` of the two halves and of 100 copies of the whole file under other names, the most a part can hold, and prints the median seconds and the memory of each, as `bench/scan.rb` does. It checks the work: the merge of the halves holds every shape of the whole file and no count above the whole's, and the merge of the copies holds each count 100 times. `--files N` changes the number of copies; `--members N --loans N --seed N` and `--runs N` work as above.

## The generator

```sh
bundle exec ruby bench/property.rb
```

Runs the README's failing property on the library app's copy, once per seed (1 to 10 by default), each derandomized, and prints how many times hegeltest ran the body, the run that failed first, the seconds until hegeltest reported the failure, and the drawn values of the report. `--property initial` runs the README's first property, which builds its generator inside the body. `--seeds 1..5` and `--base REV` work as above. The number of runs is the same on every machine for a seed; only the seconds vary.

## What the recorder costs a suite

```sh
bundle exec ruby bench/recorder.rb
```

Writes a suite of 300 small tests into `bench/tmp/recorder/`, each of which makes a member and a loan and rolls them back, twice: once over the library suite's `app_helper.rb` alone, and once over its `test_helper.rb`, which adds the README's recorder lines. It scans a library copy into the `prod.json` the recorder's `like:` reads, then runs the two suites in turn, 5 times each, and prints the median seconds of the whole run, as a person waits for it, and of the tests alone, as Minitest reports them, and the cost of each test. It checks the work: each run must pass every test, the run without the recorder must write no file, and the file of the run with it must hold a shape of members that the test database, which holds the seeds alone once the tests roll back, does not. `--tests N` and `--runs N` change the size, and `--workers N` runs the suites with Rails's parallel workers, a database each.

On SQLite, on a shared 4-CPU machine at a load average under 1:

```
300 tests, 1 worker(s), median of 5 runs, on ruby 3.3.6 and sqlite
without  wall 1.14s  tests 0.51s
with     wall 1.85s  tests 1.28s
cost     0.77s of tests, 2.7 ms a test
```

Three runs of it gave 2.3 to 2.7 ms a test, and two runs with `--workers 2` gave 1.0 to 1.3 ms. The cost grows with the rows of each table a test writes, which the recorder reads whole; the bench's seeds are 6 members and 5 loans.

## What each driver hands the scan

```sh
ROWSHAPE_DATABASE=postgres ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 bundle exec ruby bench/drivers.rb
```

Plants rows of every column type through `Rowshape.plant` on the database the tests' switch names (SQLite without one), reads them back through `Source::ActiveRecord.each_batch` as a scan does, and prints a Markdown table: for each row and column, the value the driver handed over and the class the scan reads it as. A row the database refuses prints its error instead. CI's Postgres and MySQL jobs run it after the tests, so their logs hold the table for a database this machine may not have.

## What verdicts adds

```sh
bundle exec ruby bench/verdicts.rb
```

Runs on the scan benchmark's database, with the library's stricter rules (`test/fixtures/library/stricter.rb`) and their schema, which it writes into `bench/tmp/stricter-schema.sqlite3`. It prints three measures:

1. The rule of the stricter `Member` before and after uniqueness validators stopped querying while the rule is read: `rowshape scan Member --no-children --no-parents` on the members of a key range, by the code of `--base REV` (5cdf32d by default) and by this checkout's, in turn, with the same command on no rows timed as the boot. It runs twice: with the stricter `Member`, whose name is one of 1,588 names in the default copy, so the old query stopped at an early match, and with one more validator on `created_at`, which no two members share and no index covers, so the old query read the whole table for each member. The base's time a row is its time less its boot. The head's rows take less time than the boot varies by, so the scan of every member gives the head's. Both sides must write the same shapes.
2. Each constraint the stricter rules and schema add, counted alone on the whole copy, and a uniqueness validator SQL can count, on its own, with a scope, and with conditions.
3. `rowshape verdicts Member Loan` on the whole copy, beside `rowshape scan Member Loan --no-children --no-parents`, the scan of the rule alone.

`--part N` sets the members of the first measure (1000 by default; a tenth of them with the validator on `created_at`), and `--members N --loans N --seed N`, `--runs N`, and `--base REV` work as above. On SQLite, on a shared 4-CPU machine:

```
ruby 3.3.6, sqlite 3.54.1, 4 cpus, load 0.43 0.57 0.51
database bench/tmp/library-6ce4f866-200000-600000-1.sqlite3: 200000 members, 600000 loans, seed 1

1. the rule of the stricter Member, by the code of 5cdf32d (base) and this checkout's (head), median of 3 runs
name (shared)         1000 rows  base 1.00 s, head 0.74 s, boot 0.61 s and 0.57 s  base 0.39 ms a row  shapes the same
created_at (unique)    100 rows  base 1.92 s, head 0.61 s, boot 0.63 s and 0.54 s  base 12.88 ms a row  shapes the same
head, every member: 14.5 s, 0.072 ms a row

2. each constraint, counted alone on the whole copy
members uniqueness name                  not counted (type)        0.00 s
members.preferences not null             broken=79802              0.01 s
members unique name                      broken=199914             0.07 s
loans check renewals_in_range            broken=1306               0.06 s
loans foreign key member_id              broken=654                0.09 s
members uniqueness name                  broken=199914             0.08 s
members uniqueness name scope plan       broken=199784             0.10 s
members uniqueness name 2                broken=199913             0.30 s

3. rowshape verdicts Member Loan, beside the scan of the rule alone
verdicts   33.6 s
scan       43.1 s (--no-children --no-parents)
wrote bench/tmp/verdicts.json
wrote bench/tmp/verdicts.json.rows
loans rows=600000 shapes=3
members rows=200000 shapes=22
        {"constraint":"loans check renewals_in_range","broken":1306},
        {"constraint":"loans foreign key member_id","broken":654}
        {"constraint":"members unique name","broken":199914},
        {"constraint":"members uniqueness name","not_counted":"type"},
        {"constraint":"members.preferences not null","broken":79802}
```

An earlier run gave 0.55 ms a row before for the name and 18.6 ms with `created_at`, and two earlier runs of the third measure gave 30.2 and 36.2 seconds for `verdicts` beside 40.5 and 42.7 for the scan, which classes each column where a file of verdicts does not.

## The loop on a billing database

```sh
ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 bundle exec ruby bench/billing/generate.rb --database billing_copy --scale 1
cd bench/billing
ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 bundle exec ruby loop.rb --database billing_copy --dir ../tmp/billing --budget 540
```

`bench/billing/` is an invented subscription-billing service on Postgres, with the parts of an old Rails database and ten million line items at `--scale 1`, and the rows older code left in it, each kind counted by `bench/billing/answer_key.rb`. `loop.rb` runs the whole loop of the skill on it as processes of the `rowshape` command: the scan in four parts at once and merged beside one whole scan, the audit, the suite with the recorder, `gaps` graded against the answer key, the rows planted in `bench/billing/test/planted/`, `verdicts` and `compare` of a stricter version of the code, and the scan with each feature on and off. It keeps what it ran in the folder `--dir` names, so a run stopped at `--budget` seconds goes on where it was when the same command runs again. [bench/billing/README.md](billing/README.md) holds its numbers and what it found.

## Where the time goes

A profile slows the work it measures, so keep its numbers out of a report. [vernier](https://github.com/jhawthorn/vernier) samples the wall time of the scan. Install it outside the bundle and load it by path:

```sh
gem install --no-document vernier
copy="$(bundle exec ruby -r./bench/library_copy -e 'print LibraryCopy.path(File.expand_path("bench/tmp"), members: 200_000, loans: 600_000, seed: 1)')"
cd test/fixtures/library
LIBRARY_DATABASE="$copy" bundle exec ruby -I"$(dirname "$(gem which vernier)")" \
  "$(gem contents vernier | grep 'exe/vernier$')" run --output /tmp/scan.vernier.json -- \
  ruby ../../../exe/rowshape scan Member Loan --out /tmp/prod.json --no-rule
```

Open the JSON in the Firefox Profiler, or sum it by frame.
