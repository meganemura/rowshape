# 15. Parents in a scan of parts, of keys, and of tables that fail

## Context

Two changes were made side by side from one commit. One reads what a row's parent is through each `belongs_to` (`0008-a-rows-parent-is-a-feature.md`). The other reads a large copy in parts and merges them, pages by any primary key, reads every model and tables with no model, names a table it cannot read, and keeps a scan's place (`0009-page-by-the-primary-key-and-read-a-table-in-parts.md` to `0014-a-scan-keeps-its-place-beside-the-file.md`). Each was decided without the other. This record decides where they meet.

## Decision

**The shape file is version 5.** Version 4 named each table's parents. The other change added a table's sample, the entry of a table that was not read, the list of an inheritance column, and the kind of an encrypted column, on top of version 2. A file of either is refused, and a reader of version 5 reads both changes.

**A part, a sample, and a merge read a row's parents as one scan does.** A batch's parents are found in the parent's whole table, not in the part the scan reads, so a loan of a range finds a member outside it, and the ranges of a table merge into the file of one scan with its parents. `merge` refuses files that read a table's parents differently, as it refuses other columns: a file scanned with `--no-parents`, `loans differs: parents member in prod-1.json, none in orphans.json`, or with another `--parents`, `loans differs: parent member columns plan, status in prod-1.json, plan, status, deleted_at in deleted.json`. Their shapes hold other features, so their counts do not add up.

**A scan's place names the parents it read.** A place kept with `--no-parents` or another `--parents` held other features, and was refused as such. A place kept before the code listed another status of the parent held the same features, of other classes, and was taken. The place now holds each parent as the file writes it, with its state columns as the parent's table declares them, and is refused as `the place of a scan of other parents`.

## Consequences

- `test/parts_test.rb` holds the merge property with parents on: loans of a member who is active, closed and discarded, or gone, scanned in ranges and samples, merge into the file of one scan wherever no count is banded. It holds the refusals too.
- `test/resume_test.rb` holds the refusal of a place of other parents, and its property stops and resumes scans of loans, cards, and holds, each with its parents.
