# What the stricter rules mean to do

The change in `app/stricter.rb`, declared before its verdicts were read, as a pull request's description declares it. `loop.rb` checks it with `rowshape compare base.json head.json --declared declared.md`. The copy changes every day, so a count is a range unless it cannot move.

| Target | Observation | Before | After |
| --- | --- | --- | --- |
| invoices error paid_at:greater_than_or_equal_to | x_row_invalid | 0 | >0 |
| invoices.currency not null | x_constraint_broken | 0 | >0 |
| invoices unique tenant_id,number | x_constraint_broken | 0 | >0 |
| subscriptions error current_period_start:blank | x_row_invalid | 0 | >0 |
| subscriptions error current_period_end:blank | x_row_invalid | 0 | >0 |
| subscriptions error raised NoMethodError | x_row_invalid | >0 | 0 |
| subscriptions.current_period_start not null | x_constraint_broken | 0 | >0 |
| subscriptions error state:closed_account | x_row_invalid | 0 | >0 |
| line_items error period_end:before_start | x_row_invalid | any | 0 |
| line_items error period_end:greater_than_or_equal_to | x_row_invalid | 0 | 1-4 |
| line_items foreign key invoice_id | x_constraint_broken | 0 | >0 |
| line_items check line_item_quantity_in_range | x_constraint_broken | 0 | >0 |
