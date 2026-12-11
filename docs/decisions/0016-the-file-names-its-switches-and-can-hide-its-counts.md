# 16. The file names its scan's switches, and can hide its counts

## Context

A scan takes switches that change which features a shape holds: `--no-rule`, `--no-children`, and `--no-parents`. Version 5 of the file did not say which ones a scan ran with. A table that a scan with `--no-children` read had `"children": []`, which is also what a model with no `has_many` gives. Two consequences followed:

- `merge` refused a file of `--no-children` only because its table's `children` differed, and took a file of `--no-rule` with a file of the rule: no table entry names the rule, so the merged table held shapes with a rule and shapes without one, and its cover and gaps counted both.
- `gaps` between files of other switches compared features one side never read. A scan of the tests with `--no-rule` made every `rule` feature of production a gap.

A team that runs rowshape at a company needs one more switch. A count of 5 or more rows says how many people a shape is, and a team may not let even that leave the copy.

## Decision

**The file names its scan's switches once, at its top**: `"scan": {"rule":true,"children":true,"parents":true,"counts":"banded"}`. They are the person's choices, not the code's, so they are named apart from each table's declarations. A table read through `--table` has no rule, children, or parents whatever the switches say, because no code declares them.

**`merge` refuses files of other switches**, with the switch and both files: `scan differs: rule true in prod.json, false in bare.json`. Their tables hold other features, or, for `counts`, numbers that a sum would put back.

**`gaps` refuses files whose rule, children, or parents switches differ**, with the same line. Their counts may differ: `gaps` prints only PROD's counts.

**`--counts hidden` writes every count as 1.** The file then says which shapes the copy holds, not how many rows hold each. A scan and a merge keep exact counts in memory and hide them as the file is written, as they band a count under 5. A file that hides its counts says so as `"counts":"hidden"`, and every command that would print a count leaves it out: the summary of `scan` and `merge` prints `shapes=` alone, `gaps` prints no `rows=`, and `rows` prints no `"count"`. The cover still works: a count only breaks a tie between two shapes, and the tie then goes to the first shape by its features. `absent` refuses such a file, because it weighs each pair by how many rows hold its features, and with every count 1 those would be shapes. Two hidden files merge into a hidden file.

**A place kept by a scan names its counts switch**, so a scan begun with `--counts hidden` and resumed without it is refused: `the place of a scan of other counts`. The place keeps exact counts either way, so the files would differ only in what the person chose to hide, and a forgotten flag must not undo that choice.

The file is version 6.

## Rejected

- **Reading the switches from the shapes.** The rule shows in a table's shapes, but not in an empty table's, and nothing shows that a scan did not count children where the code declares none.
- **Naming the switches on each table.** Every table of one scan shares them, and `merge` and `gaps` compare files, so one place says it once.
- **Merging hidden and banded counts into a hidden file.** It is safe, but a merge that changes what a file says without being asked hides the mistake of a part scanned with the wrong switch.

## Consequences

- `test/parts_test.rb` holds the refusals of `merge`. `test/cli_test.rb` runs the commands on a hidden file of the library app, and `test/resume_test.rb` holds the refusal of a place of other counts.
- Every file of version 5 is refused: scan again.
