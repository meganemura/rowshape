# 26. A parent the code cannot see is hidden

## Context

`0008` read a row's parent the way the scan reads a table, without the parent model's default scope, and kept the association's own scope. So a parent that a soft delete hides behind a default scope was `present`, and a parent that the association's own scope leaves out was `missing`.

The billing stand-in in `bench/billing/` showed what that costs. 3,252 subscriptions belong to an account that `Account`'s default scope hides. The scan said `present`; the code reads `subscription.account` as `nil`, and `Invoice.draft_for` raises on it. No line of `gaps` showed those rows, unless a person who already knew the soft delete named its column with `--parents subscriptions.account.deleted_at`. A gap that only shows what someone already knew is no gap.

## Decision

**`<association> parent` gains the class `hidden`**: the key names a row, and the read the code makes through the association does not find it. That read applies the parent model's default scope, then the association's own scope, as ActiveRecord's reader of the association applies them, without their order. Each state column of a hidden parent has the class the parent's own scan gives it, as a present parent's does: the row is there.

**A parent the association's own scope leaves out is `hidden` too, and `missing` means that the key names no row at all.** Both read as `nil` in the code, which is why both are lines, but they ask for different work. A missing parent is an orphan: a data fix, or a foreign key the table lacks. A hidden parent is a row the code chose not to see: a foreign key holds it, and the test to write is one of the code's `nil` path under a parent that is still there. The word tells the reader which.

**The cost is one more query per association and batch, only where a scope can leave a row out.** The first query reads the parent table with no scope at all, as before but now without the association's scope, so it finds every row the keys name. Where the parent model's default read differs from the scan's (its SQL is not the unscoped SQL), or the association has a scope, a second query asks which of the keys found the association's read finds. A parent with neither sends no second query: the library app's loans still send one query per batch for their member. On the billing copy on Postgres 16, a shared 4-CPU machine, the second query for a batch of 1,000 subscriptions' accounts took 3.8 ms against 13.7 ms for both, and `rowshape scan Subscription --no-rule --no-children` of the 118,203 subscriptions took 6.41 to 6.98 seconds against 5.39 to 5.74 before, three runs each in turn.

**A built hidden parent is a `Rowshape::Parent::Hidden`**, whose `state` holds the value of each state column, and a line prints it as `{"card":{"hidden":{}}}`. A test plants the parent as it plants a present one, with the state put in, and then sets what the scope reads, such as a `canceled_at`. The line cannot give that: the scope's condition is code, not a class, and no class holds it.

The shape file is version 8: `hidden` is a class the grammar admits, and `missing` no longer holds a parent the association's scope leaves out.

## Alternatives refused

- **A limit in the docs, and `--parents` for the person who knows.** That was the state before. The person who knows the soft delete names its column; the one who does not, the reader a gap is for, sees nothing.
- **Reading the parent through the association, `subscription.account`.** One query per row, and a whole record per parent; `0008` refused it for the same reasons.
- **Writing the scope's condition into the file.** It is code, and a scope can hold a value, such as a literal tenant id; a test of a hidden parent needs the condition from the code it tests anyway.
- **Asking the second query always.** Most parents have no scope, and the query would cost a scan a query per association and batch for no class it could give.
- **`missing` for a parent the association's scope leaves out, as before.** It put an orphan and a row the code filters in one class, and only the first is a data fix.

## Consequences

- The library's catalog gives `Card` a `canceled_at` behind a default scope, and `Catalog.legacy!` cancels a card a hold was placed with: `gaps` of the catalog prints `holds feature card parent hidden rows=1`, and the line's row has `parents={..."card":{"hidden":{}}}`. The golden file of `Member` and `Loan` changes only its version: a loan's member has no scope.
- A default scope that reads the request, such as the current tenant, is read in the scan's process, where no request is set. Where that hides every row, every parent through it is `hidden`.
- The rule still leaves out the error a required `belongs_to` gives on a hidden parent, as it leaves out every error that reads another row; the `hidden` line is where such a row shows.
