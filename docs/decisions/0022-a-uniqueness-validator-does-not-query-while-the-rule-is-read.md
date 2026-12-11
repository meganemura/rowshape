# 22. A uniqueness validator does not query while the scan reads the rule

## Context

The `rule` feature runs the model's validations on each row. A uniqueness validator asks the table, for each row, whether another row holds its value: one query per row. Where no index covers the column, as on many older tables, that query reads the whole table. Its error, `taken`, was already left out of every verdict, because it is about other rows, so the query cost time and changed nothing in the file.

The cost was measured with `bench/verdicts.rb` on the library copy the scan benchmark uses (200,000 members, 600,000 loans, SQLite 3.54.1, Ruby 3.3.6, a shared 4-CPU machine at a load average under 1), with the stricter `Member` of `test/fixtures/library/stricter.rb`, which validates the uniqueness of its name in any case. The same command, `rowshape scan Member --no-children --no-parents` on a key range, ran by the code before this change (5cdf32d) and after it, in turn, three times each, and the time of the same command on no rows was taken off:

| Validator | Rows | Before, a row | After |
| --- | --- | --- | --- |
| `name`, one of 1,588 names, so the query stops at an early match | 1,000 | 0.39 to 0.55 ms | under the boot's noise |
| `created_at`, which no two members share and no index covers | 100 | 12.9 to 18.6 ms | under the boot's noise |

The two ranges are two runs of the benchmark. A column of unique values with no index is the common case of a uniqueness validator in a real app, and at 13 to 19 ms a row the rule of 200,000 members would take 43 to 62 minutes. After the change the rule of every member took 14.5 seconds, 0.072 ms a row, boot included. Both sides wrote the same shapes on both ranges, and `bench/scan.rb --base 5cdf32d` wrote the same shapes by both codes for every combination of its switches.

The scan can run inside a console of the app, where other code keeps working: the change must not change the app's classes for anyone else in the process.

## Decision

**While the scan reads the rule, a uniqueness validator does nothing, in the fiber that runs the scan alone.** `Source::ActiveRecord.unqueried` sets a fiber-local flag around `record.valid?`, and a module prepended once to `ActiveRecord::Validations::UniquenessValidator` skips `validate` while the flag is set in the fiber that validates. Every other validator, callback, `on:`, `if:`, and `unless:` runs as ActiveModel runs it, and another fiber or thread of the process validates as the app does.

**A uniqueness validator is a constraint instead**, counted with one SQL query per validator by `rowshape verdicts` ([0023](0023-a-change-of-the-rules-is-counted-on-the-copy.md)).

## Rejected

- **Removing the uniqueness validators from the model for the length of the scan.** It is the smallest code, but it takes them from every thread of the process: a console's save in the meantime would skip them, and a scan stopped by an error in the wrong place could leave them removed.
- **Running the validation callbacks by hand, without the uniqueness validators.** It would rebuild what ActiveModel does with `before_validation`, `on:`, `if:`, `unless:`, and `validates_with`, which changes between versions of Rails, and a verdict would drift from what `valid?` says.
- **Stubbing the query, as a test would.** A stub replaces a method for every caller, the same fault as removing the validators.
- **Keeping the query and adding an index in the copy.** A scan never writes, and the copy is often a replica no one may change.

## Consequences

- `test/uniqueness_test.rb` holds that a scan sends no query from a uniqueness validator, that its verdicts are those of `valid?` with `taken` left out, and that a validation in another fiber during the scan still finds the code taken.
- The prepended module stays in the process after the first scan. It reads one fiber-local flag per uniqueness validation, and does nothing else outside a scan.
