# 18. The shape file has a closed grammar, and audit lists every name in it

## Context

The promise of the shape file is that no value of a row leaves the copy. Until this change the promise was kept by the code that writes the file and by nothing that reads it. A reader took any text as a class: `["plan","Mei Tanaka"]` read as well as `["plan","=plus"]`. A team that must decide whether a file may leave a company's network had no way to check a file but to read every line of it, and no list of what to look for.

Holding the code that writes classes to a grammar also showed where it wrote text it should not:

- **An error type made from a row's value.** The rule writes each error as its column and its type, and took any Symbol as a type. A validator that writes `errors.add(:name, :"#{name} is reserved")` put the name in the file. A String type, a message, was already `invalid` ([0006](0006-an-error-type-that-is-no-symbol-is-invalid.md)); a Symbol is now `invalid` too unless it is a word of the code, an identifier.
- **A class with no name.** `raised` wrote the class of the exception a validation raised, and an exception class made with `Class.new` wrote its inspect, `#<Class:0x...>`, an address of the process. A table that could not be read for such an error was written with an empty error. Both now write the name of the first named class the exception descends from.

What the grammar cannot tell is whether a name the code declares is itself data. An inclusion validator whose list the code builds from the database at boot, `inclusion: {in: Plan.pluck(:name)}`, gives a list of values from a table. The keys of a JSON column named with `--keys` are names in one app and people's data in another. Only a person can decide those.

## Decision

**Every string of a shape file is one of three things**, and `ShapeFile.parse` refuses a file that holds anything else:

1. a word of rowshape's own: a kind, a switch, and each class a feature can have, as the code that gives the class writes it (`Kinds` entries' `admits?`, `Order::CLASSES`, `Count::CLASSES`, `Parent::CLASSES`, `Features::Rule.admits?`);
2. a name the code declares: a table, a column, an association, the class of an exception (`raised X`, and the error of a table that could not be read), and the type of a validation error;
3. one of the two declared exceptions: `=value` of a column whose values the code lists, and a key of a JSON column whose `keys` is true.

The reader refuses a field the layout does not have, a value of another type, a shape that lacks a feature of its table or holds one it does not name, a count a file would not write (2 to 4 in a banded file, any but 1 in a hidden one), and a class its feature does not admit, with the table, the feature, and the text: `members plan has no class "Mei Tanaka"`. Every command reads a file through it, so every command refuses such a file. The grammar is written once, in the pure core (`lib/rowshape/grammar.rb`), beside the code that gives each class.

**`rowshape audit FILE` lists every string of kinds 2 and 3**, grouped and counted: tables, columns, associations, error types, and exceptions, then the values each column lists, then the keys of each JSON column. It reads the file alone, with no app and no database, so it runs wherever the file is. It exits 0 when the file holds to the grammar, and 1 with the refusal when it does not. A person reads the names for one made from data, and the keys for one that is a person's.

The file stays version 6: version 6 is the version of this lap, and the grammar refuses nothing a scan of version 6 writes.

## Rejected

- **Checking only in `audit`.** A file that breaks the grammar is one a reader cannot trust, whatever command reads it; one check, in the reader, keeps every command to it.
- **Holding names to a pattern, such as an identifier.** A column's name is the code's, and a database allows a space in one. The grammar takes any name the table declares, and `audit` prints a name with a space, a comma, or a line break as JSON, so it shows.
- **Refusing a list the code builds at boot.** rowshape reads the validator's list after the app booted, and cannot tell a list written in the code from one read from a table. `audit` shows it.
- **Exact reachability.** A class is admitted when classify could give it to some value of the column, not only when it can in this table: `min` and `max` both admitted for a column whose two bounds are one. The grammar keeps out text, not classes no row has.

## Consequences

- Each kind's `admits?` sits beside its `classify`, so a new class is admitted in the same change that writes it, and a property test fails otherwise: `test/grammar_test.rb` writes files from drawn rows of every kind and reads each back whole, and refuses each with one class replaced by other text.
- A file written by hand, such as one of a test, must hold every field and every feature its table declares.
