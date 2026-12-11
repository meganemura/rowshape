# 23. A change of the rules is counted on the copy: a file of verdicts on each side, constraints by SQL

## Context

The copy that gives the tests production's shapes answers a second question. A change adds a validation, a NOT NULL, a unique index, a check, or a foreign key: how many of the rows production holds does it turn wrong? A row the new code rejects fails the next save of it, and a row a new constraint refuses stops the migration that adds the constraint, in production, after the change shipped.

Earlier measurements of the same question, on about 200,000 rows on SQLite, found four things. The side with the new rules took 34 seconds where the side before took 8, and a uniqueness validator with no index was the cost, 1.3 ms a row. Running the new migrations on a copy stops at the first that fails, so it counts one constraint, not all. A custom validation shows only through `valid?`. A change of no rule gives no difference.

## Decision

**Each side of the change writes a file of verdicts, in a process of its own, with its own code; `compare` reads two.** `rowshape verdicts MODEL... --out FILE` runs in the app at one commit, against the copy, with writes refused. No side needs the other's code, so a side is the app as it is at that commit, its initializers and gems included, and the two runs can be days apart on two machines that reach the same copy.

**The file of verdicts is a shape file** (`Scan::VERDICTS`: `columns`, `children`, and `parents` off, `rule` on). Its shapes hold the rule alone, one per verdict, with its count. It keeps everything a shape file promises: a closed grammar, `audit`, counts under 5 written as 1, and `--counts hidden`. It is read by the scan's own loop, so it takes the scan's parts, sample, checkpoint, pause, `--except`, `--all`, `--table`, and `merge`, and gains them as the scan does. Leaving out the classes of the columns is also what makes it faster than a scan of the rule: on the bench copy of 800,000 rows, `verdicts Member Loan` with the stricter rules took 30.2, 36.2, and 33.6 seconds in three runs where `scan --no-children --no-parents` took 40.5, 42.7, and 43.1.

**A verdict is `valid?` on the row as the side's code reads it**, its `before_validation` callbacks included. A callback that rewrites the row is followed, and nothing is written: the scan runs inside `while_preventing_writes`. `test/verdicts_cli_test.rb` proves both with the stricter `Loan`, which reads renewals below zero as 0: the loan of -1 renewals is `ok` on the head side, and the copy still holds -1 after the run.

**The key of each row whose verdict is not ok goes to `FILE.rows` beside the file**, one line of JSON each, `{"table":..,"id":..,"verdict":..}`: it is how a person who fixes the data finds the rows a count stands for. A key can be a value, such as an email that is a key, so the keys never travel with the counts; the file stays with the copy, as the checkpoint does. A place kept with `--resume` records the size of the file, and a resumed scan cuts the file back to it, so a row read twice is written once. A table the scan cannot read, while the others go on, has its keys taken back and its place forgotten, because the file names it unread and its keys would stand for a count no file holds.

**A constraint is a rule a stored row breaks that `valid?` does not run, counted with one SQL query on the copy after the table's rows**, with the scan's pause after each query:

- **Each uniqueness validator of the code.** While the scan reads the rule it does not query ([0022](0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md)). Its query groups the rows of the validator's finder class by the values its own query compares: the attribute as the connection compares it for `case_sensitive` (lowered, or as binary on MySQL), and each scope column as stored, with NULL equal to NULL, as Rails compares a `nil`. In a group, `c` rows meet the conditions, `s` rows are rows of the part the validator runs on, and `sc` are both; a row of `s` is taken when another row of `c` holds its values, so the count is `s` where `c >= 2` and `s - sc` where `c = 1`. `test/verdicts_test.rb` holds it to Rails' own answer, `taken` from `valid?` on every row, as a property over drawn rows, scopes, case sensitivity, and conditions.
- **Each NOT NULL, unique index, check, and foreign key that the side's schema declares and the copy lacks.** A unique index the copy covers with a unique index on some of its columns, with no condition and NULLs treated alike or as equal, is not lacking, and neither is a check of the same expression or a foreign key of the same columns, table, and key. A check or a foreign key the copy holds but has not validated is lacking: its rows were never checked.

**The side's schema is read from a database that has it, not migrated.** By default it is the database of the app's test environment, which `db:test:prepare` loads from that side's `db/schema.rb`; `--schema-from NAME` names another environment, `--schema-from URL` a database, and `--no-schema` none. A connection handler of rowshape's own opens it, so the app's connections are not touched, and the connection's own `columns`, `indexes`, `check_constraints`, and `foreign_keys` describe it. Every lacking constraint is counted, not only the first a migration would stop at, and no migration runs on the copy. A schema of another adapter than the copy's is refused, because two adapters write a schema unlike.

**A constraint's name holds names the code or the schema declares and words of rowshape's own, never a value**: `members uniqueness name scope plan`, `members.preferences not null`, `holds unique member_id`, `holds unique index NAME` for an index with a condition or on an expression, `loans check NAME`, and `loans foreign key member_id`. A check is named by its name, because its expression can hold literals. The grammar of the file holds each name to these six forms ([0018](0018-the-file-has-a-closed-grammar.md)).

**What SQL cannot count is not counted, with the reason, never a guess:** `if`, `unless`, and `conditions` that take the record run Ruby on the row; `allow_blank` skips what Ruby calls blank, whitespace of any script included, which no SQL of every database matches; `association`, where an attribute or a scope is named by its association and read through the parent row; `type`, where `normalizes`, an enum, or `encrypts` changes the value before the query compares it; `no column` and `no table`, for what the copy lacks; `expression` and `lengths`, for a unique index on an expression or on a prefix of its columns; and `raised CLASS`, for a query the copy refused. A uniqueness constraint compares the values stored, not the ones a `before_validation` would write: the query reads the table, and the validator reads the record.

**A constraint is counted on every row of the part**, with `--sample` too: a sample is chosen by a digest of the key in Ruby, which SQL cannot compute. A resumed scan counts a table's constraints once, from the place it kept when the table was done.

**`rowshape results` stays**, to find the rows of a gap line or of a shape in the copy. It was also meant to feed a comparison of verdicts before and after a change; `verdicts` and `compare` do that now, with the counts kept apart from the keys.

On the bench copy, each constraint the stricter rules and schema add took, counted alone: the NOT NULL 0.01 seconds, the unique index on a name 0.07 to 0.08, the check 0.03 to 0.06, the foreign key 0.09, and a uniqueness validator SQL counts 0.08, 0.09 to 0.10 with a scope, and 0.30 to 0.32 with conditions, in three runs of `bench/verdicts.rb`.

## Rejected

- **One process that loads both sides' code.** Two versions of one class cannot be loaded at once, and a side is its whole app: initializers, gems, and the schema it was written against.
- **Running the head's migrations on a copy.** The first constraint that fails stops the run, so the rest are never counted, and the copy is changed.
- **Asking `valid?` about uniqueness.** One query per row, which a column of unique values with no index makes a read of the whole table each time.
- **Writing the keys into the file of verdicts.** A key can be a value of a row, and the file is made to leave the copy.
- **Sampling the constraints' rows.** No database computes the digest a sample is chosen by, so a constraint's count would be of other rows than its table's verdicts.
- **A guess for a validator SQL cannot follow**, such as counting an `if:` validator on every row. A count that is wrong in either direction would pass or fail a change for no reason; a reason tells the person to count it by hand.
- **Removing `results`.** It answers another question, where the rows of a gap are, and its stream is still how a person finds them.

## Consequences

- `test/fixtures/library/stricter.rb` is the library app with stricter rules and a stricter schema, and `test/verdicts_cli_test.rb` runs `verdicts` on both sides and `compare` between them on SQLite, Postgres, and MySQL, with exact lines. `test/verdicts_test.rb` holds the uniqueness query to Rails' answer, each schema constraint's count, the rows file, and a resumed scan stopped anywhere to the file and rows of one that never stopped.
- `bench/verdicts.rb` times the rule before and after [0022](0022-a-uniqueness-validator-does-not-query-while-the-rule-is-read.md), each constraint alone, and `verdicts` beside the scan of the rule.
