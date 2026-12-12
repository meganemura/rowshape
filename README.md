# rowshape

rowshape compares a production database copy with the rows your Rails tests create. It records shapes such as missing parents and out-of-order timestamps. Use the gaps to build regression tests or check how many rows a new constraint would reject.

- [Testing with production shapes](docs/testing/README.md)
- [Value classes and the shape file](docs/formats/README.md)
- [Review gaps and check proposed constraints](docs/changes/README.md)
- [Scan large databases and manage files](docs/scanning/README.md)
- [Ruby API](docs/api/README.md)

## Install

Add it to the development and test groups:

```ruby
gem "rowshape", group: [:development, :test]
```

It needs Ruby 3.3 or later and has no runtime dependency. The scan uses the app's own ActiveRecord. `require "rowshape/hegel"` needs `hegeltest` in the test bundle.

The core RBS loads with `library "rowshape"` in a Steep target. For `rowshape/hegel`, also add `library "hegeltest"` and `signature "path/to/rowshape/sig-hegel"`, replacing `path/to/rowshape` with the output of `bundle info --path rowshape`. This gives `Rowshape::Hegel.rows` the type `Hegel::Generator[Rowshape::Hegel::Row]` with hegeltest 0.5.8. If your version declares `Generator` without a type parameter, as 0.1.1 does, use `signature "path/to/rowshape/sig-hegel/generated", "path/to/rowshape/sig-hegel-legacy"` instead of the single signature directory.

The scan and `Rowshape.plant` are tested on SQLite, Postgres 16, MySQL 8.4, and MariaDB 12.3 with ActiveRecord 8.1, and the same rows give the same shape file on each ([docs/decisions/0005-the-same-shapes-on-every-database.md](docs/decisions/0005-the-same-shapes-on-every-database.md)).

## What it finds

Run the scan in the root of the app, once against a copy of production and once against a database today's code filled (the test database with its fixtures, or one the seeds made). Then compare the two files:

```
DATABASE_URL=sqlite3:/backups/prod-copy.sqlite3 bundle exec rowshape scan Member Loan --out prod.json
DATABASE_URL=sqlite3:db/seeded.sqlite3 bundle exec rowshape scan Member Loan --out test.json
bundle exec rowshape gaps prod.json test.json
```

Each `gaps` line names a feature or pair found only in the production copy. For example, `loans feature member parent missing` would indicate a loan without its member. If tests roll back their rows, [record them during the suite](docs/testing/README.md).

**Before sharing a shape file**, review it with [`rowshape audit prod.json`](docs/formats/README.md#what-a-file-may-hold). It can include values enumerated by the application and JSON keys requested with `--keys`.

## The agent skill

[skills/rowshape/SKILL.md](skills/rowshape/SKILL.md) takes a coding agent through the loop in an app: scan the copy and what the tests make, read `gaps`, decide each line, and plant the row in a failing test or report it as a data fix. The gem ships the skill, so after `bundle install`, link the copy of the version the app bundles, in the root of the app:

```sh
mkdir -p .claude/skills
ln -s "$(bundle info --path rowshape)/skills/rowshape" .claude/skills/rowshape
```

`.claude/skills/` is where Claude Code reads a project's skills. For another agent, put the link where that agent reads skills.

## Limits

- It reads through ActiveRecord: a table with no model through a model it makes (`--table`), which reads no rule, no children, and no parents. A table with no primary key is not read.
- A class says nothing about a value inside it. A bug that needs one exact value needs another feature function: `Rowshape::Features::_Function` is the seam.
- The cover holds every pair of features, not every whole shape. Draw from `members.counts.keys` for a bug that needs three features at once.
- A column of another kind is only `nil` or `set`, and its smallest value is 0. A test sets a value of the right type where 0 is not one.
- A child count says how many children a row has, not what they hold. Draw the children from their own table's shapes.
- A parent is its state columns and nothing more: not its other columns, and not its own parent.
- The recorder reads the rows a test leaves as it ends. A row a test makes and deletes, or changes and changes back, is not recorded.
- A parent that a default scope hides is `hidden`, but the rule leaves out the error a required `belongs_to` gives on it, as it leaves out every error that reads another row. A default scope that reads the request, such as the current tenant, is read in the scan's process, where no request is set: if it then hides every row, every parent through it is `hidden`.
- `--from` and `--to` bound every table at the same keys, so the parts of `--all` are as uneven as the tables' keys. On the billing stand-in in `bench/billing/`, the first of four parts read every table but `line_items`, and a quarter of those, in 710 seconds, where each other part took 245. Scan the largest table in ranges of its own, and the other tables as one more part.

## License

MIT. See [LICENSE](LICENSE).

---

[Japanese](README.ja.md)
