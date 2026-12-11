# 25. The rule loads a batch's parents at once

## Context

The `rule` feature runs the model's validations on each row. A Rails app requires every `belongs_to` (`belongs_to_required_by_default`, which the framework defaults set), so each row's validations read each of its parents to see that it is there, and a validator the app writes can read a parent too. Each read was a query of its own. The library app, plain ActiveRecord with that default off, never paid for it; the billing stand-in in `bench/billing/`, which sets it as a Rails app does, did.

Measured on the billing stand-in at `--scale 0.01` on Postgres 16 over TCP on the same machine (Ruby 3.3.6, a shared 4-CPU machine): `rowshape scan LineItem` sent one `Tenant Load` and one `Invoice Load` for each of its 99,398 rows, and took 91.6 seconds with the rule against 2.4 without it. `rowshape scan --all` of the whole copy, 142,000 rows, took 128.6 seconds.

## Decision

**Before the rule reads a batch, the scan loads the parent of each of its records through each `belongs_to` with one query per association**, as an `includes` of the app's would (`Source::ActiveRecord.with_parents`, through ActiveRecord's own preloader). The record then holds the parent its own reader gives: the association's scope and the parent's default scope apply as they do when the record reads it, so each verdict is the one the row's own reads give.

**Where a parent cannot be loaded, each half of the batch is loaded apart, down to 16 rows, which read their own parents as before.** A parent row of a class the code no longer has raises `SubclassNotFound` for the whole batch's load, and a polymorphic type that names no model has no table to read; the rows beside such a row read their own parent when a validation asks, so their verdict is the error the app raises on them. Four plans of a removed class put such a row in nearly every batch of the stand-in's subscriptions: the first form of this change, which left the whole batch to its rows, still sent 5,004 plan loads for 5,000 subscriptions; loading halves sent 763, and the scan of 20,000 subscriptions went from 12.0 to 15.1 seconds to 6.7 to 7.4 (three runs each, in turn), with the same file.

After the change the same scan of the line items sent two queries per batch of 1,000 and took 9.9 seconds, and the whole copy took 15.0 seconds; both wrote the same file, byte for byte, as before.

**Only a parent that a validator names is loaded.** A required `belongs_to` adds a presence validator on the association, so a Rails app loads each parent; the library app requires none, and no validation of its loans reads a member. Loading each batch's members anyway made `bench/scan.rb`'s scan with the rule, children, and parents a seventh slower on SQLite: 13,813 to 15,093 rows a second against 16,199 to 16,813 before this change, two runs each in turn. With the parents no validator names left out, the head read 14,798 to 16,687 rows a second and the base 15,646 to 16,047. A block validator that reads an optional parent reads it row by row, as before this change.

## Rejected

- **Skipping the presence validators of `belongs_to`, as uniqueness validators are skipped** ([0022](0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md)). The error of a required `belongs_to` is on the association, not on a column, so no verdict holds it; but a validator the app writes, such as a subscription that may not be active under a closed account, reads the parent too, and would still send a query per row.
- **Loading `has_many` and `has_one` children too.** A parent is one row; the children of a batch can be any number, and no validation Rails writes reads them. A validator that reads them still reads them, row by row.
- **Taking the parents from the `parents` feature's lookup.** It reads the parent's table without its default scope, by design ([0008](0008-a-rows-parent-is-a-feature.md)), while the record's reader applies it: a verdict built on it would differ from the app's for a soft-deleted parent.

## Consequences

- `test/rule_parents_test.rb` holds that the rule sends one query per association and batch, that its verdicts are those of the row's own reads, that a parent of a class the code no longer has is read by its own row, that the rows of its batch are loaded in halves, and that a parent no validator names is not loaded.
- Each batch holds the parents of its rows while the rule reads them, at most one per row and association.
