# 27. compare prints each error of the rule, and the combinations only when asked

## Context

A verdict is the `rule` feature: `ok`, or every `attribute:error` the side's validations report on a row, sorted and joined. `compare` ([0024](0024-compare-prints-what-a-change-moves.md)) printed one line per verdict whose count moved, `<table> rule <verdict>`. A change that adds one rule to rows that already broke another moves those rows from one verdict to another: the old verdict loses them and a new one, the old errors and the new one together, gains them. One rule changed, and `compare` printed two lines, or more where the rows held several old verdicts.

The billing run of `bench/billing/` showed what that costs a team. Its declared table needed one row per combination of errors the change made, and those combinations are facts of the copy, not of the change: the team that wrote the rule could not know them before it ran `compare`, so `--declared` could only be written after the run it was meant to check.

## Decision

**A target `<table> error <error>` counts the rows whose verdict holds that one error**, for each `attribute:error` and each `raised Class`. A change that adds a rule makes one line, the new error's, and the rows that held an old error still hold it, so the old error makes none. **`compare` prints the error lines, and prints `<table> rule <verdict>` lines only with `--combinations`.** `--declared` matches a declared error or verdict alike, both observed as `x_row_invalid`, and a verdict it does not declare is printed only with `--combinations`.

**An error's value is the sum of the values of the verdicts that hold it, as the file writes them**: a verdict of 7 rows and one written as 1 in a banded file make 8 to 11 rows, and two verdicts a hidden file writes make more than 1. The file holds no count per error. The true count is inside the sum on each side, so an error whose rows a change leaves as they were is never a line, and an error line prints where no one count can be both sums, as every line of `compare` does.

## Rejected

- **Counting the rows of each error in the file of verdicts**, beside its shapes. It was the first plan, and it gives an exact count where the sum gives a range. But a verdict under the floor is written as 1 so that a rare combination of errors cannot be counted, and the count of an error, beside the counts of the other verdicts that hold it, gives it back by a subtraction: verdicts `a` of 7 rows and `a,b` of 2 rows write 7 and 1, and an error `a` of 9 rows says the 1 is 2. Writing each error's count banded keeps that leak wherever the error's count is 5 or more. Only the sum of what the file already writes keeps the floor, and that sum is what `compare` computes; a field that held it would say nothing new.
- **Keeping the verdict lines by default.** They are the lines a declared table cannot be written for before the run, and they say which rows meet which combination, which the person who reads the change asks less often than what each rule does. `--combinations` still prints them, and `FILE.rows` names each row's verdict.
- **Declaring a combination with a wildcard**, such as `members rule *preferences:blank*`. It would make the declared table a second language for a count `compare` can give as one line.

## Consequences

- The shape file does not change: the error lines read the files of verdicts that are already written. `compare` of two files of the same version prints the error lines with no new scan.
- An error's range widens with the verdicts under the floor that hold it: an error held by ten verdicts of 1 to 4 rows each is 10 to 40 rows. A change that moves fewer rows than that range can hide is no line, as a count that moves inside 1 to 4 was none before. A verdict of 5 rows or more adds its exact count.
- `test/compare_test.rb` holds, as a property over any rows on each side, banded or hidden, that the rows of each error are inside the value `compare` gives it, so an error a change leaves as it was is no line; and the lines of rows that gain an error, with and without `--combinations`. `test/verdicts_cli_test.rb` runs `compare`, `--combinations`, `--json`, and a declared table of error lines on the library app's two sides.
