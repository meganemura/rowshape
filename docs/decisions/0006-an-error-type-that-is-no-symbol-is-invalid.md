# 6. An error type that is no symbol is invalid

## Context

The `rule` feature writes each error today's validations report on a row's own columns as `attribute:type`, such as `name:too_long`. ActiveModel keeps whatever a validator passes as the type. A built-in validator passes a Symbol, which the code names. A custom validator can pass its message in its place:

```ruby
validate { errors.add(:name, "#{name} is reserved") if RESERVED.include?(name) }
```

Then `error.type` is the String `"admin is reserved"`, and the rule's class was `name:admin is reserved`: a value of the row in the shape file, which `0001-the-shape-file-is-the-contract.md` keeps out.

## Decision

**A type is written only when it is a Symbol. Any other type, a String or a Proc, is written as `invalid`**, the type ActiveModel gives an error added with none. `raised ErrorClass` stays: a class name is code.

## Rejected

- **Leaving such an error out.** The rule would say `ok` for a row today's code refuses.
- **A digest of the message.** A digest of a name still tells two rows of one name apart, and points at the row of a name a reader can guess.
- **The message's key in the locale files.** A String type has no key; it is the text.

## Consequences

- Two errors of one validator that differ only in their message are one class, `name:invalid`. A test plants the row and reads the message from the record.
- `test/library_test.rb` renames a member of the library app to a reserved name and checks that neither the name nor the message is in the file.
