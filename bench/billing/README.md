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

## Findings

Each finding of the run, with what was done about it. A fix in the gem is its own commit, with a test on the library app.

| Step | Finding | Done |
| --- | --- | --- |
| 6 | The rule sent a query for each parent of each row: a Rails app requires every `belongs_to`, and the library app, plain ActiveRecord, never did. On Postgres that was nine tenths of a scan: 99,398 line items took 91.6 s with the rule and 2.4 s without, and the whole copy at `--scale 0.01` 128.6 s. | Fixed: the rule loads a batch's parents with one query per association (`docs/decisions/0025-the-rule-loads-a-batchs-parents-at-once.md`). 9.9 s and 15.0 s, the same file. |
| 6 | A parent of a removed class (`SeatPlan`) in nearly every batch of subscriptions made the batch's load fail, and every row loaded its plan alone. | Fixed: each half of the batch is loaded apart, down to 16 rows. 5,004 plan loads for 5,000 subscriptions became 763; 20,000 subscriptions took 6.7 to 7.4 s, from 12.0 to 15.1. |
| 1 | `--from` and `--to` bound the key of every table a scan reads. Postgres casts a number under a uuid key to nil, so `scan --all --to N` read no row of `api_tokens` in any part, and the merged file held none of its rows with no error. | Fixed: such a bound is refused before any row is read, `api_tokens.id holds uuid keys, and 100 is none`; the skill and the README say to leave such a table out of the ranged parts with `--except` and scan it apart. |
| 3 | `gaps` on the merged file of the whole copy did not end: killed after 300 s, it had printed 187 lines and was in `invoices`, which holds 13,382 shapes. For each pair it went over every shape again, hashed whole shapes as keys, and the cover counted again what each shape still held at each choice. `subscriptions` alone took 18.8 s to find the pairs' shapes, 83.3 s for its gap, and 59.1 s for its lines. | Fixed: each feature is numbered once, each pair's shapes are found in one pass, shapes are keyed by identity, and the cover keeps each shape's pairs. `subscriptions` takes 1.6, 0.39, and 0.02 s; the whole file 9.3 s, 617 lines. On the copy at `--scale 0.01`, `gaps` and `gaps --all` took 3.1 s, from 75.2, and printed the same bytes. |
