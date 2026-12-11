# 19. Files of two versions of the code: name each difference, compare the rest

## Context

A team runs the loop over weeks. Production is scanned at night, or once a month, with the code deployed then; the tests are scanned with the code of today's branch. The two files then describe a table as two versions of the code declare it, and a class means what its own side's declarations say: `max` of a column whose bound is 5000 on one side and 9000 on the other, `not listed` of a column whose list gained a value.

`gaps` compared the classes as text and never read the declarations. On the library app, with production scanned by last month's code and the tests by the code one month on (`test/fixtures/library/next.rb`: plan lists gold, fines may reach 9000, members have a nickname), it printed:

- `members feature plan not listed rows=1`, though today's code calls that row `=gold` and the tests make gold members;
- `members feature fines_cents >max rows=1`, though 9000 is today's `max` and the tests make fines that high;
- `members feature rule fines_cents:less_than_or_equal_to rows=1` and `members feature rule plan:inclusion rows=1`, verdicts of validations today's code no longer has.

The other way, production scanned by today's code and the tests by last month's, it printed `members feature nickname nil rows=6` and `members feature nickname len 2+ [ascii] rows=1`, gaps on every row for a column the tests' code did not have, and `members feature plan =gold rows=2`, a value the tests' code could not write. Its row lines were built from production's declarations with no word of why. Nothing in the output said the two files were of different code.

A month of production against the month before is the same comparison: two scans of different code, and the person wants to know what changed.

## Decision

**Each difference of the declarations is a line, before the gaps**, with the table and the side that has it:

- `members column nickname only in TEST`, and the same for a child count (`members children loans only in TEST`) and a parent (`loans parent member only in PROD`);
- `members.fines_cents max 5000 in PROD, 9000 in TEST`, for each attribute that moves what a class means: kind, min, max, max_length, keys, and a parent's foreign_key and foreign_type;
- `members.plan listed +gold only in TEST`, one line per value one list holds, for a table's columns and a parent's state columns alike (`loans.member.plan listed +gold only in TEST`);
- `legacy_fines rule only in PROD`, where one side ran the rule on a table and the other read it through a model the scan made, and both hold shapes.

A difference makes `gaps` exit 1, as a gap does: the person reads it.

**A feature is compared only where both sides mean the same values by its class** (`Comparison.comparable`):

- its column, order, child count, or parent is on both sides; a feature only one side has is no gap, because the other side could not hold it;
- its class names nothing that moved. Each kind says which of its classes depend on which declarations (`comparable?`, beside `classify`): a number's bands depend on its bounds, but `not integer` does not; a string's lengths on its limit, but `empty` and `not utf-8` do not; `=value` means the same wherever the other list holds the value, and `not listed` only where both lists hold the same values; an object's class on whether its keys are kept. Two columns of other kinds share only `nil`.
- a rule is compared where both sides ran one, but not a rule that names an error on a column declared otherwise: that error came from the validation the declaration came from. Nor is `ok` where a column both sides have is declared otherwise, because `ok` is the verdict of every validation: in the drift report below, without this, a member whose fines are 9000 was a gap as `deleted_at set + rule ok`, a row the newer code accepts and the older refused, with no row changed. A column only one side has does not stop it, because the other side's rows held no value there to be judged.

A pair that holds a feature not compared is not compared either. The shapes chosen to show the gaps, and their row lines, are still production's own, as its code declared them.

**Two scans of production, the newer as PROD, are the drift report**: the lines say what the code declares now that it did not, and the gaps are the shapes the month brought. On the library app the month brought one gold member with one loan, and the report's two gaps are that member and that loan; the gold member older code left, now `=gold` and `ok`, and the member whose fines of 9000 are now `max` and `ok`, are not gaps, because only the code changed for them.

Version and switches are still refused as before: a file of another version cannot be read, and files whose rule, children, or parents switches differ hold other features by choice, not by code.

## Rejected

- **Refusing files of different code.** The loop is run over weeks, and production cannot be scanned for every branch. Refusing would leave the team no answer.
- **Classifying production's shapes again with today's declarations.** A class says less than the value it came from: `>max` under 5000 cannot tell 6000 from 12000, so it cannot become today's `in` or `>max`. Only the other side's scan can read its rows its way.
- **Comparing the rule as text everywhere.** A verdict of a validation that the other code changed says nothing of whether the tests make such rows.
- **Printing the differences after the gaps, or only with a flag.** A gap the differences explain is read wrongly when the differences come later.

## Consequences

- `test/comparison_test.rb` holds the lines and the classes compared, and a property: a census compared with itself as other code declares it, with columns dropped or declared otherwise, has no gap and a line for each change. `test/cli_test.rb` runs both comparisons on the library app and the library app one month on.
- `test/fixtures/library/next.rb` is the library app's code one month on. It replaces `Member`, so only a process of its own loads it: `test/fixtures/library/next/config/environment.rb`.
