# 12. A row is read as its own class, and ciphertext is there or not

## Context

Three kinds of column hold something other than the value the code reads.

- The inheritance column of a table of several classes (`type`) holds the name of a class of the code. The scan read it as any string, `len 2+ [ascii]`, so a row of a class the code no longer has looked like every other row. When the scan read the rule, a find of that row raised `ActiveRecord::SubclassNotFound`, and the scan stopped. On the catalog of the library app, a `Scroll` row that older code left stopped the scan of `items` at its first page.
- An attribute the model `encrypts` holds ciphertext, a JSON text whose length and characters say nothing of the value. The scan read it as `len 2+ [ascii digit]` in every row, a class that names only the cipher.
- A `serialize`d or `store` column holds the text its coder wrote, YAML or JSON, and the model reads back a Hash or an Array.

## Decision

**The inheritance column is a listed string, and its list is the names of the classes the code defines**: the model's own `sti_name`, then each concrete, named subclass's, sorted by name. They are names of code, as an enum's values are, so the file may hold them (`0001-the-shape-file-is-the-contract.md`), and a stored name no class has is `not listed`.

**Each row is read as its own class, and a row that names no class of the code is a shape, not a fault.** The scan builds a record as a find does, which gives a `Book` row a `Book`, so the rule runs the validations of that class: a book of no pages is `pages:greater_than`, which only `Book` validates. A row whose name the code lacks cannot be built. The scan keeps the `SubclassNotFound` error and raises it for each question asked of the record, so the rule's verdict on the row is `raised ActiveRecord::SubclassNotFound`, as for a validator that raises. Stopping the scan was refused: such a row is what rowshape is for. Reading the row as the base class was refused too, because then the rule says what the base class would say of a row the app cannot load.

**An encrypted attribute is of the kind `other`: `nil` or `set`.** Its class needs no key, so a copy read on a machine without the app's credentials gives the same classes. The rule reads the value, as the app does. Where the key is missing, the rule of each row that holds a value is `raised ActiveRecord::Encryption::Errors::Configuration`, measured on the catalog by a scan in a process that had no key. The class of the plain text was refused: it needs the key, and a length band of a person's name or card number moves the scan's reach from the shape of a row toward its value.

**A serialized column is classed by the column's type, as the database holds it.** A `text` column is a string of the text the coder wrote, and a `json` column is JSON. Decoding the value through the coder was refused: the coder is code the app may change, and a row whose text today's coder cannot read is one of the rows rowshape is for.

## Consequences

- `test/catalog_test.rb` holds the classes: `Item`, `Book`, `Disc` listed, the `Scroll` row `not listed` with its error, the book of no pages refused by `Book`'s validation, the holder `nil` or `set`, and the tags the class of their JSON text. `test/scan_cli_test.rb` holds the scan of the cards in a process with no key.
- A row built from a shape holds the smallest value of the class: `0` in an encrypted column, which is no ciphertext, and text such as `aa` in a serialized one, which the coder may not read. Planted, the first raises `ActiveRecord::Encryption::Errors::Decryption` and the second `JSON::ParserError` when the test reads the attribute, measured on the catalog. A test that reads such an attribute sets it through the model.
- A scan of a subclass reads that class's rows only, because ActiveRecord adds the type condition to every query of it. Scan the base class to read the whole table.
- A `--no-rule` scan builds no record, so it reads a row of an unknown class as `not listed` and nothing more.
