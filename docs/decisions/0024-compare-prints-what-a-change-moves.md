# 24. compare prints what a change moves, and checks it against what the change declares

## Context

Two files of verdicts, one by the code before a change and one by the code after it, on the same copy ([0023](0023-a-change-of-the-rules-is-counted-on-the-copy.md)), hold a count for each verdict of each table and for each constraint. The person who reviews the change wants what the change does to production, not what production already holds: a row wrong in the same way on both sides is not the change's doing.

A count in a file is not always a number. A count under 5 is written as 1, and a file of `--counts hidden` writes every count as 1, so a 1 stands for 1 to 4 rows in one file and for any count but 0 in the other. A constraint SQL cannot count has a reason and no count.

A change can mean to turn rows wrong: a tighter bound with a data fix that ships beside it, or a NOT NULL on a column production still leaves empty in a few rows the team knows of. Earlier work on the same question read the expected differences from a Markdown table in the change's description, `| Target | Observation | Before | After |`, with the observations `x_row_invalid` for a rule and `x_constraint_broken` for a constraint, and failed on a difference not declared and on a declared one whose numbers did not match. A company's copy changes every day, so an exact number declared on Monday fails on Tuesday.

## Decision

**A target is each verdict of a table but `ok`, `<table> rule <verdict>`, and each constraint, by its name.** `ok` is what the other verdicts leave, so a line of it would say again what they say. A target a file does not name is 0 there.

**A value is what the file writes**: `0`, an exact count of 5 or more, `1-4` for a 1 of a banded file, `>0` for a 1 of a hidden file, and `not counted (reason)`. **`compare` prints a target only where no one count can be both its value before and its value after**, or where one side has a reason and the other a count or another reason: `<target>: <before> -> <after>`, in order of target, and exits 1 when it prints one. Between two banded files that is a value written otherwise; a count that moves inside 1 to 4 does not show. Beside a hidden count, only a 0 or a reason on the other side shows, because a hidden count can be 7 too. A table either file could not read is named first and compared no further.

**`--declared FILE` reads the first table of FILE whose header is `| Target | Observation | Before | After |`**, in any case, to its last row. A target can be in backticks. A row of another observation is another tool's and is left alone, so one table in a change's description can hold both. Before and After are a count, a range `N-M`, `>N`, or `any`. **A declaration is met where some count is both the files' value and the declared one**, the same rule `compare` uses between two files; `any` is the one value a reason meets. `compare` prints each difference no row declares as it does without `--declared`, a `mismatch` line for each declaration the files do not meet, with both values, and `N declared`, the declarations met. It exits 1 for a difference not declared and for a mismatch, and 0 otherwise, so a check can run it on every change. A target declared twice, a value of no form, a row of other than four cells, a target the files observe otherwise, and a file with no such table are refused with the line's number.

**`compare --json` prints each difference as one line of JSON**, `{"target":..,"observation":..,"before":{"min":..,"max":..},"after":..}`, with `"max":null` for a hidden count and `{"not_counted":"type"}` for a reason, and each table not read as `{"table":..,"unread":..,"file":..}`. It is the stable seam for a tool that keeps its declarations in a format of its own; the Markdown table is the reader rowshape carries.

**Files that are not files of verdicts are refused**, and so are files that sample a table unlike: a scan's file holds other shapes, and a count of a sample is not a count of the table.

## Rejected

- **Printing every target with both values.** The person reviews what the change moves; the rows wrong on both sides are the subject of `gaps`, not of a change.
- **Comparing values as written text only.** Between a banded file and a hidden one every count above 0 would differ, and a check would fail for the flag, not for the change.
- **Refusing files whose counts differ.** A base scanned last week with hidden counts and a head scanned today with banded ones still say when a verdict came or went.
- **Reading the declarations from a file of rowshape's own format only.** A change's description is where a reviewer reads what the change means to do; a table there is read by people and by `compare` alike. `--json` serves every other format.
- **Exact numbers only in the declarations.** The copy changes every day; a range, `>0`, or `any` declares what the team means and stays true.

## Consequences

- `test/compare_test.rb` holds that a head equal to the base gives no difference for any rows, banded or hidden, as a property; that a value is compared as the file writes it, across banded and hidden files; when a declared value meets a value; and how the declarations are read and refused. `test/verdicts_cli_test.rb` runs `compare`, `--json`, and `--declared` on the library app's two sides with exact lines.
- [0027](0027-compare-prints-each-error.md) changes the lines of the rule: `compare` prints one line per error, `<table> error <error>`, whose value adds up the verdicts that hold it, and a verdict, `<table> rule <verdict>`, only with `--combinations`.
