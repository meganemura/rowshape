# Changelog

## [Unreleased]

First version. rowshape reads a production copy into a file of row shapes that holds no value, and gives tests the rows production has and the tests do not make.

- `rowshape scan MODEL... --out FILE` reads each model's rows, in the app and with writes refused, into a shape file: per table, the columns as the code declares them, and each shape with its count. A count under 5 is written as 1.
- A value becomes a class by its column's kind: references and times are `nil` or `set`, integers fall in bands around their validators' bounds, strings by length band, character kinds, and padding, and a string column whose values the code lists keeps `=value` or `not listed`. The `rule` feature records what today's validations say about the row.
- `rowshape gaps PROD_FILE TEST_FILE` prints the features only production holds, the pairs only production holds together (as candidates), and the smallest rows that show them, and exits 1 when there is a gap.
- `rowshape rows FILE TABLE` prints the smallest row of each shape in the cover, the few shapes that hold every pair of features. `rowshape absent FILE TABLE` prints pairs of common features that never occur together. `rowshape results MODEL...` prints each row's features as JSON Lines, keyed by id.
- `Rowshape::Hegel.rows(census)`, after `require "rowshape/hegel"`, is a hegeltest generator of rows inside the shapes, which shrinks a failure to the simplest shape that fails.
- A time column's value that reads as no time (a word, an empty string, MySQL's zero date) has the class `not time`.
- Each pair of time columns, in column order, adds the feature `a <=> b`: `before`, `same`, `after`, or `n/a` when either time is missing. `created_at` with `updated_at` is the one pair left out. `created_at` and `updated_at` are read as time columns again, paired with the other times.
- A row built from a shape, the smallest and each drawn one, keeps every order the shape names. A shape no row can have, such as a cycle of `before`, raises `Rowshape::Unsatisfiable`.
- `absent` does not pair two features that read a common column, such as an order of `returned_at` and `returned_at nil`.
- A `json` or `jsonb` column is read as JSON: `null`, `bool`, `number`, `string`, `array 0`, `array 1`, `array 2+`, `object 0`, `object 1`, `object 2+`, or `not json` for text that does not parse. A class holds no key and no value. A built value is what `JSON.parse` gives, but a JSON string and null stay JSON text.
- `rowshape scan --keys TABLE.COLUMN` and `Rowshape.scan(models, keys: [...])` keep the top-level keys of the JSON columns they name: an object's class is then `object {a:number, b:string}`, sorted, or `object 13+ keys`. The file records the opt-in as the column's `keys`. A name that is no JSON column is refused before any row is read.
- A feature function (`Rowshape::Features::_Function`) takes a batch of records and gives the features of each, in order, so a function that reads other tables asks once per batch. `Rowshape.features(table)` and the function `Source::ActiveRecord.each_result` takes have the same shape.
- `gaps` prints the candidate pairs that one set of rows holds as one line, the pair that reads the fewest orders, with `echoes=N` for the other pairs those rows hold. `gaps --all` and `Gap#lines(all: true)` print every pair.
- A cover counts the features and pairs that the same shapes hold once, so the orders that echo a `nil` time add no shape to it, and it takes first each shape that alone holds a feature or a pair.
- Each `has_many` and `has_one` that is not `through:`, not `as:`, and has no scope that takes the owner adds the feature `<association> count`: `0`, `1`, or `2+`. The scan counts each batch's children with one grouped query per association. `Rowshape.scan(models, children: false)` and `--no-children` count none. The file names the counted associations as the table's `children`.
- `gaps` and `rows` print the class of each child count beside a row (`children={"loans":"2+"}`), and `Census#children(shape)` gives it.
- A row from `Rowshape::Hegel.rows` has `children`, the number of children to make through each association, drawn inside its class.
- The shape file is version 2. Its classes mean more than version 1's did, so `Rowshape.load` refuses a version 1 file: scan again.
- `Rowshape.plant(model, row)` writes a row of a shape into the model's table as given, and returns the record read back. It builds the INSERT below the model's attribute types, so no validation, callback, `normalizes`, or enum runs, and a constraint of the database raises the error ActiveRecord raises for it. A time, or ISO 8601 text that reads as one, is written as ActiveRecord writes the column's type. It raises `Rowshape::InProduction` where `Rails.env.production?` is true.
- `absent` prints the pairs whose two features the same two sets of rows hold as one line, the pair that reads the fewest orders, with `echoes=N` for the others. `absent --all` and `Census#absent_lines(all: true)` print every pair.
- The gem ships the agent skill `skills/rowshape/SKILL.md`. It takes a coding agent from the scan to a decision on each gap line: a failing test that plants the row, a data fix, or chance. The README shows how to link it into an app.
- Ruby 3.3 or later.
- `Census#cover` is worked out once per census and kept, so a generator built inside `Hegel.test` no longer chooses the cover again on every test case.
- `Rowshape::Hegel.rows` makes the same draws for every row of one shape, whatever values it draws, so a shrink that changes one draw leaves the others in place. A failing property over the library app's shapes reports after 774 runs of its body, down from 9582, and in under a second. A drawn string repeats four chosen characters, half of which are the least of their kind; a JSON string value is up to 4 letters from one drawn number.
