# 28. gaps reads one table at a time, and a feature line stands for its echoes

## Context

On the library app, `gaps` prints a screen. On the invented billing database of `bench/billing/`, 30 tables of an enterprise app, its first reading was 498 lines of features and pairs, 264 of them features, and 118 row lines after them. A team that reads that from the top meets the tables in the order of their names, and reaches the 72 lines of `line_items`, whose gaps reach the most rows, after 13 other tables; it has no way to read the gaps of one table without the others'. Two more things cost lines the team had to read and decide one by one:

- **Features that say the same of the same rows.** A loan returned before it was borrowed is `borrowed_at <=> returned_at after`, and also `returned_at <=> created_at before` and `returned_at <=> updated_at before`. A missing member is `member parent missing`, and also `member.plan n/a` and `member.status n/a`. A class that a validation refuses is the class, and also the `rule` feature. Pairs that the same rows hold were one line since `echoes=` came in; features were not.
- **Tables or columns the team does not test now.** A screen that is being rewritten, or a column a form fills, gives lines the team decides the same way, each with the same reason.

## Decision

**`gaps PROD TEST --summary` prints one line per table that has a line**, as `<table> rows=N features=F pairs=P`:

- `rows=` is the rows of production that hold any feature or pair of the table's gaps, a lower bound as each count of a file is. The tables come in the order of `rows=`, the most first, so the gaps that reach the most rows are read first. Where the file hides its counts there is no `rows=`, and the tables come in the order of their lines.
- `features=` and `pairs=` count the lines `gaps` prints for the table, and with `--all` each feature and pair.
- A table either file could not read comes first, as `<table> unread=Class`, as its error line does. `differences=`, `decided=`, `stale=`, and `sample=1/N` are added where they apply. A table with no line is not printed.

**`gaps PROD TEST TABLE...` prints the lines of the named tables alone**, with the row lines chosen for them, and exits as `gaps` does on them alone. A name that is no table of production's file, read or unread, is refused: a typo would read as a table with no gap. With `--decided`, a decided line of a table not named is neither decided nor stale, as one of a table that could not be read is.

**The features that the same shapes hold and that read a column in common are one line**, with `echoes=N`, as pairs are. A feature reads its column, an order its two times, a parent's features the key that finds the parent, and the rule the attributes its errors name; a child count, and a rule that raised, read none. The line names the feature that reads no order where one does, then a class before the rule, then the first by name, so it names the class itself, and the order with a `nil` time is an echo of the `nil`. Each group is made around that feature: the features of the same shapes that share a column with it are its echoes, and the rest make the next group. `--all` prints each feature on a line of its own.

Measured on the billing files of the run in `bench/billing/README.md`: 264 feature lines became 231. By kind, orders of two times went from 61 to 37, the rule from 18 to 15, a parent's state columns from 88 to 83, and columns' classes from 83 to 82; parents (7) and child counts (7) did not move. The pairs stayed 234 lines of 438 pairs. Every line of the run's answer key is still on its table's screen, as a line or as the echo of one: the rule of a coupon's `percent_off` is an echo of `percent_off >max`, and the order of a line item's period is an echo of `rule period_end:before_start`, the line that names the same row. The summary of the same files is 30 lines.

**How many causes the feature lines have.** Of the 231, 83 are a parent's state seen from a child table, and they are 23 facts: `tenant.tier =enterprise` alone is 24 lines, one for each table whose rows belong to a tenant, because the billing tests make an enterprise tenant and no row under one. Each of those lines is a row of its own table that no test makes, so they stay lines, and the summary is where a reader sees that 24 tables share one cause. Most of the other lines are classes and orders of a table's own columns that the billing suite of 56 tests does not make.

**A decided line that names an echo decides the line it echoes**, as a line of `gaps --all` names it, so a file of decided gaps written when each feature was a line of its own decides the same gaps, and none of its lines turns stale. `N decided` counts the lines `gaps` would print that the file decided, as before.

**A decided file takes two wildcards**: `TABLE * # reason` decides every gap line of the table, and `TABLE.COLUMN * # reason` every line whose own features read the column. It is the blunt tool, kept for a table or a column the team chose not to test, with the reason: it decides lines no one has read, and every line of that table or column the next scan finds. A wildcard decides no difference of the declarations, because a difference is the code, not the data, and one that reaches no line is stale, as a line is. The reason is required, as for a line.

The line format of `gaps`, of the decided file, and the exit codes do not change. A feature line gains `echoes=N` where it has echoes, as a pair line has.

## Rejected

- **Grouping features by the same shapes alone.** It made 221 lines of the 264, and folded facts that one row happens to hold. Every subscription of the copy holds `started_at <=> created_at same`, `subscription_events count 2+`, and `usage_records count 2+`; one line would have stood for all three, and deciding it would have decided two facts no one read. A legacy table that no test writes holds `account_id set`, `amount_cents 2+`, and `tenant_id set` in every row, three classes the tests must each make. The column a group shares is what makes two features one fact.
- **One line for a parent's fact across the tables that see it**, such as `tenant.tier =enterprise` once for 24 tables. A line of one table would stand for rows of others, and deciding it would decide gaps of tables the person never named.
- **A first screen of the top N lines.** It cuts by position, and the tables below the cut are not on it at all. The summary keeps every table on the screen with what it holds.
- **A column's wildcard that reaches the echoes' columns.** A pair line of a member's deleted time and child count, whose echo reads the name, would go with `members.name *`, though it names neither. The wildcard decides what a line names.
- **Patterns, such as `members feature name len*`.** They would make the decided file a second language, where a line as `gaps` prints it can be copied from the output and found with grep in it.
- **Counting each decided line of the file, rather than the lines it decides.** A file of nine lines that decides four printed lines would say 9, and the count would move with the grouping, not with the decisions.

## Consequences

- `gaps` prints fewer feature lines, with `echoes=`; a script that reads the feature lines of `gaps` sees fewer of them, and `--all` gives each as before.
- `--decided` counts printed lines, so a file that named a feature and its echo, such as `name empty` and `rule name:blank`, says one decided where it said two.
- `test/decided_test.rb` holds, as a property over any two censuses, that every feature of a gap is a line or the echo of one, that each echo is of the same shapes as its line and reads a column the line reads, that the decided names of the echoes are the names of `--all`, and that the rows of the summary hold every line of the gap. It holds the echo aliases and the wildcards on examples. `test/cli_test.rb` runs `--summary`, `--summary --all`, a table named, a name refused, and a decided file of wildcards on the library app.
