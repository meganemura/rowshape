# The billing stand-in

No copy of a real production database can come to the machines rowshape is built on, so this folder holds a stand-in for one: an invented subscription-billing service with the awkward parts a ten-year-old Rails database has, at a size where time matters, on Postgres. The gem does not ship it, and nothing in it is large: `generate.rb` writes the database from a scale and a seed. It is the eighth instrument of `bench/`, and it reruns the whole loop of `skills/rowshape/SKILL.md` on that database.

- `app/billing.rb` holds today's models and the schema, plain ActiveRecord with no Rails. `app/stricter.rb` is a second version of three models and of the schema, the head side of `verdicts` and `compare`.
- `config/environment.rb` is what `rowshape` loads in this folder: today's code on the database `BILLING_DATABASE` names, on the Postgres server `ROWSHAPE_DATABASE_URL` names. `stricter/config/environment.rb` loads the stricter code. `BILLING_SCHEMA` names each side's test database, whose schema `verdicts` reads.
- `generate.rb` writes the copy of production: every row by `INSERT ... SELECT` over `generate_series`, each choice a hash of the row's number and the seed, so a scale and a seed give the same database on every machine. The database's comment records the scale, the seed, and a digest of the code, so a copy written by other code is written again.
- `answer_key.rb` holds each kind of row the generator plants, the query that counts it in the copy, and the lines of `gaps` or `compare` that should show it.
- `test/` is the service's own suite of 56 Minitest tests, which build rows through the models with small factory helpers (`test/factories.rb`) and roll them back. `test/test_helper.rb` adds the recorder's lines from the skill.

```sh
ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 bundle exec ruby bench/billing/generate.rb --database billing_copy --scale 1
```

## The parts, by construction

| Part | Where |
| --- | --- |
| Tenants | every table but `tenants`, `plan_tiers`, and `subscription_events` carries `tenant_id` |
| A soft delete and an enum state | `accounts.deleted_at` behind `Account`'s default scope, `accounts.state` |
| An encrypted and normalized column | `users.email`, `encrypts` deterministic and `normalizes`; `users.name` normalized |
| A table of several classes | `plans`: `FlatPlan`, `MeteredPlan`, `TieredPlan` |
| A state machine and several times | `subscriptions`: five states, `started_at`, `trial_ends_at`, `current_period_start`, `current_period_end`, `canceled_at`, `ended_at` |
| Ten million rows | `line_items`, about 9.5 a row of `invoices` at `--scale 1` |
| A polymorphic parent | `payments.source`: `Card` or `BankTransfer`; `notes.notable` |
| A key of two columns | `memberships` (`account_id`, `user_id`) |
| A uuid key | `api_tokens` |
| A table with no model | `legacy_charges` |
| A JSON column whose keys each tenant names | `accounts.settings`: `invoice_footer` and `<tenant slug>.cost_center` |
| An integer enum | `users.role`, `line_items.kind` |
| A `serialize`d column | `plans.features`, a JSON coder |
| A model whose table the copy lacks | `Dispute`: the copy was restored from a backup older than `disputes` |
| Default scopes | `Account` (not discarded), `Product` (active) |
| A custom validator that puts a value in its message | `InvoiceNumberValidator`: `"INV-12 is not a number of the form ..."` |
| A validator that raises on old rows | `Subscription`'s period check, `current_period_end < current_period_start` on rows with no period |
| A uniqueness validator with a scope and no index | `Invoice` `number` scoped to `tenant_id`; `Coupon` `code` has one |

## The answer key

What `generate.rb` planted at `--scale 1 --seed 1`, counted afterwards by the queries of `answer_key.rb`:

| Kind | Table | Rows |
| --- | --- | ---: |
| rows from before a NOT NULL | invoices | 61550 |
| rows from before a validation | subscriptions | 326 |
| rows from before an enum value was removed | line_items | 20140 |
| orphans after a hard delete | line_items | 5101 |
| orphans after a hard delete | payments | 446 |
| active subscriptions of closed accounts | subscriptions | 443 |
| invoices paid before issued | invoices | 898 |
| zero-item invoices | invoices | 5312 |
| duplicate unique rows | invoices | 898 |
| padded strings | users | 263 |
| empty strings | accounts | 95 |
| numbers out of today's bounds | coupons | 64 |
| numbers out of today's bounds | line_items | 2889 |
| a removed STI class | plans | 4 |
| an unknown polymorphic type | payments | 459 |
| JSON of another type | accounts | 209 |
| a validator that raises on old rows | subscriptions | 9908 |
| a value in a validator's message | invoices | 21554 |
| rare: a period that ends before it starts | line_items | 1 |
| rare: a unit price below zero | line_items | 2 |
| rare: a description longer than today's bound | line_items | 4 |

The copy at `--scale 1` holds 9,969,106 line items, 1,049,471 invoices, 913,965 payments, and about 14.2 million rows in all, in 2.2 GB. `generate.rb` wrote it in 76 seconds.

## The run

`loop.rb` runs each step as processes of the `rowshape` command, keeps what each did in `state.json` in its folder, and prints a table per step. A step it was stopped in goes on where it was when the same command runs again, so a run longer than a session goes in pieces:

```sh
cd bench/billing
ROWSHAPE_DATABASE_URL=postgres://postgres@127.0.0.1:5432 bundle exec ruby loop.rb --database billing_copy --dir ../tmp/billing --steps 1,2,3 --budget 540
```

The numbers below are one run on a shared machine: 4 CPUs of an Intel Xeon at 2.30 GHz, 16 GB of memory, Ruby 3.3.6, Postgres 16.16 on the same machine, the copy at `--scale 1 --seed 1`.

### Step 1: the copy in four parts, and whole

`scan --all` in four ranges of the key, laid end to end at a quarter of the largest `line_items.id`, run as four processes at once; `api_tokens`, whose key is a uuid, left out with `--except` and scanned apart; the second part stopped by Ctrl-C after 30 s and run again with the same command; then `merge`, beside one scan of the whole copy:

| Command | Runs | Seconds | Peak MB | File kB | Checkpoint |
| --- | ---: | ---: | ---: | ---: | --- |
| scan part 1 | 1 | 710.5 | 310 | 22,758 | |
| scan part 2 | 2 | 243.1 | 81 | 452 | stopped once, 98 kB kept |
| scan part 3 | 1 | 249.9 | 82 | 442 | |
| scan part 4 | 1 | 244.5 | 82 | 451 | |
| scan `ApiToken` apart | 1 | 1.4 | 70 | 9 | |
| merge | 1 | 5.2 | 382 | 22,888 | |
| scan of the whole copy | 1 | 1589.0 | 304 | 22,888 | |

The four parts at once took 710.5 s, and the merge 5.2 s: 716 s against 1589 s for one scan. The merged file holds the whole scan's 29 tables and the same 19,998 shapes; 193 of its counts are below the whole's, as counts written as 1 under 5 and added up must be, and none is above. Both name `disputes` as unread, the table the copy lacks.

Rows per second of the whole scan, with the rule, the children, and the parents, for each table of more than 100,000 rows:

| Table | Rows | Rows/s |
| --- | ---: | ---: |
| line_items | 9,961,000 | 9,279 |
| invoices | 1,049,000 | 5,814 |
| payments | 907,000 | 6,980 |
| usage_records | 496,000 | 13,249 |
| subscription_events | 295,000 | 19,215 |
| audit_events | 293,000 | 19,003 |
| memberships | 191,000 | 8,534 |
| webhook_deliveries | 189,000 | 15,058 |
| users | 142,000 | 8,342 |
| subscriptions | 118,000 | 3,226 |

The parts are not even. `--from` and `--to` bound the key of every table at the same numbers, and every key of every other table is below the first cut, 5,249,998, so the first part read all of them and a quarter of the line items: 710 s, where each other part took 245 s. Four ranges of `line_items` alone and one more part for the rest would end near 300 s.

Each part, and the whole scan, kept its checkpoint beside its file: 6.0 MB beside the first part and the whole, 240 kB beside the others. A scan deletes the folder only when every table was read, and `disputes` never is. The folder holds exact counts and the last key read, so on a copy that lacks a table the code names, `--except` that table, or the folder stays beside the file.

### Step 2: what the file holds

`rowshape audit` of the merged file took 3.8 s and printed 183 lines: the 30 tables (29 read and `disputes`), their columns and their parents' state columns, the associations, the error types of each table's rule, four exception classes, and the values the code lists. Each was read. None is a value of the copy:

- The custom validator's message, `INV-12 is not a number of the form ...`, is the verdict `number:invalid`, its error type; `invalid` is a name the grammar holds, and the message never reaches the file.
- The class `SeatPlan` that the code no longer has is `type not listed` and the verdict `raised ActiveRecord::SubclassNotFound`; `listed plans.type` holds the four classes the code has.
- The unknown polymorphic type of `payments.source_type` is `source parent unknown type` and the exception `NameError`, a class name.
- The database's error for `disputes`, `PG::UndefinedTable: ERROR: relation "disputes" does not exist`, is the class `ActiveRecord::StatementInvalid` in the file. The whole text goes to the scan's stderr, on the machine that runs it.
- `users.role` and `line_items.kind`, integer enums, are listed as `0, 1, 2` and `0, 1, 2, 3`, the numbers the code maps.

A search of every file the run wrote, 63 files outside the checkpoints, for the planted values (names, cities, `INV-`, `SeatPlan`, `Voucher`, `example.test`, the validator's message, the database's error text, and the 40 tenants' slugs) found them in three places only: the database's error text in the scans' stderr logs, and the tenants' slugs in `keyed.json`, the scan of `Account` with `--keys accounts.settings`, and in its audit. Each tenant writes its own key, `<slug>.cost_center`, so naming that column in `--keys` writes 41 keys, 40 of them a tenant's slug, and `audit` lists every one under `keys accounts.settings`. That is the opt-in the skill leaves to the owner of the data, and the audit is where the owner sees it; the scan without `--keys` holds no key.

### Step 3: the suite, gaps, and the answer key

The suite's 56 tests ran with the recorder in 7.4 s. `gaps` of the merged file against the file they wrote took 9.8 s and 396 MB, and printed 617 lines: 264 `feature`, 234 `candidate pair`, 118 `row`, and the `error` of `disputes`. `gaps --all` printed 821, with 438 pairs. A scan with `--sample 100` took 183.8 s, and its gaps printed 566 lines.

| Kind | Rows | Line | Whole copy | Sample of 1 in 100 |
| --- | ---: | --- | --- | --- |
| rows from before a NOT NULL | 61,550 | `invoices feature currency nil` | printed | printed |
| | | `invoices feature rule currency:blank` | printed | printed |
| rows from before a validation | 326 | `subscriptions feature quantity <min` | printed | printed |
| | | `subscriptions feature rule quantity:greater_than_or_equal_to` | printed | printed |
| rows from before an enum value was removed | 20,140 | `line_items feature kind not listed` | printed | printed |
| | | `line_items feature rule kind:inclusion` | printed | printed |
| orphans after a hard delete | 5,101 | `line_items feature invoice parent missing` | printed | printed |
| | 446 | `payments feature invoice parent missing` | printed | printed |
| active subscriptions of closed accounts | 443 | `subscriptions candidate pair account.state =closed + state =active` | echo of `account.state =closed + canceled_at nil` | the same echo |
| invoices paid before issued | 898 | `invoices feature issued_at <=> paid_at after` | printed | printed |
| zero-item invoices | 5,312 | `invoices candidate pair line_items count 0 + status =paid` | echo of `line_items count 0 + paid_at set` | the same echo |
| duplicate unique rows | 898 | none: a shape is one row, and `compare` counts these | | |
| padded strings | 263 | `users feature name len 2+ [ascii space] pad` | printed | printed |
| empty strings | 95 | `accounts feature name empty` | printed | printed |
| | | `accounts feature rule name:blank` | printed | printed |
| numbers out of today's bounds | 64 | `coupons feature percent_off >max` | printed | missing |
| | | `coupons feature rule percent_off:less_than_or_equal_to` | printed | missing |
| | 2,889 | `line_items feature quantity >max` | printed | printed |
| | | `line_items feature rule quantity:less_than_or_equal_to` | printed | printed |
| a removed STI class | 4 | `plans feature type not listed` | printed | missing |
| | | `plans feature rule raised ActiveRecord::SubclassNotFound` | printed | missing |
| an unknown polymorphic type | 459 | `payments feature source parent unknown type` | printed | printed |
| JSON of another type | 209 | `accounts feature settings string` | printed | printed |
| | | `accounts feature rule settings:not_an_object` | printed | printed |
| a validator that raises on old rows | 9,908 | `subscriptions feature rule raised NoMethodError` | printed | printed |
| a value in a validator's message | 21,554 | `invoices feature rule number:invalid` | printed | printed |
| rare: a period that ends before it starts | 1 | `line_items feature period_start <=> period_end after` | printed | missing |
| | | `line_items feature rule period_end:before_start` | printed | missing |
| rare: a unit price below zero | 2 | `line_items feature unit_amount_cents <min` | printed | missing |
| | | `line_items feature rule unit_amount_cents:greater_than_or_equal_to` | printed | missing |
| rare: a description longer than today's bound | 4 | `line_items feature description len >200 [ascii space]` | printed | missing |
| | | `line_items feature rule description:too_long` | printed | missing |

Every kind but one is a line of the whole copy's gaps: 18 as `feature` lines, and 2 as a `candidate pair` that another pair of the same rows stands for, with `echoes=`. The one with no line, two invoices of one number in a tenant, is a fact about two rows, and a shape is one row; step 5 counts it. The sample of 1 in 100 lost the three rare kinds of 1 to 4 rows in ten million, the 4 plans of a removed class, and the 64 coupons out of bounds among 3,979.

A person reads 498 lines to decide: 264 features and 234 pairs; the 118 `row` lines are the rows to plant, decided with their gap. 124 of the features are in the 19 tables where the suite makes rows of one shape or none, such as `addresses` and `webhook_deliveries`, where each class production holds and that shape does not is a line. The pairs do not drown the features: each table prints its features first, and the 234 pairs are fewer than them. They are many in the four tables the suite tests most, 65 in `subscriptions` and 46 in `invoices`, most of them two common classes the suite makes apart and never together, such as `line_items count 2+ + paid_at set`.

Ordering the pairs by how far fewer rows hold them than if their two features were independent (lift, as `absent` reads) would not bring the planted pairs up. The closed accounts' pair has a lift of 0.05 and is first of the 65 in `subscriptions` in the order `gaps` prints, and first by lift too. The zero-item invoices are as often paid as other invoices, lift 0.999: they are 8th of the 46 pairs of `invoices` as printed, 17th by lift, and 24th by fewest rows. What makes that pair wrong is what the words mean, and a person reads it; the order stays.

`test/rowshape/decided.txt` decides the 51 lines that the planted kinds make: each kind's lines and the lines the same rows make beside them, such as the nine lines of the 9,356 subscriptions with no period, and `invoices feature paid_at <=> created_at before`, the 898 invoices paid before issued again. `gaps --decided` took 11.2 s and printed 557 lines: 215 features, 232 pairs, and 108 rows left, then `51 decided`, no line stale. What is left is the classes production holds that the suite never makes: the other currencies and tenant tiers; 14 pairs of `quantity in` with another class, because the factory makes every subscription at quantity 1, the bound; and orders of times, because the factories fix each business time at one day, `Factories::NOW`, weeks before the clock writes `created_at`.

### Step 4: five rows planted

`test/planted/plants_test.rb` pastes five `row` lines of the whole copy's gaps and plants each with `Rowshape.plant`, pointing each reference at a row the test made, as the skill's step 5 does. Its five tests pass in 0.26 s, and say what today's code does:

| Gap | Planted | What the code does |
| --- | --- | --- |
| `subscriptions candidate pair account.state =closed + canceled_at nil` (a parent) | an active subscription under an account the factory made and closed | `Invoice.draft_for` drafts an invoice for the closed account, and the subscription is valid |
| `payments feature invoice parent missing` (an orphan) | a payment whose `invoice_id` names no invoice, of a card the test made | `payment.invoice` is nil, and a refund, `update!(status: "refunded")`, raises `RecordInvalid` on `invoice: blank` |
| `plans feature type not listed` (a removed class) | a plan of type `a`, read back as a record of the table's columns | `Subscription#monthly_cents` of a subscription on it raises `ActiveRecord::SubclassNotFound` |
| `memberships feature access =viewer` (a key of two columns) | a membership, with `account_id` and `user_id` merged into the row | without them the database refuses the row, `NotNullViolation` on `account_id`, because a line holds no column of the key; with them `Rowshape.plant` reads it back by `[account_id, user_id]` |
| `line_items feature invoice parent missing` (the database refuses it) | a line item of the removed kind 4 whose invoice is gone | its `kind` reads as nil; with the stricter schema's foreign key added inside the test's transaction, the plant raises `ActiveRecord::InvalidForeignKey`: the key came after the rows, so they are a data fix before the migration |

### Step 5: the stricter rules on the whole copy

`verdicts --all` of today's code (base) and of `app/stricter.rb` (head), each in the four parts of step 1 at once, with `api_tokens` apart, against a schema database of its own side, then `merge` per side and `compare`:

| Side | Slowest part, s | Other parts, s | Peak MB | File kB | `.rows` kB | `.rows` lines |
| --- | ---: | --- | ---: | ---: | ---: | ---: |
| base | 618.9 | 222.7, 229.9, 224.5 | 89 | 29 | 6,706 | 107,445 |
| head | 600.0 | 257.1, 253.5, 253.4 | 90 | 30 | 7,089 | 108,564 |

The head's first part is two runs, 570.2 s stopped at the loop's budget and 29.8 s from its checkpoint, after the fix of the constraint query in the findings; it ran alone, where the base's first part shared the machine with the other three for its first 230 s. `merge` took 0.4 s a side, `compare` 0.4 s. The `.rows` files hold the key of each row whose verdict is not ok: 13.8 MB for the two sides, which stay on the machine with the copy.

`compare base.json head.json` printed 19 differences and the two `error` lines of `disputes`:

```text
invoices rule currency:blank: 50756 -> 50710
invoices rule currency:blank,number:invalid: 10794 -> 10781
invoices rule currency:blank,number:invalid,paid_at:greater_than_or_equal_to: 0 -> 13
invoices rule currency:blank,paid_at:greater_than_or_equal_to: 0 -> 46
invoices rule number:invalid: 10760 -> 10750
invoices rule number:invalid,paid_at:greater_than_or_equal_to: 0 -> 10
invoices rule paid_at:greater_than_or_equal_to: 0 -> 829
invoices unique tenant_id,number: 0 -> 898
invoices.currency not null: 0 -> 61550
line_items check line_item_quantity_in_range: 0 -> 2889
line_items foreign key invoice_id: 0 -> 5101
line_items rule period_end:before_start: 1-4 -> 0
line_items rule period_end:greater_than_or_equal_to: 0 -> 1-4
subscriptions rule current_period_end:blank,current_period_start:blank: 0 -> 9757
subscriptions rule current_period_end:blank,current_period_start:blank,quantity:greater_than_or_equal_to: 0 -> 23
subscriptions rule current_period_end:blank,current_period_start:blank,state:closed_account: 0 -> 21
subscriptions rule raised NoMethodError: 9801 -> 0
subscriptions rule state:closed_account: 0 -> 290
subscriptions.current_period_start not null: 0 -> 9908
```

Every count the answer key holds is there exactly: the 898 invoices of a duplicate number, the 61,550 with no currency, the 2,889 quantities above the bound, the 5,101 orphaned line items, the 9,908 subscriptions with no period, and the 898 invoices paid before issued, as 829 + 46 + 13 + 10 over four verdicts. Of the 443 active subscriptions of closed accounts, 311 are `state:closed_account`, 21 of them with no period; 4 are on a plan of the removed class, which raises before any rule runs; and 128 have an account that `Account`'s default scope hides, so `account` reads nil in the stricter rule too, and the rule passes the row.

`compare --declared declared.md` met all 11 declarations and printed 8 lines no row declares. Each is a row that broke a rule before and breaks the new one too: its verdict is the set of its errors, so it leaves the line of its old error and joins a line of both, as the skill says a row does. The table, written before the verdicts were read, named what the change means and not the combinations, which a team cannot know until it reads the copy; declaring them takes a row each, with `any` where an old line only shrinks.

### Step 4 and the decided file, through the loop

`loop.rb` ran the five planted tests apart from the recorded suite: 5 runs, 21 assertions, 0 failures, in 0.19 s. It ran `gaps --decided` with `test/rowshape/decided.txt`: 557 lines, as above, exit 1.

### Step 6: speed on Postgres

`scan Invoice LineItem --to 200000`, 294,692 rows (199,999 invoices and the line items below the key 200,000), one run of each combination, the app's boot included:

| Combination | Seconds | Rows/s | Peak MB |
| --- | ---: | ---: | ---: |
| rule children parents | 47.5 | 6,209 | 188 |
| rule children no-parents | 40.2 | 7,322 | 93 |
| rule no-children parents | 43.6 | 6,751 | 152 |
| no-rule children parents | 15.8 | 18,616 | 157 |
| no-rule no-children parents | 10.0 | 29,410 | 117 |
| no-rule no-children no-parents | 6.8 | 43,210 | 70 |

`bench/README.md` gives the library copy on SQLite 19,288 rows a second with the rule, 22,771 with the rule and no parents, 47,916 with no rule and no children, and 68,786 with nothing. A billing row is wider, an invoice of 14 columns, three parents, and three counted children against a loan's 8 columns and one parent, and each batch crosses a socket, but the shares are alike: the rule is two thirds of the time, 31.7 of 47.5 seconds, the children 5.8 s, and the parents 3.2 s.

vernier, outside the bundle as `bench/README.md` shows, on 49,980 invoices: the app's own validations took 32% of the samples; loading each batch's parents for them 23%, one query per `belongs_to` that builds whole records; the children's grouped counts 12%; the parents' state columns 9%; the classes of the columns 6%; booting 5%; writing the file 4%. On 47,398 line items, the validations took 54%, their parents 12%, and booting 9%. Before the first two fixes below, a query per parent of each row took nine tenths of a scan. What is left is the app's own code and one query per association and batch, and no part of it is cheap to take away: the rule's parents are whole records under the default scope, and the parents' feature reads a few columns without it, so one query cannot serve both.

## Findings

Each finding of the run, with what was done about it. A fix in the gem is its own commit, with a test on the library app.

| Step | Finding | Done |
| --- | --- | --- |
| 6 | The rule sent a query for each parent of each row: a Rails app requires every `belongs_to`, and the library app, plain ActiveRecord, never did. On Postgres that was nine tenths of a scan: 99,398 line items took 91.6 s with the rule and 2.4 s without, and the whole copy at `--scale 0.01` 128.6 s. | Fixed: the rule loads a batch's parents with one query per association (`docs/decisions/0025-the-rule-loads-a-batchs-parents-at-once.md`). 9.9 s and 15.0 s, the same file. |
| 6 | A parent of a removed class (`SeatPlan`) in nearly every batch of subscriptions made the batch's load fail, and every row loaded its plan alone. | Fixed: each half of the batch is loaded apart, down to 16 rows. 5,004 plan loads for 5,000 subscriptions became 763; 20,000 subscriptions took 6.7 to 7.4 s, from 12.0 to 15.1. |
| 1 | `--from` and `--to` bound the key of every table a scan reads. Postgres casts a number under a uuid key to nil, so `scan --all --to N` read no row of `api_tokens` in any part, and the merged file held none of its rows with no error. | Fixed: such a bound is refused before any row is read, `api_tokens.id holds uuid keys, and 100 is none`; the skill and the README say to leave such a table out of the ranged parts with `--except` and scan it apart. |
| 3 | `gaps` on the merged file of the whole copy did not end: killed after 300 s, it had printed 187 lines and was in `invoices`, which holds 13,382 shapes. For each pair it went over every shape again, hashed whole shapes as keys, and the cover counted again what each shape still held at each choice. `subscriptions` alone took 18.8 s to find the pairs' shapes, 83.3 s for its gap, and 59.1 s for its lines. | Fixed: each feature is numbered once, each pair's shapes are found in one pass, shapes are keyed by identity, and the cover keeps each shape's pairs. `subscriptions` takes 1.6, 0.39, and 0.02 s; the whole file 9.3 s, 617 lines. On the copy at `--scale 0.01`, `gaps` and `gaps --all` took 3.1 s, from 75.2, and printed the same bytes. |
| 5 | `verdicts` of the stricter head on the first part did not end: its count of the new unique index on an invoice's tenant and number had run for more than ten minutes. The query asked whether each row was one of the part by its key in a subquery of the part's keys, and Postgres hashes such a list only while it fits in `work_mem`, 4 MB by default. Over 200,000 keys the count took 1.7 s; over 400,000 it was stopped after 120 s; the part held a million. | Fixed: a part, and the classes of a table of several, are asked as the row's own conditions, `("invoices"."id" < 5249998)`. The count over the million takes 0.7 s. |
| 6 | Loading each batch's parents for the rule made the library copy's scan with the rule a seventh slower on SQLite, 13,813 to 15,093 rows a second against 16,199 to 16,813: the library app requires no `belongs_to`, and its validations read no parent. | Fixed: only a parent a validator names is loaded, as a required `belongs_to` names its own. 14,798 to 16,687 against 15,646 to 16,047, the same files; the billing scan of 99,398 line items and 1,200 subscriptions at `--scale 0.01` still takes 12.6 s. |
| 1 | The four parts of `--all` took 710 s and 245 s each: a bound bounds every table at the same keys, and every key of every other table is below the first cut. | A limit, in the README and the skill: scan the largest table in ranges of its own, and the other tables as one more part. |
| 1 | A table the copy lacks, `disputes`, is never read, so `--resume` keeps the checkpoint, 6.0 MB of exact counts and last keys, beside the file of the first part and of the whole scan. | Written in the README and the skill: leave such a table out with `--except`. |
| 5 | 3,252 subscriptions have an account that `Account`'s default scope hides. The scan reads the parent without the scope, `present`, and the rule leaves out the `account` error a required `belongs_to` gives, as it leaves out every error that reads another row; the code reads `subscription.account` as nil, and `Invoice.draft_for` raises on it. No line of `gaps` shows them unless `--parents subscriptions.account.deleted_at` names the scope's column, which shows `account.deleted_at set`. | A limit, in the README and the skill, as `docs/decisions/0008-a-rows-parent-is-a-feature.md` chose. |
| 5 | `compare --declared` printed 8 lines the table did not declare, each a combination of an old error with a new one, such as `invoices rule currency:blank,paid_at:greater_than_or_equal_to: 0 -> 46`. A verdict is the set of a row's errors, so a team that declares what its change means still meets the combinations only on the copy. | Left as it is, as the skill says a row moves from line to line; declaring a line per combination, with `any` where an old line only shrinks, passes. Counting each error apart would be a change of the file's shape. |
| 3 | 498 lines to decide on the first run, 124 of them in the 19 tables the suite makes rows of one shape or none. The pairs, 234, come after each table's features; ordering them by lift would have moved the zero-item invoices from 8th to 17th of 46. | Kept: no fix of the ranking or grouping, as step 3 measures. |

## The run again, after three fixes

Three findings above were kept as limits at first and then fixed: a parent the code cannot see is `hidden`, `gaps` reads one table at a time and prints a feature line for its echoes, and `compare` prints a line per error. Steps 3 and 5 were run again on the same copy with shape files of version 8.

Step 3. `gaps` printed 239 feature lines where it had printed 264, with the 234 pair lines unchanged; `--all` prints 272 features and 438 pairs. Every kind of the answer key is still a printed line or an echo of one. `gaps --summary` is the first screen, one line per table, the most rows first:

```text
disputes unread=ActiveRecord::StatementInvalid
line_items rows=9968191 features=18 pairs=48
invoices rows=1042918 features=27 pairs=46
payments rows=902166 features=6 pairs=1
usage_records rows=346591 features=8 pairs=0
subscription_events rows=278386 features=9 pairs=0
audit_events rows=220208 features=6 pairs=0
memberships rows=186401 features=9 pairs=2
webhook_deliveries rows=167619 features=5 pairs=0
users rows=148738 features=7 pairs=8
subscriptions rows=117952 features=35 pairs=65
accounts rows=99838 features=11 pairs=42
```

`gaps merged.json test.json invoices` then prints the 73 lines of that one table. The first reading is still 473 lines over 30 tables; what changed is that a team takes them a table at a time, and `TABLE *` in the decided file sets a table aside with a reason.

Step 5. `verdicts` took 605.9 s for the base and 612.3 s for the head. `compare` printed 13 lines where it had printed 19, one per error or constraint:

```text
invoices error paid_at:greater_than_or_equal_to: 0 -> 898
invoices unique tenant_id,number: 0 -> 898
invoices.currency not null: 0 -> 61550
line_items check line_item_quantity_in_range: 0 -> 2889
line_items error period_end:before_start: 1-4 -> 0
line_items error period_end:greater_than_or_equal_to: 0 -> 1-4
line_items foreign key invoice_id: 0 -> 5101
subscriptions error current_period_end:blank: 0 -> 9801
subscriptions error current_period_start:blank: 0 -> 9801
subscriptions error quantity:greater_than_or_equal_to: 301 -> 324
subscriptions error raised NoMethodError: 9801 -> 0
subscriptions error state:closed_account: 0 -> 311
subscriptions.current_period_start not null: 0 -> 9908
```

The 898 invoices paid before issued are one line now, where they were four. `declared.md`, one row per rule the change adds, meets 12 of them, and `compare --declared` prints the one line it did not foresee:

```text
subscriptions error quantity:greater_than_or_equal_to: 301 -> 324
12 declared
```

That line is a fact about the change, not about combinations: 23 rows whose validator raised before are validated now, and their quantity is below the bound. `--combinations` still prints the 14 verdict lines.
